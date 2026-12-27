# shellcheck disable=SC2034
SKIPUNZIP=1

SONAME="CustomMyKeymint"
SUPPORTED_ABIS="arm64 arm64-v8a"
MIN_SDK=31

# Detect kernel release & GKI KMI early so Root/LKM/GKI mode can be reported accurately.
parse_kmi() {
  _rel="$1"
  _majmin=$(printf '%s' "$_rel" | sed -n 's/^\([0-9][0-9]*\.[0-9][0-9]*\).*/\1/p')
  _andr=$(printf '%s' "$_rel" | sed -n 's/.*-\(android[0-9][0-9]*\)-.*/\1/p')
  [ -n "$_andr" ] || _andr=$(printf '%s' "$_rel" | sed -n 's/.*-\(android[0-9][0-9]*\)$/\1/p')
  if [ -n "$_majmin" ] && [ -n "$_andr" ]; then
    printf '%s-%s' "$_andr" "$_majmin"
  fi
}

read_ko_vermagic() {
  [ -r "$1" ] || return 0
  LC_ALL=C tr '\0' '\n' <"$1" 2>/dev/null \
    | LC_ALL=C tr -cd '\040-\176\n' \
    | sed -n 's/^vermagic=//p' \
    | head -n 1
}

parse_susfs_ver() {
  printf '%s\n' "$1" | awk '
    {
      gsub(/\r/, "")
      low = tolower($0)
      if (low ~ /not[[:space:]]+supported|unsupported|error|fail|invalid|denied|usage|unrecognized|unknown|mismatch|missing|no such|cannot|can'\''t|warning|ksud|^\[-\]/) next
      if (match($0, /[vV][0-9]+\.[0-9]+(\.[0-9]+)?([._+-][0-9A-Za-z._+-]+)?/)) {
        v = substr($0, RSTART, RLENGTH)
        sub(/^V/, "v", v)
        print v
        exit
      }
      if (match($0, /(^|[^0-9.])([0-9]+\.[0-9]+(\.[0-9]+)?([._+-][0-9A-Za-z._+-]+)?)($|[^0-9A-Za-z._+-])/)) {
        seg = substr($0, RSTART, RLENGTH)
        if (match(seg, /[0-9]+\.[0-9]+(\.[0-9]+)?([._+-][0-9A-Za-z._+-]+)?/)) {
          print "v" substr(seg, RSTART, RLENGTH)
          exit
        }
      }
    }
  ' 2>/dev/null
}

read_kernel_config() {
  [ -r /proc/config.gz ] || return 1
  if command -v zcat >/dev/null 2>&1; then
    zcat /proc/config.gz 2>/dev/null
    return $?
  elif command -v gzip >/dev/null 2>&1; then
    gzip -dc /proc/config.gz 2>/dev/null
    return $?
  elif command -v toybox >/dev/null 2>&1; then
    toybox zcat /proc/config.gz 2>/dev/null
    return $?
  fi
  for _bb in /data/adb/ksu/bin/busybox /data/adb/ap/bin/busybox /data/adb/magisk/busybox; do
    if [ -x "$_bb" ]; then
      "$_bb" zcat /proc/config.gz 2>/dev/null
      return $?
    fi
  done
  return 1
}

read_dmesg() {
  if command -v dmesg >/dev/null 2>&1; then
    dmesg 2>/dev/null
    return $?
  elif [ -x /system/bin/dmesg ]; then
    /system/bin/dmesg 2>/dev/null
    return $?
  elif command -v toybox >/dev/null 2>&1; then
    toybox dmesg 2>/dev/null
    return $?
  fi
  for _bb in /data/adb/ksu/bin/busybox /data/adb/ap/bin/busybox /data/adb/magisk/busybox; do
    if [ -x "$_bb" ]; then
      "$_bb" dmesg 2>/dev/null
      return $?
    fi
  done
  return 1
}

probe_susfs_cli() {
  _bin="$1"
  [ -f "$_bin" ] && [ -x "$_bin" ] || return 1
  _raw=$("$_bin" show version 2>/dev/null | head -n 3)
  _ver=$(parse_susfs_ver "$_raw")
  if [ -n "$_ver" ]; then
    printf '%s' "$_ver"
    return 0
  fi
  _feat=$("$_bin" show enabled_features 2>/dev/null)
  case "$_feat" in
    *CONFIG_KSU_SUSFS*|*CONFIG_SUSFS*)
      printf 'available'
      return 0
      ;;
  esac
  return 1
}

list_susfs_candidates() {
  for _p in \
    /data/adb/ksu/bin/ksu_susfs \
    /data/adb/ksu/ksu_susfs \
    /data/adb/susfs4ksu/ksu_susfs \
    /data/adb/susfs4ksu/bin/ksu_susfs \
    /data/adb/ReSuSFS/ksu_susfs \
    /data/adb/ReSuSFS/bin/ksu_susfs \
    /data/adb/susfs/ksu_susfs \
    /data/adb/susfs/bin/ksu_susfs \
    /data/adb/ap/bin/ksu_susfs \
    /data/adb/magisk/ksu_susfs \
    /system/bin/ksu_susfs \
    /system/xbin/ksu_susfs \
    /vendor/bin/ksu_susfs \
    /debug_ramdisk/ksu_susfs; do
    [ -f "$_p" ] && [ -x "$_p" ] && printf '%s\n' "$_p"
  done

  _arch_tags=""
  case "$(uname -m 2>/dev/null)" in
    aarch64|arm64*) _arch_tags="arm64 aarch64" ;;
    x86_64|amd64)   _arch_tags="x86_64 amd64" ;;
  esac

  for _d in /data/adb/modules/susfs4ksu /data/adb/modules/*; do
    [ -d "$_d" ] || continue
    [ -e "$_d/disable" ] && continue
    [ -e "$_d/remove" ] && continue
    for _sub in ksu_susfs bin/ksu_susfs system/bin/ksu_susfs tools/ksu_susfs; do
      [ -f "$_d/$_sub" ] && [ -x "$_d/$_sub" ] && printf '%s\n' "$_d/$_sub"
    done
    for _a in $_arch_tags; do
      for _sub in "ksu_susfs_$_a" "bin/ksu_susfs_$_a" "tools/ksu_susfs_$_a"; do
        [ -f "$_d/$_sub" ] && [ -x "$_d/$_sub" ] && printf '%s\n' "$_d/$_sub"
      done
    done
  done

  for _d in /data/adb/*; do
    [ -d "$_d" ] || continue
    case "$_d" in
      /data/adb/modules|/data/adb/modules_update|/data/adb/omk) continue ;;
    esac
    for _sub in ksu_susfs bin/ksu_susfs; do
      [ -f "$_d/$_sub" ] && [ -x "$_d/$_sub" ] && printf '%s\n' "$_d/$_sub"
    done
  done

  _cmd=$(command -v ksu_susfs 2>/dev/null)
  [ -n "$_cmd" ] && [ -f "$_cmd" ] && [ -x "$_cmd" ] && printf '%s\n' "$_cmd"
  return 0
}

probe_susfs_dmesg() {
  read_dmesg | awk '
    {
      gsub(/\r/, "")
      low = tolower($0)
      if (low ~ /avc:|audit/) next
      if (low ~ /susfs is initialized|\[susfs_init\]/) {
        hit = 1
        line = $0
        if (tolower(line) ~ /version[[:space:]]*:/) {
          sub(/^.*[vV][eE][rR][sS][iI][oO][nN][[:space:]]*:[[:space:]]*/, "", line)
          if (match(line, /[vV]?[0-9]+\.[0-9]+(\.[0-9]+)?([._+-][0-9A-Za-z._+-]+)?/)) {
            v = substr(line, RSTART, RLENGTH)
            if (v !~ /^[vV]/) v = "v" v
            sub(/^V/, "v", v)
            ver = v
            exit
          }
        }
      } else if ($0 ~ /susfs:\[[0-9]+\]\[[0-9]+\]\[/ || $0 ~ /(^|\])[[:space:]]*susfs:[[:space:]]*(susfs_|CMD_SUSFS_|auto_|add_|set_|enable_|hide_|spoof_|try_umount)/) {
        hit = 1
      }
    }
    END {
      if (ver != "") print "ver:" ver
      else if (hit) print "hit"
    }
  ' 2>/dev/null
}

