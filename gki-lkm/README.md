# omk_gki_hide — CustomMyKeymint 独立 GKI 内核模块（LKM）

当你的 GKI 设备**未刷入 SUSFS** 时，可以针对目标 GKI KMI（如 `android14-6.1`、`android15-6.6`）单独编译本 `.ko` 模块，让 `gki-guard.sh` 在开机时自动加载。

## 功能
1. 替换 `/proc/cmdline`：将 `verifiedbootstate`、`vbmeta.device_state`、`flash.locked`、`veritymode`、`warranty_bit` 伪装为绿色锁定状态，并支持通过 `vb_hash=<64位十六进制>` 同步自定义 Boot Hash。
2. 清理 `uname -r`：自动剔除 `-dirty`、`-ksu`、`-sukisu`、`-kernelsu`、`-susfs` 特征词（或通过 `spoof_release=...` 自定义）。
3. 可选隐藏自身：`hide_self=1` 从 `/proc/modules` 隐身。

## 编译方法
准备对应 KMI 的 GKI 内核构建输出目录（含 `Module.symvers` 与 `.config`）：
```bash
make KDIR=/path/to/gki-kernel-out ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- LLVM=1
```

## 部署
将生成的 `omk_gki_hide.ko` 放到以下任一路径，并在模块 WebUI 的「GKI 专属内核隐身与联动」卡片里打开「5. 自动加载独立 GKI LKM」即可：
- `/data/adb/omk/omk_gki_hide.ko`
- `/data/adb/modules/oh_my_keymint/lkm/<kmi>/omk_gki_hide.ko`（例如 `lkm/android14-6.1/omk_gki_hide.ko`）
