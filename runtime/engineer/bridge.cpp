// App-local Java hook glue. Selection remains in OMK's Rust configuration path.
#include <android/log.h>
#include <dlfcn.h>
#include <elf.h>
#include <fcntl.h>
#include <jni.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <unistd.h>
#include <atomic>
#include <cstdint>
#include <cstring>
#include <mutex>
#include <string_view>
#include <vector>
#include "dobby.h"
#include "lsplant.hpp"
#include "xz.h"
#include "engineer_dex.h"

namespace {
constexpr size_t kMaxElfSize = 128 * 1024 * 1024;
constexpr size_t kMaxDebugDataSize = 32 * 1024 * 1024;
constexpr uint32_t kMaxXzDictSize = 1u << 26;

bool decompress_xz(const unsigned char* src, size_t src_size,
        std::vector<unsigned char>& out) {
    out.clear();
    if (!src || src_size == 0) return false;

    static bool crc_initialized = false;
    if (!crc_initialized) {
        xz_crc32_init();
        xz_crc64_init();
        crc_initialized = true;
    }

    xz_dec* decoder = xz_dec_init(XZ_DYNALLOC, kMaxXzDictSize);
    if (!decoder) return false;

    xz_buf buf {};
    buf.in = src;
    buf.in_pos = 0;
    buf.in_size = src_size;

    constexpr size_t kChunkSize = 64 * 1024;
    out.resize(kChunkSize);
    buf.out = out.data();
    buf.out_pos = 0;
    buf.out_size = out.size();

    bool ok = false;
    while (true) {
        const xz_ret ret = xz_dec_run(decoder, &buf);
        if (ret == XZ_STREAM_END) {
            out.resize(buf.out_pos);
            ok = true;
            break;
        }
        if (ret == XZ_UNSUPPORTED_CHECK) {
            continue;
        }
        if (ret != XZ_OK) {
            break;
        }
        if (buf.out_pos == buf.out_size) {
            if (out.size() >= kMaxDebugDataSize) break;
            const size_t remaining = kMaxDebugDataSize - out.size();
            const size_t grow = out.size() < remaining ? out.size() : remaining;
            out.resize(out.size() + grow);
            buf.out = out.data();
            buf.out_size = out.size();
        } else if (buf.in_pos == buf.in_size) {
            break;
        }
    }

    xz_dec_end(decoder);
    if (!ok) out.clear();
    return ok;
}

struct ArtSymbols {
    std::vector<unsigned char> image;
    std::vector<unsigned char> debugdata;
    uintptr_t base = 0;
    uintptr_t load_bias = 0;

    static uintptr_t compute_load_bias(const std::vector<unsigned char>& elf, uintptr_t map_base) {
        if (elf.size() < sizeof(Elf64_Ehdr)) return map_base;
        const auto* header = reinterpret_cast<const Elf64_Ehdr*>(elf.data());
        if (memcmp(header->e_ident, ELFMAG, SELFMAG) || header->e_ident[EI_CLASS] != ELFCLASS64
                || header->e_phentsize != sizeof(Elf64_Phdr)
                || header->e_phoff > elf.size()
                || header->e_phnum > (elf.size() - header->e_phoff) / sizeof(Elf64_Phdr)) {
            return map_base;
        }
        const auto* phdrs = reinterpret_cast<const Elf64_Phdr*>(elf.data() + header->e_phoff);
        for (size_t i = 0; i < header->e_phnum; ++i) {
            if (phdrs[i].p_type == PT_LOAD) {
                return map_base >= phdrs[i].p_vaddr ? map_base - phdrs[i].p_vaddr : map_base;
            }
        }
        return map_base;
    }

    void load_debugdata() {
        debugdata.clear();
        if (image.size() < sizeof(Elf64_Ehdr)) return;
        const auto* header = reinterpret_cast<const Elf64_Ehdr*>(image.data());
        if (memcmp(header->e_ident, ELFMAG, SELFMAG) || header->e_ident[EI_CLASS] != ELFCLASS64
                || header->e_shentsize != sizeof(Elf64_Shdr)
                || header->e_shoff > image.size()
                || header->e_shnum > (image.size() - header->e_shoff) / sizeof(Elf64_Shdr)
                || header->e_shstrndx >= header->e_shnum) {
            return;
        }
        const auto* sections = reinterpret_cast<const Elf64_Shdr*>(image.data() + header->e_shoff);
        const auto& shstr = sections[header->e_shstrndx];
        if (shstr.sh_offset > image.size() || shstr.sh_size > image.size() - shstr.sh_offset) {
            return;
        }
        for (size_t i = 0; i < header->e_shnum; ++i) {
            const auto& section = sections[i];
            if (section.sh_name >= shstr.sh_size
                    || section.sh_offset > image.size()
                    || section.sh_size > image.size() - section.sh_offset
                    || section.sh_size == 0) {
                continue;
            }
            const char* name = reinterpret_cast<const char*>(
                    image.data() + shstr.sh_offset + section.sh_name);
            const void* nul = memchr(name, 0, shstr.sh_size - section.sh_name);
            if (!nul) continue;
            std::string_view section_name(name, static_cast<const char*>(nul) - name);
            if (section_name == ".gnu_debugdata") {
                decompress_xz(image.data() + section.sh_offset, section.sh_size, debugdata);
                return;
            }
        }
    }