list_ksud_candidates() {
  for _k in /data/adb/ksud /data/adb/ksu/bin/ksud /system/bin/ksud; do
    [ -f "$_k" ] && [ -x "$_k" ] && printf '%s\n' "$_k"
  done
  _cmd=$(command -v ksud 2>/dev/null)
  [ -n "$_cmd" ] && [ -f "$_cmd" ] && [ -x "$_cmd" ] && printf '%s\n' "$_cmd"
  for _k in /data/app/*/*/lib/arm64/libksud.so /data/app/*/lib/arm64/libksud.so; do
    [ -f "$_k" ] && [ -x "$_k" ] || continue
    case "$_k" in
      *kernelsu*|*finasu*|*FinaSU*|*folksu*|*sukisu*|*SukiSU*|*bakasu*|*BakaSU*) printf '%s\n' "$_k" ;;
    esac
  done
}

probe_sukisu_ksud() {
  _kbin="$1"
  [ -f "$_kbin" ] && [ -x "$_kbin" ] || return 1
  _kst=$("$_kbin" susfs status 2>/dev/null | head -n 1 | tr -d '\r\n ')
  case "$_kst" in
    true|TRUE) ;;
    *) return 1 ;;
  esac
  _raw_ver=$("$_kbin" susfs version 2>/dev/null | head -n 3)
  _kver=$(parse_susfs_ver "$_raw_ver")
  [ -n "$_kver" ] || _kver="builtin"
  _impl=$("$_kbin" susfs implementation 2>/dev/null | head -n 1 | tr -d '\r\n ')
  case "$_impl" in
    builtin|lkm|unsupported|unknown) ;;
    *) _impl="builtin" ;;
  esac
  _can_direct=0
  if "$_kbin" susfs --help 2>/dev/null | grep -q 'add-sus-map'; then
    _can_direct=1
  elif "$_kbin" susfs add-sus-map --help >/dev/null 2>&1; then
    _can_direct=1
  fi
  printf '%s|%s|%s\n' "$_impl" "$_kver" "$_can_direct"
  return 0
}

probe_bakasu_ksud() {
  _kbin="$1"
  [ -f "$_kbin" ] && [ -x "$_kbin" ] || return 1
  _raw_ver=$("$_kbin" susfs show version 2>/dev/null | head -n 3)
  _kver=$(parse_susfs_ver "$_raw_ver")
  if [ -z "$_kver" ]; then
    _feat=$("$_kbin" susfs show enabled_features 2>/dev/null)
    case "$_feat" in
      *CONFIG_KSU_SUSFS*|*CONFIG_SUSFS*) _kver="builtin" ;;
      *) return 1 ;;
    esac
  fi
  _var=$("$_kbin" susfs show variant 2>/dev/null | head -n 1 | tr -d '\r\n ')
  [ -n "$_var" ] || _var="GKI"
  _can_direct=0
  if "$_kbin" susfs --help 2>/dev/null | grep -q 'add_sus_map'; then
    _can_direct=1
  elif "$_kbin" susfs add_sus_map --help >/dev/null 2>&1; then
    _can_direct=1
  fi
  printf '%s|%s|%s\n' "$_var" "$_kver" "$_can_direct"
  return 0
}

detect_ksud_meta() {
  KSUD_FLAVOR=""
  HAS_KPM=0
  [ -x /data/adb/apd ] && HAS_KPM=1
  _mcands=$(list_ksud_candidates)
  _mseen="
"
  _noglob=0
  case $- in *f*) _noglob=1 ;; esac
  set -f
  _old_ifs="$IFS"
  IFS='
'
  for _mk in $_mcands; do
    IFS="$_old_ifs"
    [ -n "$_mk" ] || continue
    case "$_mseen" in
      *"
$_mk
"*) continue ;;
    esac
    _mseen="${_mseen}${_mk}
"
    _kpm_out=$("$_mk" kpm num 2>/dev/null | head -n 1 | tr -d '\r\n ')
    if [ $? -eq 0 ]; then
      case "$_kpm_out" in
        ''|*[!0-9]*) ;;
        *)
          HAS_KPM=1
          KSUD_FLAVOR="sukisu"
          ;;
      esac
    fi
    if [ -z "$KSUD_FLAVOR" ]; then
      _kst=$("$_mk" susfs status 2>/dev/null | head -n 1 | tr -d '\r\n ')
      case "$_kst" in
        true|TRUE|false|FALSE)
          KSUD_FLAVOR="sukisu"
          ;;
        *)
          _shelp=$("$_mk" susfs --help 2>/dev/null)
          case "$_shelp" in
            *add_sus_map*slot_info*|*slot_info*add_sus_map*|*add_sus_map*set_priority_uid_filter*)
              KSUD_FLAVOR="bakasu"
              ;;
            *)
              _khelp=$("$_mk" --help 2>/dev/null)
              case "$_khelp" in
                *kpm*susfs*|*susfs*kpm*) KSUD_FLAVOR="sukisu" ;;
                *anykernel3*susfs*|*susfs*anykernel3*) KSUD_FLAVOR="bakasu" ;;
              esac
              ;;
          esac
          ;;
      esac
    fi
    [ "$HAS_KPM" = "1" ] && [ -n "$KSUD_FLAVOR" ] && break
  done
  IFS="$_old_ifs"
  [ "$_noglob" = "0" ] && set +f
}

probe_finasu_ksud() {
  _kbin="$1"
  [ -f "$_kbin" ] && [ -x "$_kbin" ] || return 1
  _kjson=$("$_kbin" susfs status 2>/dev/null | tr '\r\n' '  ')
  [ -n "$_kjson" ] || return 1
  printf '%s' "$_kjson" | grep -Eq '"detection"[[:space:]]*:[[:space:]]*\{[^}]*"status"[[:space:]]*:[[:space:]]*"compatible"' || return 1
  _raw_ver=$(printf '%s' "$_kjson" | sed -n 's/.*"detection"[[:space:]]*:[[:space:]]*{[^}]*"version"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' | head -n 1)
  _kver=$(parse_susfs_ver "$_raw_ver")
  [ -n "$_kver" ] || _kver="builtin"
  _own="builtin"
  if printf '%s' "$_kjson" | grep -Eq '"ownership"[[:space:]]*:[[:space:]]*\{[^}]*"mode"[[:space:]]*:[[:space:]]*"external"'; then
    _own="external"
  elif printf '%s' "$_kjson" | grep -Eq '"ownership"[[:space:]]*:[[:space:]]*\{[^}]*"pending"[[:space:]]*:[[:space:]]*\{'; then
    _own="switching"
  fi
  printf '%s|%s\n' "$_own" "$_kver"
  return 0
}

detect_susfs() {
  SUSFS_BIN=""
  SUSFS_BIN_STALE=""
  SUSFS_KSUD=""
  SUSFS_KSUD_TYPE=""
  SUSFS_FINASU_OWN=""
  SUSFS_SUKISU_IMPL=""
  SUSFS_KERNEL=0
  SUSFS_VER=""
  SUSFS_SOURCE="none"

  # 1. Search and handshake with ksu_susfs CLI binaries across standard/module paths.
  _cands=$(list_susfs_candidates)
  _seen="
"
  _noglob=0
  case $- in *f*) _noglob=1 ;; esac
  set -f
  _old_ifs="$IFS"
  IFS='
'
  for _cand in $_cands; do
    IFS="$_old_ifs"
    [ -n "$_cand" ] || continue
    case "$_seen" in
      *"
$_cand
"*) continue ;;
    esac
    _seen="${_seen}${_cand}
"
    _cli_ver=$(probe_susfs_cli "$_cand")
    if [ $? -eq 0 ]; then
      SUSFS_BIN="$_cand"
      SUSFS_KERNEL=1
      SUSFS_VER="$_cli_ver"
      SUSFS_SOURCE="cli"
      break
    else
      [ -z "$SUSFS_BIN_STALE" ] && SUSFS_BIN_STALE="$_cand"
    fi
  done
  IFS="$_old_ifs"
  [ "$_noglob" = "0" ] && set +f

  # 2. Check FinaSU / KSU fork built-in `ksud susfs` control plane (no external SUSFS module needed).
  if [ -z "$SUSFS_BIN" ] || [ -z "$SUSFS_VER" ] || [ "$SUSFS_VER" = "available" ]; then
    _kcands=$(list_ksud_candidates)
    _kseen="
"
    _noglob=0
    case $- in *f*) _noglob=1 ;; esac
    set -f
    _old_ifs="$IFS"
    IFS='
'
    for _ksud in $_kcands; do
      IFS="$_old_ifs"
      [ -n "$_ksud" ] || continue
      case "$_kseen" in
        *"
$_ksud
"*) continue ;;
      esac
      _kseen="${_kseen}${_ksud}
"
      _fp=$(probe_finasu_ksud "$_ksud")
      if [ $? -eq 0 ] && [ -n "$_fp" ]; then
        _fown=""
        _fver=""
        IFS='|' read -r _fown _fver <<EOF
$_fp
EOF
        IFS="$_old_ifs"
        SUSFS_KERNEL=1
        SUSFS_FINASU_OWN="$_fown"
        if [ -z "$SUSFS_VER" ] || [ "$SUSFS_VER" = "available" ] || [ "$SUSFS_VER" = "builtin" ]; then
          SUSFS_VER="$_fver"
        fi
        if [ "$_fown" = "builtin" ]; then
          SUSFS_KSUD="$_ksud"
          SUSFS_KSUD_TYPE="finasu"
          [ "$SUSFS_SOURCE" = "none" ] && SUSFS_SOURCE="finasu-ksud"
        else
          [ "$SUSFS_SOURCE" = "none" ] && SUSFS_SOURCE="finasu-ksud($_fown)"
        fi
        break
      fi
      _sp=$(probe_sukisu_ksud "$_ksud")
      if [ $? -eq 0 ] && [ -n "$_sp" ]; then
        _simpl=""
        _sver=""
        _sdir=""
        IFS='|' read -r _simpl _sver _sdir <<EOF
$_sp
EOF
        IFS="$_old_ifs"
        SUSFS_KERNEL=1
        SUSFS_SUKISU_IMPL="$_simpl"
        if [ -z "$SUSFS_VER" ] || [ "$SUSFS_VER" = "available" ] || [ "$SUSFS_VER" = "builtin" ]; then
          SUSFS_VER="$_sver"
        fi
        if [ "$_sdir" = "1" ]; then
          SUSFS_KSUD="$_ksud"
          SUSFS_KSUD_TYPE="sukisu"
          [ "$SUSFS_SOURCE" = "none" ] && SUSFS_SOURCE="sukisu-ksud"
        else
          [ "$SUSFS_SOURCE" = "none" ] && SUSFS_SOURCE="sukisu-ksud(ro)"
        fi
        break
      fi
      _bp=$(probe_bakasu_ksud "$_ksud")
      if [ $? -eq 0 ] && [ -n "$_bp" ]; then
        _bvar=""
        _bver=""
        _bdir=""
        IFS='|' read -r _bvar _bver _bdir <<EOF
$_bp
EOF
        IFS="$_old_ifs"
        SUSFS_KERNEL=1
        if [ -z "$SUSFS_VER" ] || [ "$SUSFS_VER" = "available" ] || [ "$SUSFS_VER" = "builtin" ]; then
          SUSFS_VER="$_bver"
        fi
        if [ "$_bdir" = "1" ]; then
          SUSFS_KSUD="$_ksud"
          SUSFS_KSUD_TYPE="bakasu"
          [ "$SUSFS_SOURCE" = "none" ] && SUSFS_SOURCE="bakasu-ksud"
        else
          [ "$SUSFS_SOURCE" = "none" ] && SUSFS_SOURCE="bakasu-ksud(ro)"
        fi
        break
      fi
      _kout=$("$_ksud" susfs version 2>/dev/null | head -n 3)
      _krc=$?
      _kver=""
      [ "$_krc" -eq 0 ] && _kver=$(parse_susfs_ver "$_kout")
      if [ -n "$_kver" ]; then
        SUSFS_KERNEL=1
        SUSFS_VER="$_kver"
        [ "$SUSFS_SOURCE" = "none" ] && SUSFS_SOURCE="ksud"
        break
      fi
    done
    IFS="$_old_ifs"
    [ "$_noglob" = "0" ] && set +f
  fi

  # 3. Check running kernel config (/proc/config.gz) for built-in CONFIG_KSU_SUSFS=y.
  if [ "$SUSFS_KERNEL" = "0" ]; then
    if read_kernel_config | awk '$0 == "CONFIG_KSU_SUSFS=y" || $0 == "CONFIG_SUSFS=y" { f=1; exit } END { exit !f }' 2>/dev/null; then
      SUSFS_KERNEL=1
      SUSFS_SOURCE="config.gz"
    fi
  fi

  # 4. Check kernel dmesg for susfs_init (detects built-in SUSFS and extracts version).
  if [ "$SUSFS_KERNEL" = "0" ] || [ -z "$SUSFS_VER" ] || [ "$SUSFS_VER" = "available" ]; then
    _dm=$(probe_susfs_dmesg)
    case "$_dm" in
      ver:*)
        _dm_ver=${_dm#ver:}
        SUSFS_KERNEL=1
        if [ -z "$SUSFS_VER" ] || [ "$SUSFS_VER" = "available" ] || [ "$SUSFS_VER" = "builtin" ]; then
          SUSFS_VER="$_dm_ver"
        fi
        if [ "$SUSFS_SOURCE" = "none" ]; then
          SUSFS_SOURCE="dmesg"
        elif [ "$SUSFS_SOURCE" = "config.gz" ]; then
          SUSFS_SOURCE="config.gz+dmesg"
        fi
        ;;
      hit)
        SUSFS_KERNEL=1
        [ "$SUSFS_SOURCE" = "none" ] && SUSFS_SOURCE="dmesg"
        ;;
    esac
  fi

  # 5. Fallback: check /proc/kallsyms for built-in SUSFS symbols (when unhidden).
  if [ "$SUSFS_KERNEL" = "0" ] && [ -r /proc/kallsyms ]; then
    if awk '$3 == "susfs_init" || $3 == "susfs_show_version" || $3 == "susfs_add_sus_path" || $3 == "susfs_add_sus_map" || $3 == "susfs_set_uname" || $3 == "susfs_set_cmdline_or_bootconfig" || $3 == "susfs_is_current_ksu_domain" { f=1; exit } END { exit !f }' /proc/kallsyms 2>/dev/null; then
      SUSFS_KERNEL=1
      SUSFS_SOURCE="kallsyms"
    fi
  fi

  if [ "$SUSFS_KERNEL" = "1" ] && [ -z "$SUSFS_VER" ]; then
    SUSFS_VER="builtin"
  fi
}

UNAME_R=$(uname -r 2>/dev/null)
KMI=$(parse_kmi "$UNAME_R")
IS_GKI=0
[ -n "$KMI" ] && IS_GKI=1

ROOT_IMPL="unknown"
ROOT_MODE="unknown"
ROOT_VER=""
detect_ksud_meta

if [ "$BOOTMODE" ] && [ "$KSU" ]; then
  ROOT_IMPL="KernelSU"
  if [ "$KSU_SUKISU" = "true" ] || [ "$KSU_SUKISU" = "1" ] \
    || [ "$KSUD_FLAVOR" = "sukisu" ]; then
    ROOT_IMPL="SukiSU"
  elif [ "$BAKASU" = "true" ] || [ "$BAKASU" = "1" ] \
    || [ "$KSU_BAKASU" = "true" ] || [ "$KSU_BAKASU" = "1" ] \
    || [ "$KSUD_FLAVOR" = "bakasu" ]; then
    ROOT_IMPL="BakaSU"
  else
    case "$KSU_VER" in
      *SukiSU*|*sukisu*|*Nova*) ROOT_IMPL="SukiSU" ;;
      *BakaSU*|*bakasu*) ROOT_IMPL="BakaSU" ;;
    esac
  fi
  if [ "$KSU_LKM" = "true" ] || [ "$KSU_LKM" = "1" ] \
    || [ "$KSU_RUNTIME_MODE" = "lkm" ] || [ "$KSU_RUNTIME_MODE" = "late-load" ] \
    || [ "$KSU_LATE_LOAD" = "1" ] \
    || [ -f /sys/module/kernelsu/initstate ] \
    || [ -f /sys/module/ksu_lkm/initstate ] \
    || [ -f /sys/module/sukisu/initstate ] \
    || [ -f /sys/module/bakasu/initstate ] \
    || ([ -r /proc/modules ] && awk '$1 == "kernelsu" || $1 == "ksu_lkm" || $1 == "sukisu" || $1 == "bakasu" { f=1 } END { exit !f }' /proc/modules 2>/dev/null); then
    ROOT_MODE="LKM"
  elif [ "$IS_GKI" = "1" ]; then
    ROOT_MODE="GKI"
  else
    ROOT_MODE="Non-GKI"
  fi
  ROOT_VER="kernel:${KSU_KERNEL_VER_CODE:-?} / ksud:${KSU_VER_CODE:-?}"
  [ -n "$KSU_RUNTIME_MODE" ] && ROOT_VER="${ROOT_VER} / mode:${KSU_RUNTIME_MODE}"
  [ -n "$KSU_VER" ] && ROOT_VER="${KSU_VER} (${ROOT_VER})"
  ui_print "- Installing from ${ROOT_IMPL} [${ROOT_MODE} 模式]"
  ui_print "- ${ROOT_IMPL} version: $ROOT_VER"
  if command -v magisk >/dev/null 2>&1; then
    ui_print "*********************************************************"
    ui_print "! Multiple root implementation is NOT supported!"
    ui_print "! Please uninstall Magisk before installing CustomMyKeymint"
    abort    "*********************************************************"
  fi
elif [ "$BOOTMODE" ] && [ "$APATCH" ]; then
  ROOT_IMPL="APatch"
  ROOT_MODE=$([ "$IS_GKI" = "1" ] && printf 'GKI' || printf 'Non-GKI')
  ROOT_VER="${APATCH_VER:-unknown} (${APATCH_VER_CODE:-?})"
  ui_print "- Installing from APatch [${ROOT_MODE} 内核]"
  ui_print "- APatch version: $ROOT_VER"
elif [ "$BOOTMODE" ] && [ "$MAGISK_VER_CODE" ]; then
  ROOT_IMPL="Magisk"
  ROOT_MODE=$([ "$IS_GKI" = "1" ] && printf 'GKI' || printf 'Non-GKI')
  ROOT_VER="${MAGISK_VER:-unknown} (${MAGISK_VER_CODE:-?})"
  ui_print "- Installing from Magisk [${ROOT_MODE} 内核]"
  ui_print "- Magisk version: $ROOT_VER"
else
  ui_print "*********************************************************"
  ui_print "! Install from recovery is not supported"
  ui_print "! Please install from KernelSU, APatch or Magisk app"
  abort    "*********************************************************"
fi

VERSION=$(grep_prop version "${TMPDIR}/module.prop")
ui_print "- Installing $SONAME $VERSION"

# check architecture
support=false
for abi in $SUPPORTED_ABIS
do
  if [ "$ARCH" = "$abi" ]; then
    support=true
  fi
done
if [ "$support" = "false" ]; then
  abort "! Unsupported platform: $ARCH"
else
  ui_print "- Device platform: $ARCH"
fi

# check android
if [ "$API" -lt $MIN_SDK ]; then
  ui_print "! Unsupported sdk: $API"
  abort "! Minimal supported sdk is $MIN_SDK"
else
  ui_print "- Device sdk: $API"
fi

ui_print "- Extracting verify.sh"
unzip -o "$ZIPFILE" 'verify.sh' -d "$TMPDIR" >&2
if [ ! -f "$TMPDIR/verify.sh" ]; then
  ui_print "*********************************************************"
  ui_print "! Unable to extract verify.sh!"
  ui_print "! This zip may be corrupted, please try downloading again"
  abort    "*********************************************************"
fi
. "$TMPDIR/verify.sh"
extract "$ZIPFILE" 'customize.sh'  "$TMPDIR/.vunzip"
extract "$ZIPFILE" 'verify.sh'     "$TMPDIR/.vunzip"

ui_print "- Extracting module files"
extract "$ZIPFILE" 'module.prop'     "$MODPATH"
extract "$ZIPFILE" 'post-fs-data.sh' "$MODPATH"
extract "$ZIPFILE" 'service.sh'      "$MODPATH"
extract "$ZIPFILE" 'uninstall.sh'    "$MODPATH"
extract "$ZIPFILE" 'sepolicy.rule'   "$MODPATH"
extract "$ZIPFILE" 'daemon'          "$MODPATH"
extract "$ZIPFILE" 'daemon-injector' "$MODPATH"
extract "$ZIPFILE" 'injector.toml'   "$MODPATH"
extract "$ZIPFILE" 'keybox.xml'      "$MODPATH"
extract "$ZIPFILE" 'webroot.manifest' "$MODPATH"
extract "$ZIPFILE" 'keybox-auto-mirror.sh' "$MODPATH"
extract "$ZIPFILE" 'keybox-takr-check.sh' "$MODPATH"
extract "$ZIPFILE" 'gki-guard.sh' "$MODPATH"
extract "$ZIPFILE" 'boot-guard.sh' "$MODPATH"
extract "$ZIPFILE" 'pif-import.sh' "$MODPATH"
extract "$ZIPFILE" 'boot-hash.sh' "$MODPATH"

while IFS= read -r asset || [ -n "$asset" ]; do
  case "$asset" in
    webroot/*) ;;
    *) abort "! Invalid WebUI asset path: $asset" ;;
  esac
  extract "$ZIPFILE" "$asset" "$MODPATH"
done < "$MODPATH/webroot.manifest"

chmod 755 "$MODPATH/daemon" "$MODPATH/daemon-injector" \
  "$MODPATH/post-fs-data.sh" "$MODPATH/service.sh" "$MODPATH/uninstall.sh" \
  "$MODPATH/keybox-auto-mirror.sh" "$MODPATH/keybox-takr-check.sh" \
  "$MODPATH/gki-guard.sh" "$MODPATH/boot-guard.sh" \
  "$MODPATH/pif-import.sh" "$MODPATH/boot-hash.sh"
find "$MODPATH/webroot" -type d -exec chmod 0755 {} \;
find "$MODPATH/webroot" -type f -exec chmod 0644 {} \;
chmod 0644 "$MODPATH/webroot.manifest"


if [ "$ARCH" = "x64" ] || [ "$ARCH" = "x86_64" ]; then
  ui_print "- Using packaged x64 binaries"
  BINDIR="$MODPATH/libs/x86_64"
  ZYGISK_ABI="x86_64"
  extract "$ZIPFILE" 'libs/x86_64/keymint' "$MODPATH"
  extract "$ZIPFILE" 'libs/x86_64/inject'  "$MODPATH"
elif [ "$ARCH" = "arm64" ] || [ "$ARCH" = "arm64-v8a" ]; then
  ui_print "- Using packaged arm64 binaries"
  BINDIR="$MODPATH/libs/arm64-v8a"
  ZYGISK_ABI="arm64-v8a"
  extract "$ZIPFILE" 'libs/arm64-v8a/keymint' "$MODPATH"
  extract "$ZIPFILE" 'libs/arm64-v8a/inject'  "$MODPATH"
else
  abort "! Unsupported platform: $ARCH"
fi

[ -f "$BINDIR/keymint" ] || abort "! Missing $BINDIR/keymint"
[ -f "$BINDIR/inject" ] || abort "! Missing $BINDIR/inject"
chmod 755 "$BINDIR/keymint" "$BINDIR/inject"

ui_print "- Extracting Zygisk PIF payload"
extract "$ZIPFILE" "zygisk/$ZYGISK_ABI.so" "$MODPATH"
extract "$ZIPFILE" "libs/$ZYGISK_ABI/libomk_engineer.so" "$MODPATH"
[ -f "$MODPATH/zygisk/$ZYGISK_ABI.so" ] || abort "! Missing Zygisk PIF payload"
chmod 755 "$MODPATH/zygisk/$ZYGISK_ABI.so"

CONFIG_DIR=/data/adb/omk
mkdir -p "$CONFIG_DIR"
rm -f "$CONFIG_DIR/restart.keymint" "$CONFIG_DIR/restart.injector" "$CONFIG_DIR/restart.all"
rm -f "$CONFIG_DIR/keymint" "$CONFIG_DIR/inject" "$CONFIG_DIR/injector" # clean up old hot-update binaries
rm -f "$CONFIG_DIR/gki-cmdline.txt" "$CONFIG_DIR/gki-guard.state" 2>/dev/null

if [ ! -e "$CONFIG_DIR/omkdata" ] && [ ! -L "$CONFIG_DIR/omkdata" ]; then
  ln -s /data/misc/keystore/omk "$CONFIG_DIR/omkdata"
fi

# This build is based on CMK 1.4.6-299 and keeps its original features. Remove
# files/state that belong to previously installed custom 1.5.x-only additions.
for _old in l1-mode.sh l1-perm-guard.sh strongbox-hide.sh \
            strongbox-status.sh rkp-boot.sh rkp_vb_service.sh rkp_vb_uninstall.sh \
            rkpvb_lkm.sh rkp_vb.manifest; do
  rm -f "$MODPATH/$_old" 2>/dev/null
done
find "$MODPATH/lkm" -type f ! -name 'omk_gki_hide.ko' -delete 2>/dev/null || true
rm -f "$MODPATH"/webroot/assets/l1-mode.* \
  "$MODPATH"/webroot/assets/strongbox-status-* "$MODPATH"/webroot/assets/rkp-boot-* \
  "$MODPATH"/webroot/assets/tools-switches.js "$MODPATH"/webroot/assets/tools-switches.css 2>/dev/null
rm -f "$MODPATH"/webroot/assets/index-B5UOklRg.js "$MODPATH"/webroot/assets/index-B5UOklRg.js.sha256 \
  "$MODPATH"/webroot/assets/style-BAHzlmFX.css "$MODPATH"/webroot/assets/style-BAHzlmFX.css.sha256 \
  "$MODPATH"/webroot/assets/index-DFpoJekF.js "$MODPATH"/webroot/assets/index-DFpoJekF.js.sha256 \
  "$MODPATH"/webroot/assets/style-D4yezYSA.css "$MODPATH"/webroot/assets/style-D4yezYSA.css.sha256 2>/dev/null
rm -f "$MODPATH"/webroot/assets/index-8699f75f.js "$MODPATH"/webroot/assets/index-8699f75f.js.sha256 \
  "$MODPATH"/webroot/assets/style-8b4f082e.css "$MODPATH"/webroot/assets/style-8b4f082e.css.sha256 \
  "$MODPATH"/webroot/assets/pif-import.js "$MODPATH"/webroot/assets/pif-import.js.sha256 \
  "$MODPATH"/webroot/assets/pif-import.css "$MODPATH"/webroot/assets/pif-import.css.sha256 \
  "$MODPATH"/webroot/assets/index-317.js "$MODPATH"/webroot/assets/index-317.js.sha256 \
  "$MODPATH"/webroot/assets/style-320.css "$MODPATH"/webroot/assets/style-320.css.sha256 \
  "$MODPATH"/webroot/assets/style-318.css "$MODPATH"/webroot/assets/style-318.css.sha256 \
  "$MODPATH"/webroot/assets/index-310.js "$MODPATH"/webroot/assets/index-310.js.sha256 \
  "$MODPATH"/webroot/assets/tools-switches-*.js "$MODPATH"/webroot/assets/tools-switches-*.js.sha256 \
  "$MODPATH"/webroot/assets/tools-switches-*.css "$MODPATH"/webroot/assets/tools-switches-*.css.sha256 \
  "$MODPATH"/webroot/assets/drm-spoof-* "$MODPATH"/webroot/assets/rkp-selfsign-* 2>/dev/null
rm -rf /data/adb/rkp_vb_green /data/misc/keystore/omk/data/rkp_vb 2>/dev/null
rm -f /data/adb/omk/l1-perm-enabled /data/adb/omk/l1-perm-guard.pid \
  /data/adb/omk/strongbox-hide.pid /data/adb/omk/strongbox-hide.log \
  /data/adb/omk/strongbox-feature.mounted /data/adb/omk/strongbox-mode.active \
  /data/adb/omk/strongbox-hide.applied 2>/dev/null

# Fix an empty/malformed trust.vb_hash left by older custom builds.
# Valid custom Boot Hash values (auto/random/64 hex) are preserved.
if [ -r /data/misc/keystore/omk/config.toml ]; then
  _cfg=/data/misc/keystore/omk/config.toml
  _tmp="${_cfg}.base-clean.$$"
  if awk '
    /^[[:space:]]*\[/ { trust = ($0 ~ /^[[:space:]]*\[[[:space:]]*trust[[:space:]]*\]([[:space:]]*#.*)?[[:space:]]*$/) }
    trust && $0 ~ /^[[:space:]]*vb_hash[[:space:]]*=/ {
      line = $0
      sub(/^[^=]*=[[:space:]]*/, "", line)
      sub(/[[:space:]]*#.*$/, "", line)
      gsub(/^"|"$/, "", line)
      gsub(/[[:space:]]/, "", line)
      if (line == "auto" || line == "random" || (length(line) == 64 && line ~ /^[0-9a-fA-F]+$/)) {
        print $0
      } else {
        print "vb_hash = \"auto\""
      }
      next
    }
    { print }
  ' "$_cfg" >"$_tmp" 2>/dev/null; then
    chown 1017:1017 "$_tmp" 2>/dev/null
    chmod 0600 "$_tmp" 2>/dev/null
    mv -f "$_tmp" "$_cfg" 2>/dev/null || rm -f "$_tmp" 2>/dev/null
  else
    rm -f "$_tmp" 2>/dev/null
  fi
fi

# Replace known older/expiring RKP Keyboxes with the bundled newer chain.
# A user-provided custom Keybox (hash not listed here) is left untouched.
TARGET_KEYBOX=/data/misc/keystore/omk/keybox.xml
if [ -f "$TARGET_KEYBOX" ] && command -v sha256sum >/dev/null 2>&1; then
  _kb_sha=$(sha256sum "$TARGET_KEYBOX" 2>/dev/null | awk '{print $1}')
  case "$_kb_sha" in
    52fa1646bcce821a0a6d50f0ab21d0eed6eb8cec64f4c73b23f09c4c16a8ce71|07e58d4083a5f2f696cfe02412dab6ad9456b3c0228f655fef39727b29463d97|0a6df74a19646fceedadfe94659ea88979f4d4ab9125c2a1360d38a5ff542105|1745508f6059aba91c930997d19d43a27baf77c436973f70f1c0530690190e02|1e59118fbed898bb175a23bd1bc53e15f3e7e9f3282244ed61419fb41dbd4939|22757ce44849dbac0e87aef3dbbd2ea6224e99fac223000ea7f1c37f185142f1|275861ee65fb8ac6088769b0af425dbd09b06e7706f532aac309fc7827b548e1|2a4cd97a0359e020a5d305e159b8ca02da61f2a4ae9e47488360b1762fd7aa52|434608035ea9eada4bcd27ab5f726414f05023e1b08348133b9e835c4d661662|447aaa299cd94ca53d0c0385bba05e073b8e14f2d308e18830e47c89b10dd98a|494f60b50b583adf7b775cebd6abda674903ae9ba174ea04f59ae115af4a5892|4c28b1dd6027f5f805b03f22d471fb8829482c8bd62f4e1c4510db42ab50b7ca|526f7147a1ba660d401fe3687a3b8f5aeafe74ba8bc3d0bd3ef16c2f5f063bf3|56965bb8d95c772ccedc8efbb8632d37d2b600c12da606951f721caf6b27f854|5c8cb53c642c1afd98ec2fb3b3361cafac4977c11affccd7ab810b04b2337d40|610ae0d8f17a5e00fae004cf8b2b684e8122d2d6369c953f7c3893dc1c356a88|652978714ce2e273231637dd4ee5769be253fb0395c71201d03962f7be7d41eb|6c6856623e68f10d6937f50e07a58b5a317f7ee3842cff0562a3f98b222d4226|730b9dd6aee5cea305c8d13321b5dad695cde56debf435c88006f9393520033c|7413b42a395c24e370d7bd3453adb4bc24ed0a260f0bce8f4d09b02c9422f338|7e79fb353788e7c8fcbe30afdb97adada5472f443261b1116a6cc527a4caae50|7e7a30c64ca39da3e2821a0159b94f3074241f727fadf8250b03f613f5bfc5a0|85c4698dee55bb2f1f60c8231818f913f96924fdecf2f17907c6a61d78f07d88|881c72a70ef4cc3b1c40e22245f4e99ea3f96a85fbbb36927186bc9389710a58|8cf1cbc6838f96c94c9403667478dba3f179043b21c062c6ba414887fd06bf1f|8fbc2a3f28ca78f7e5638f02fd3eb9dcef7ce4c75b99dca7aefa028c06339260|98755f6bb32dff6259e81b975d5a578c3a480749745279ce5d55478310b2ab08|994da97a6bdc107405e8320598a0259ef21df085228d13cd630d8e1968f808ac|a06602eebe6d3f1391b70fe06245a5ad20319d33231b455ec97f6f45bc7dd460|a0d27f6a6f6525ce841a086d2a43533b7ceaedcff93f653b2088cb824714f16e|a462af324007f81aeb5fc3e9139039973cb55a0a86fbc4d5d082fdfc753e3a26|b3273d18c0d184237e253c1cfceff136b1d6f66824f4dc59a956998857cb9c3b|b8610055cb2949365b9fab92d036b69bfd54f812a0435b377ee36a4ecacf7e31|c54e5de9f93310c2f65d9f10b17f41a144696b7bfc56b57d677f221df3896d3e|c84b1c81c5d9d9655fa5121042c628e776355996d746631f64fa2d5af11862ca|c86c842892a2238eb43f3387e1cc206b04c7c974877e445c5f66917459a0ea3b|cc8c6837999bc3c6ec68771f4de946edc8ab7cd0e5deef38b991bef28538898a|cf065189f28f11af1028a579e29a6d1cc11004898da56386977c8ea5e5b8eb11|d0374f10e41152fcecf9655fdc1955a4a75ec336c523803f010d994cbc26aec4|d5b4152b1cfeeb149dbf4889c5cef61a69d16364a18c38c57bcffc26bc5229b1|dff32ebd9c264ad1559e58b66be5905a61104607ef293b0752c7cbc39b00b910|e7554aed7c499fe8a1d195026494d0040d25bcd1dfe30db3c1fc844cae1717fb|ec4961ba4768ad2c514e46dbbba2ad138c55b52d2b47b4a53e3dda71d787f71d|f3099b2b97c43ccd40c5c6a0faecc9b253d8e56bd107efa99abc9c33250a34b8|faf7f0fa3dc2d5c0669be526fb9e7c40ff608c1adc2b8487b9c5ba54b63b3ba0)
      if [ -f "$MODPATH/keybox.xml" ]; then
        cp -f "$MODPATH/keybox.xml" "$TARGET_KEYBOX" 2>/dev/null &&
          chmod 0600 "$TARGET_KEYBOX" 2>/dev/null &&
          chown 1017:1017 "$TARGET_KEYBOX" 2>/dev/null &&
          ui_print "- Updated old/expiring RKP Keybox to the newer bundled chain"
      fi
      ;;
  esac