    bool load() {
        FILE* maps = fopen("/proc/self/maps", "re");
        if (!maps) return false;
        char line[4096], path[2048] = {};
        unsigned long start, end, offset;
        uintptr_t found_base = 0;
        while (fgets(line, sizeof(line), maps)) {
            char candidate[2048] = {};
            if (sscanf(line, "%lx-%lx %*4s %lx %*s %*s %2047s", &start, &end, &offset, candidate) == 4
                    && std::string_view(candidate).ends_with("/libart.so") && offset == 0) {
                found_base = start;
                std::strcpy(path, candidate);
                break;
            }
        }
        fclose(maps);
        if (!found_base) return false;
        int fd = open(path, O_RDONLY | O_CLOEXEC);
        if (fd < 0) return false;
        struct stat st {};
        if (fstat(fd, &st) || st.st_size <= 0 || static_cast<size_t>(st.st_size) > kMaxElfSize) {
            close(fd); return false;
        }
        image.resize(st.st_size);
        size_t done = 0;
        while (done < image.size()) {
            ssize_t count = read(fd, image.data() + done, image.size() - done);
            if (count <= 0) break;
            done += count;
        }
        close(fd);
        if (done != image.size()) {
            image.clear();
            return false;
        }
        base = found_base;
        load_bias = compute_load_bias(image, found_base);
        load_debugdata();
        return true;
    }

    static void* find_in_elf(const std::vector<unsigned char>& elf, uintptr_t bias,
            std::string_view name, bool prefix) {
        if (elf.size() < sizeof(Elf64_Ehdr)) return nullptr;
        const auto* header = reinterpret_cast<const Elf64_Ehdr*>(elf.data());
        if (memcmp(header->e_ident, ELFMAG, SELFMAG) || header->e_ident[EI_CLASS] != ELFCLASS64
                || header->e_shentsize != sizeof(Elf64_Shdr)
                || header->e_shoff > elf.size()
                || header->e_shnum > (elf.size() - header->e_shoff) / sizeof(Elf64_Shdr)) return nullptr;
        const auto* sections = reinterpret_cast<const Elf64_Shdr*>(elf.data() + header->e_shoff);
        for (size_t i = 0; i < header->e_shnum; ++i) {
            const auto& section = sections[i];
            if ((section.sh_type != SHT_SYMTAB && section.sh_type != SHT_DYNSYM)
                    || section.sh_entsize != sizeof(Elf64_Sym) || section.sh_link >= header->e_shnum
                    || section.sh_offset > elf.size() || section.sh_size > elf.size() - section.sh_offset) continue;
            const auto& strings = sections[section.sh_link];
            if (strings.sh_offset > elf.size() || strings.sh_size > elf.size() - strings.sh_offset) continue;
            const auto* symbols = reinterpret_cast<const Elf64_Sym*>(elf.data() + section.sh_offset);
            for (size_t j = 0; j < section.sh_size / sizeof(Elf64_Sym); ++j) {
                const auto& symbol = symbols[j];
                if (!symbol.st_value || symbol.st_shndx == SHN_UNDEF || symbol.st_name >= strings.sh_size) continue;
                const char* text = reinterpret_cast<const char*>(elf.data() + strings.sh_offset + symbol.st_name);
                const void* nul = memchr(text, 0, strings.sh_size - symbol.st_name);
                if (!nul) continue;
                std::string_view candidate(text, static_cast<const char*>(nul) - text);
                if (prefix ? candidate.starts_with(name) : candidate == name)
                    return reinterpret_cast<void*>(bias + symbol.st_value);
            }
        }
        return nullptr;
    }

    void* find(std::string_view name, bool prefix) const {
        if (void* sym = find_in_elf(image, load_bias, name, prefix)) return sym;
        if (!debugdata.empty()) return find_in_elf(debugdata, load_bias, name, prefix);
        return nullptr;
    }
};

jobject hook(JNIEnv* env, jclass, jobject target, jobject owner, jobject callback) {
    return lsplant::Hook(env, target, owner, callback);
}
jboolean deoptimize(JNIEnv* env, jclass, jobject method) {
    return lsplant::Deoptimize(env, method);
}

ArtSymbols art_symbols;

bool init_lsplant(JNIEnv* env, std::string_view generated_class_name,
        std::string_view generated_source_name) {
    if (!art_symbols.base && !art_symbols.load()) return false;
    const lsplant::InitInfo info {
        .inline_hooker = [](void* target, void* replacement) -> void* {
            void* original = nullptr;
            return DobbyHook(target, replacement, &original) == 0 ? original : nullptr;
        },
        .inline_unhooker = [](void* target) { return DobbyDestroy(target) == 0; },
        .art_symbol_resolver = [](std::string_view name) { return art_symbols.find(name, false); },
        .art_symbol_prefix_resolver = [](std::string_view name) {
            return art_symbols.find(name, true);
        },
        .generated_class_name = generated_class_name,
        .generated_source_name = generated_source_name,
        .generated_field_name = "hooker",
        .generated_method_name = "{target}",
        .executable_memory_allocator = {},
        .executable_memory_recycler = {}
    };
    return lsplant::Init(env, info);
}

jobject load_bridge_loader(JNIEnv* env) {
    jobject buffer = env->NewDirectByteBuffer(
            const_cast<uint8_t*>(omk_engineer_dex), sizeof(omk_engineer_dex));
    if (env->ExceptionCheck() || !buffer) return nullptr;
    jclass loader_class = env->FindClass("java/lang/ClassLoader");
    if (env->ExceptionCheck() || !loader_class) return nullptr;
    jmethodID system_loader = env->GetStaticMethodID(
            loader_class, "getSystemClassLoader", "()Ljava/lang/ClassLoader;");
    if (env->ExceptionCheck() || !system_loader) return nullptr;
    jobject parent = env->CallStaticObjectMethod(loader_class, system_loader);
    if (env->ExceptionCheck() || !parent) return nullptr;
    jclass memory_loader = env->FindClass("dalvik/system/InMemoryDexClassLoader");
    if (env->ExceptionCheck() || !memory_loader) return nullptr;
    jmethodID constructor = env->GetMethodID(
            memory_loader, "<init>", "(Ljava/nio/ByteBuffer;Ljava/lang/ClassLoader;)V");
    if (env->ExceptionCheck() || !constructor) return nullptr;
    jobject loader = env->NewObject(memory_loader, constructor, buffer, parent);
    return env->ExceptionCheck() ? nullptr : loader;
}

jclass load_bridge_class_in_loader(JNIEnv* env, jobject loader, const char* class_name) {
    jclass loader_class = env->FindClass("java/lang/ClassLoader");
    if (env->ExceptionCheck() || !loader_class) return nullptr;
    jmethodID load_class = env->GetMethodID(
            loader_class, "loadClass", "(Ljava/lang/String;)Ljava/lang/Class;");
    if (env->ExceptionCheck() || !load_class) return nullptr;
    jstring name = env->NewStringUTF(class_name);
    if (env->ExceptionCheck() || !name) return nullptr;
    auto bridge = static_cast<jclass>(env->CallObjectMethod(loader, load_class, name));
    return env->ExceptionCheck() ? nullptr : bridge;
}

jclass load_bridge_class(JNIEnv* env, const char* class_name) {
    jobject loader = load_bridge_loader(env);
    if (env->ExceptionCheck() || !loader) return nullptr;
    return load_bridge_class_in_loader(env, loader, class_name);
}

} // namespace

extern "C" __attribute__((visibility("default"))) bool omk_engineer_install(
        JNIEnv* env, const uint8_t* dex, size_t length, void* selected) {
    static_cast<void>(dex);
    static_cast<void>(length);
    if (!init_lsplant(env, "OmkEngineerDisplay_", "OMK EngineerMode display")) return false;
    jclass bridge = load_bridge_class(env, "omk.engineer.EngineerDisplay");
    if (env->ExceptionCheck() || !bridge) return false;
    JNINativeMethod methods[] = {
        {const_cast<char*>("hook"), const_cast<char*>("(Ljava/lang/reflect/Method;Ljava/lang/Object;Ljava/lang/reflect/Method;)Ljava/lang/reflect/Method;"), reinterpret_cast<void*>(hook)},
        {const_cast<char*>("deoptimize"), const_cast<char*>("(Ljava/lang/reflect/Method;)Z"), reinterpret_cast<void*>(deoptimize)},
        {const_cast<char*>("selected"), const_cast<char*>("()Z"), selected}
    };
    if (env->RegisterNatives(bridge, methods, 3) != 0) return false;
    jmethodID install = env->GetStaticMethodID(bridge, "install", "()V");
    if (!install) return false;
    env->CallStaticVoidMethod(bridge, install);
    return !env->ExceptionCheck();
}