fi

# Extract optional bundled LKM (.ko) for matching KMI or generic path if present in ZIP.
_zip_list=$(unzip -l "$ZIPFILE" 2>/dev/null)
_extract_optional_ko() {
  _entry="$1"
  printf '%s\n' "$_zip_list" | awk -v e="$_entry" '$NF == e { f=1 } END { exit !f }' || return 1
  if printf '%s\n' "$_zip_list" | awk -v e="${_entry}.sha256" '$NF == e { f=1 } END { exit !f }'; then
    extract "$ZIPFILE" "$_entry" "$MODPATH"
  else
    unzip -o "$ZIPFILE" "$_entry" -d "$MODPATH" >/dev/null 2>&1 || return 1
  fi
  [ -f "$MODPATH/$_entry" ] && chmod 644 "$MODPATH/$_entry" 2>/dev/null
  return 0
}
if [ -n "$KMI" ]; then
  _extract_optional_ko "lkm/$KMI/omk_gki_hide.ko" || true
fi
_extract_optional_ko "lkm/omk_gki_hide.ko" || true

# Detect SUSFS (kernel built-in + userspace CLI) & standalone LKM (.ko) coexistence.
detect_susfs

LKM_FILE=""
if [ -n "$KMI" ] && [ -f "$MODPATH/lkm/$KMI/omk_gki_hide.ko" ]; then
  LKM_FILE="$MODPATH/lkm/$KMI/omk_gki_hide.ko"
elif [ -f "$MODPATH/lkm/omk_gki_hide.ko" ]; then
  LKM_FILE="$MODPATH/lkm/omk_gki_hide.ko"
elif [ -f "$CONFIG_DIR/omk_gki_hide.ko" ]; then
  LKM_FILE="$CONFIG_DIR/omk_gki_hide.ko"
fi

LKM_VERMAGIC=""
LKM_VER_TOKEN=""
LKM_KMI=""
LKM_MATCH="none"
if [ -n "$LKM_FILE" ]; then
  LKM_VERMAGIC=$(read_ko_vermagic "$LKM_FILE")
  LKM_VER_TOKEN=$(printf '%s' "$LKM_VERMAGIC" | awk '{print $1}')
  LKM_KMI=$(parse_kmi "$LKM_VER_TOKEN")
  if [ -n "$KMI" ] && [ -n "$LKM_KMI" ]; then
    if [ "$KMI" = "$LKM_KMI" ]; then
      LKM_MATCH="matched"
    else
      LKM_MATCH="mismatch"
    fi
  elif [ -n "$LKM_VER_TOKEN" ] && [ "$LKM_VER_TOKEN" = "$UNAME_R" ]; then
    LKM_MATCH="matched"
  else
    LKM_MATCH="unverified"
  fi