extern "C" __attribute__((visibility("default"))) bool omk_strongbox_mask_install(
        JNIEnv* env) {
    if (!init_lsplant(env, "OmkStrongBoxFeatureMask_", "OMK StrongBox feature mask")) {
        return false;
    }
    jclass bridge = load_bridge_class(env, "omk.strongbox.StrongBoxFeatureMask");
    if (env->ExceptionCheck() || !bridge) return false;
    JNINativeMethod methods[] = {
        {const_cast<char*>("hook"),
         const_cast<char*>("(Ljava/lang/reflect/Method;Ljava/lang/Object;Ljava/lang/reflect/Method;)Ljava/lang/reflect/Method;"),
         reinterpret_cast<void*>(hook)}
    };
    if (env->RegisterNatives(bridge, methods, 1) != 0) return false;
    jmethodID install = env->GetStaticMethodID(bridge, "install", "()V");
    if (!install) return false;
    env->CallStaticVoidMethod(bridge, install);
    return !env->ExceptionCheck();
}

namespace {
struct Asn1StringMirror {
    int length;
    int type;
    unsigned char* data;
    long flags;
};

constexpr int kRkpPatchLimit = 512;
constexpr int kRkpMaxDepth = 16;

int rkp_cbor_head(const unsigned char* data, int remaining, uint64_t* value,
        int* header) {
    if (remaining < 1) return -1;
    const unsigned char first = data[0];
    const int major = first >> 5;
    const int additional = first & 0x1f;
    int consumed = 1;
    uint64_t parsed = 0;
    if (additional < 24) {
        parsed = additional;
    } else if (additional == 24) {
        if (remaining < 2) return -1;
        parsed = data[1];
        consumed = 2;
    } else if (additional == 25) {
        if (remaining < 3) return -1;
        parsed = (static_cast<uint64_t>(data[1]) << 8) | data[2];
        consumed = 3;
    } else if (additional == 26) {
        if (remaining < 5) return -1;
        parsed = (static_cast<uint64_t>(data[1]) << 24) |
                (static_cast<uint64_t>(data[2]) << 16) |
                (static_cast<uint64_t>(data[3]) << 8) | data[4];
        consumed = 5;
    } else if (additional == 27) {
        if (remaining < 9) return -1;
        parsed = 0;
        for (int i = 1; i <= 8; ++i) parsed = (parsed << 8) | data[i];
        consumed = 9;
    } else {
        return -1;
    }
    if (value) *value = parsed;
    if (header) *header = consumed;
    return major;
}

int rkp_cbor_skip(const unsigned char* data, int remaining, int depth) {
    if (remaining <= 0 || depth > kRkpMaxDepth) return 0;
    uint64_t value = 0;
    int header = 0;
    const int major = rkp_cbor_head(data, remaining, &value, &header);
    if (major < 0) return 0;
    if (major == 0 || major == 1 || major == 7) return header;
    if (major == 2 || major == 3) {
        if (value > static_cast<uint64_t>(remaining - header)) return 0;
        return header + static_cast<int>(value);
    }
    if (major == 4) {
        int offset = header;
        for (uint64_t i = 0; i < value; ++i) {
            const int item = rkp_cbor_skip(data + offset, remaining - offset, depth + 1);
            if (item <= 0 || item > remaining - offset) return 0;
            offset += item;
        }
        return offset;
    }
    if (major == 5) {
        int offset = header;
        for (uint64_t i = 0; i < value; ++i) {
            for (int pair = 0; pair < 2; ++pair) {
                const int item =
                        rkp_cbor_skip(data + offset, remaining - offset, depth + 1);
                if (item <= 0 || item > remaining - offset) return 0;
                offset += item;
            }
        }
        return offset;
    }
    if (major == 6) {
        const int item = rkp_cbor_skip(data + header, remaining - header, depth + 1);
        if (item <= 0 || item > remaining - header) return 0;
        return header + item;
    }
    return 0;
}

bool rkp_text_equals(const unsigned char* data, int length, const char* text) {
    const int text_length = static_cast<int>(std::strlen(text));
    return length == text_length && std::memcmp(data, text, text_length) == 0;
}

int rkp_patch_vb_state(unsigned char* data, int length) {
    if (length <= 0 || length > kRkpPatchLimit) return length;
    uint64_t pairs = 0;
    int header = 0;
    if (rkp_cbor_head(data, length, &pairs, &header) != 5 || pairs > 64) {
        return length;
    }
    int offset = header;
    for (uint64_t i = 0; i < pairs; ++i) {
        if (offset >= length) return length;
        uint64_t key = 0;
        int key_header = 0;
        const int key_major =
                rkp_cbor_head(data + offset, length - offset, &key, &key_header);
        if (key_major < 0) return length;
        if (key_major == 0 && key == 8) {
            const int value_start = offset + key_header;
            if (value_start < length) {
                uint64_t value_length = 0;
                int value_header = 0;
                const int value_major = rkp_cbor_head(
                        data + value_start, length - value_start,
                        &value_length, &value_header);
                if (value_major == 3 &&
                        value_length <= static_cast<uint64_t>(
                                length - value_start - value_header)) {
                    const int text_length = static_cast<int>(value_length);
                    const unsigned char* text = data + value_start + value_header;
                    if (rkp_text_equals(text, text_length, "green")) return length;
                    if (rkp_text_equals(text, text_length, "orange") ||
                            rkp_text_equals(text, text_length, "yellow")) {
                        const int tail = value_start + value_header + text_length;
                        const int shrink = text_length - 5;
                        data[value_start] = static_cast<unsigned char>(0x60 | 5);
                        std::memcpy(data + value_start + 1, "green", 5);
                        if (shrink > 0 && tail <= length) {
                            std::memmove(data + value_start + 6, data + tail,
                                    length - tail);
                        }
                        return length - shrink;
                    }
                    if (rkp_text_equals(text, text_length, "red")) {
                        if (key_header == 1) data[offset] = 0x09;
                        return length;
                    }
                }
            }
        }
        const int key_length = rkp_cbor_skip(data + offset, length - offset, 0);
        if (key_length <= 0 || key_length > length - offset) return length;
        const int value_start = offset + key_length;
        const int value_length = rkp_cbor_skip(
                data + value_start, length - value_start, 0);
        if (value_length <= 0 || value_length > length - value_start) return length;
        offset = value_start + value_length;
    }
    return length;
}

using I2dAsn1OctetString =
        int (*)(const Asn1StringMirror*, unsigned char**);

I2dAsn1OctetString rkp_original_i2d = nullptr;
std::mutex rkp_i2d_mutex;
std::atomic<bool> rkp_installed{false};

int rkp_i2d(const Asn1StringMirror* value, unsigned char** output) {
    if (value && value->data && value->length > 0) {
        std::lock_guard<std::mutex> lock(rkp_i2d_mutex);
        const int patched = rkp_patch_vb_state(value->data, value->length);
        if (patched != value->length) {
            const_cast<Asn1StringMirror*>(value)->length = patched;
        }
    }
    return rkp_original_i2d ? rkp_original_i2d(value, output) : 0;
}

void* rkp_find_i2d() {
    void* symbol = dlsym(RTLD_DEFAULT, "i2d_ASN1_OCTET_STRING");
    if (symbol) return symbol;
    for (const char* name : {
                 "libcrypto.so",
                 "libjavacrypto.so",
                 "/apex/com.android.conscrypt/lib64/libcrypto.so",
                 "/apex/com.android.conscrypt/lib64/libjavacrypto.so",
         }) {
        void* handle = dlopen(name, RTLD_NOW | RTLD_NOLOAD);
        if (!handle) handle = dlopen(name, RTLD_NOW);
        if (!handle) continue;
        symbol = dlsym(handle, "i2d_ASN1_OCTET_STRING");
        if (symbol) return symbol;
    }
    return nullptr;
}
} // namespace

extern "C" __attribute__((visibility("default"))) bool omk_rkp_boot_install() {
    if (rkp_installed.load(std::memory_order_acquire)) return true;
    void* symbol = rkp_find_i2d();
    if (!symbol) {
        __android_log_print(ANDROID_LOG_INFO, "OMK-RKP",
                "RKP boot hook symbol unavailable");
        return false;
    }
    const int result = DobbyHook(symbol, reinterpret_cast<void*>(rkp_i2d),
            reinterpret_cast<void**>(&rkp_original_i2d));
    if (result != 0 || !rkp_original_i2d) {
        __android_log_print(ANDROID_LOG_INFO, "OMK-RKP",
                "RKP boot hook installation failed");
        return false;
    }
    rkp_installed.store(true, std::memory_order_release);
    __android_log_print(ANDROID_LOG_INFO, "OMK-RKP",
            "RKP map[8] boot-state hook installed");
    return true;
}