fi

HAS_SUSFS=0
[ "$SUSFS_KERNEL" = "1" ] && HAS_SUSFS=1
HAS_SUSFS_CLI=0
[ "$SUSFS_KERNEL" = "1" ] && { [ -n "$SUSFS_BIN" ] || [ -n "$SUSFS_KSUD" ]; } && HAS_SUSFS_CLI=1
HAS_LKM=0
[ -n "$LKM_FILE" ] && [ "$LKM_MATCH" != "mismatch" ] && HAS_LKM=1

SUSFS_VER_DISP="$SUSFS_VER"
case "$SUSFS_VER_DISP" in
  ""|builtin) SUSFS_VER_DISP="内核内置" ;;
  available)  SUSFS_VER_DISP="可用" ;;
esac

# Strict GKI vs LKM profile split:
#   - LKM mode: GKI-only (SUSFS) features are strictly forbidden; only LKM + common features allowed.
#   - GKI mode: GKI features enabled automatically (safe maps hiding via SUSFS when CLI is ready; never clobbers bootconfig/webroot).
#   - Non-GKI mode: GKI-only features disabled; common features active.
if [ "$ROOT_MODE" = "LKM" ]; then
  KERNEL_PROFILE="lkm"
  GKI_ALLOWED=0
  if [ "$HAS_LKM" = "1" ]; then
    DRIVER_MODE="lkm_only"
    DRIVER_DESC="LKM 模式 · 已启用独立 LKM (${LKM_VER_TOKEN:-omk_gki_hide.ko})，已禁用 GKI 专属功能"
    _cfg_enabled=1; _cfg_maps=0; _cfg_lkm=1
  else
    DRIVER_MODE="lkm_userspace"
    DRIVER_DESC="LKM 模式 · 仅启用通用功能（已禁用 GKI 专属功能）"
    _cfg_enabled=0; _cfg_maps=0; _cfg_lkm=0
  fi
elif [ "$IS_GKI" = "1" ]; then
  KERNEL_PROFILE="gki"
  GKI_ALLOWED=1
  if [ "$HAS_SUSFS_CLI" = "1" ] && [ "$HAS_LKM" = "1" ]; then
    DRIVER_MODE="dual_gki_lkm"
    DRIVER_DESC="GKI 模式 · 已自动启用 SUSFS (${SUSFS_VER_DISP}) maps 隐身 + LKM 备用"
    _cfg_enabled=1; _cfg_maps=1; _cfg_lkm=1
  elif [ "$HAS_SUSFS_CLI" = "1" ]; then
    DRIVER_MODE="gki_susfs"
    DRIVER_DESC="GKI 模式 · 已自动启用 SUSFS (${SUSFS_VER_DISP}) maps 隐身"
    _cfg_enabled=1; _cfg_maps=1; _cfg_lkm=0
  elif [ "$HAS_SUSFS" = "1" ] && [ "$HAS_LKM" = "1" ]; then
    DRIVER_MODE="gki_susfs_builtin_lkm"
    DRIVER_DESC="GKI 模式 · 已检测到内核内置 SUSFS (${SUSFS_VER_DISP})（无可用 ksu_susfs 工具）· 已启用独立 LKM (${LKM_VER_TOKEN:-omk_gki_hide.ko})"
    _cfg_enabled=1; _cfg_maps=0; _cfg_lkm=1
  elif [ "$HAS_SUSFS" = "1" ]; then
    DRIVER_MODE="gki_susfs_builtin"
    if [ -n "$SUSFS_BIN_STALE" ]; then
      DRIVER_DESC="GKI 模式 · 已检测到内核内置 SUSFS (${SUSFS_VER_DISP})（ksu_susfs 工具不兼容，已启用通用功能）"
    else
      DRIVER_DESC="GKI 模式 · 已检测到内核内置 SUSFS (${SUSFS_VER_DISP})（未检出 ksu_susfs 工具，已启用通用功能）"
    fi
    _cfg_enabled=0; _cfg_maps=1; _cfg_lkm=0
  elif [ "$HAS_LKM" = "1" ]; then
    DRIVER_MODE="lkm_only"
    DRIVER_DESC="GKI 模式 (未检测到 SUSFS) · 已启用独立 LKM (${LKM_VER_TOKEN:-omk_gki_hide.ko})"
    _cfg_enabled=1; _cfg_maps=0; _cfg_lkm=1
  else
    DRIVER_MODE="gki_userspace"
    DRIVER_DESC="GKI 模式 (未检测到 SUSFS) · 已启用通用功能"
    _cfg_enabled=0; _cfg_maps=1; _cfg_lkm=0
  fi
else
  KERNEL_PROFILE="non_gki"
  GKI_ALLOWED=0
  DRIVER_MODE="userspace_only"
  DRIVER_DESC="非 GKI 模式 · 仅启用通用功能（已禁用 GKI 专属功能）"
  _cfg_enabled=0; _cfg_maps=0; _cfg_lkm=0
fi

# Write profile-matched gki-guard.conf automatically on install.
{
  printf 'profile=%s\n' "$KERNEL_PROFILE"
  printf 'enabled=%s\n' "$_cfg_enabled"
  printf 'cmdline=0\n'
  printf 'maps=%s\n' "$_cfg_maps"
  printf 'uname=0\n'
  printf 'paths=0\n'
  printf 'lkm=%s\n' "$_cfg_lkm"
  printf 'uname_val=auto\n'
} >"$CONFIG_DIR/gki-guard.conf" 2>/dev/null
chmod 600 "$CONFIG_DIR/gki-guard.conf" 2>/dev/null

{
  printf 'install_time=%s\n' "$(date '+%Y-%m-%d %H:%M:%S' 2>/dev/null)"
  printf 'module_version=%s\n' "$VERSION"
  printf 'root_impl=%s\n' "$ROOT_IMPL"
  printf 'root_mode=%s\n' "$ROOT_MODE"
  printf 'root_ver=%s\n' "$ROOT_VER"
  printf 'kernel_profile=%s\n' "$KERNEL_PROFILE"
  printf 'gki_allowed=%s\n' "$GKI_ALLOWED"
  printf 'is_gki=%s\n' "$IS_GKI"
  printf 'kmi=%s\n' "$KMI"
  printf 'uname_r=%s\n' "$UNAME_R"
  printf 'susfs_kernel=%s\n' "$SUSFS_KERNEL"
  printf 'susfs_source=%s\n' "$SUSFS_SOURCE"
  printf 'susfs_bin=%s\n' "$SUSFS_BIN"
  printf 'susfs_ksud=%s\n' "$SUSFS_KSUD"
  printf 'susfs_ksud_type=%s\n' "$SUSFS_KSUD_TYPE"
  printf 'susfs_finasu_own=%s\n' "$SUSFS_FINASU_OWN"
  printf 'susfs_sukisu_impl=%s\n' "$SUSFS_SUKISU_IMPL"
  printf 'susfs_bin_stale=%s\n' "$SUSFS_BIN_STALE"
  printf 'susfs_ver=%s\n' "$SUSFS_VER"
  printf 'has_kpm=%s\n' "$HAS_KPM"
  printf 'lkm_file=%s\n' "$LKM_FILE"
  printf 'lkm_vermagic=%s\n' "$LKM_VERMAGIC"
  printf 'lkm_kmi=%s\n' "$LKM_KMI"
  printf 'lkm_match=%s\n' "$LKM_MATCH"
  printf 'driver_mode=%s\n' "$DRIVER_MODE"
} >"$CONFIG_DIR/install-env.state" 2>/dev/null
chmod 600 "$CONFIG_DIR/install-env.state" 2>/dev/null

ui_print "*********************************************************"
ui_print "- LKM / GKI 模式检测与自动功能分流"
ui_print "- 模块版本: $VERSION"
ui_print "- Root 模式: ${ROOT_IMPL} [${ROOT_MODE}] (${ROOT_VER})"
if [ "$IS_GKI" = "1" ]; then
  ui_print "- 内核类型: GKI 2.0 (KMI: $KMI)"
else
  ui_print "- 内核类型: 非 GKI / 传统内核"
fi
ui_print "- 内核版本: ${UNAME_R:-unknown}"
ui_print "- 生效方案: $DRIVER_DESC"
if [ "$GKI_ALLOWED" = "0" ]; then
  ui_print "- 功能隔离: 当前为 ${KERNEL_PROFILE} 模式，GKI 专属功能（SUSFS 隐身）已严格锁定禁用"
else
  ui_print "- 功能隔离: 当前为 GKI 模式，已解锁并自动启用对应 GKI 功能"
fi
if [ "$HAS_SUSFS" = "1" ] && [ "$GKI_ALLOWED" = "1" ]; then
  if [ -n "$SUSFS_BIN" ]; then
    ui_print "- SUSFS 状态: 已检测到内核内置 (${SUSFS_VER_DISP}, 来源: ${SUSFS_SOURCE}) · 工具: $SUSFS_BIN"
  elif [ -n "$SUSFS_KSUD" ] && [ "$SUSFS_KSUD_TYPE" = "sukisu" ]; then
    ui_print "- SUSFS 状态: 已直连 SukiSU 内置 SUSFS (${SUSFS_VER_DISP}, 免外置模块) · 后端: $SUSFS_KSUD"
  elif [ -n "$SUSFS_KSUD" ] && [ "$SUSFS_KSUD_TYPE" = "bakasu" ]; then
    ui_print "- SUSFS 状态: 已直连 BakaSU 内置 SUSFS (${SUSFS_VER_DISP}, 免外置模块) · 后端: $SUSFS_KSUD"
  elif [ -n "$SUSFS_KSUD" ]; then
    ui_print "- SUSFS 状态: 已直连 FinaSU 内置 SUSFS (${SUSFS_VER_DISP}, 免外置模块) · 后端: $SUSFS_KSUD"
  elif [ "$SUSFS_FINASU_OWN" = "external" ] || [ "$SUSFS_FINASU_OWN" = "switching" ]; then
    ui_print "- SUSFS 状态: 检测到 FinaSU 内置 SUSFS (${SUSFS_VER_DISP})，但当前接管模式为 ${SUSFS_FINASU_OWN}，请在 FinaSU 切回内置接管或安装 ksu_susfs"
  elif [ -n "$SUSFS_BIN_STALE" ]; then
    ui_print "- SUSFS 状态: 已检测到内核内置 (${SUSFS_VER_DISP}, 来源: ${SUSFS_SOURCE}) · 工具不兼容: $SUSFS_BIN_STALE"
  else
    ui_print "- SUSFS 状态: 已检测到内核内置 (${SUSFS_VER_DISP}, 来源: ${SUSFS_SOURCE}) · 未检出 ksu_susfs 命令行工具"
  fi
fi
if [ "$HAS_KPM" = "1" ]; then
  ui_print "- KPM 状态: 已就绪 (${ROOT_IMPL} KPM 支持)"
fi
if [ -n "$LKM_FILE" ]; then
  ui_print "- LKM 文件: $LKM_FILE"
  ui_print "- LKM 版本: ${LKM_VER_TOKEN:-unknown}${LKM_KMI:+ (KMI: $LKM_KMI)} [${LKM_MATCH}]"
  if [ "$LKM_MATCH" = "mismatch" ]; then
    ui_print "! 警告: LKM 目标 KMI ($LKM_KMI) 与当前内核 ($KMI) 不一致，运行时将自动跳过加载"
  fi
fi
ui_print "*********************************************************"
