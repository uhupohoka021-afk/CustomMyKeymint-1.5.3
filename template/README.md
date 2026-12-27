# CustomMyKeymint 增强版

> 本仓库是基于 [qwq233/OhMyKeymint](https://github.com/qwq233/OhMyKeymint) 修改的第三方版本，**不是官方版本，也不代表上游维护者**。本版本的问题请反馈至[本仓库](https://github.com/ITxiao6666/CustomMyKeymint/issues)。

面向 Android 的自定义 Keystore / KeyMint 实现，提供应用配置、Keybox 管理及配套 WebUI。

## 安装与使用

需要 **Android 12 及以上**，以及 KernelSU 或 Magisk。

1. 从本仓库的 [Releases](https://github.com/ITxiao6666/CustomMyKeymint/releases) 下载并安装模块。
2. 打开 WebUI，选择需要使用 OMK 的应用，按需导入 Keybox。
3. 高级设置及生效条件请参阅[配置指南](docs/CONFIGURATION.md)。

KernelSU 可直接从模块列表打开 WebUI；Magisk 需自行安装 KSUWebUIStandalone 或 WebUI X。
Zygisk 相关功能需另行安装并启用 Zygisk Next。

## 主要功能

- 应用包名、多用户及应用独立安全补丁配置。
- RSA / EC Keybox 导入与证书链信息查看。
- 在线密钥库（可选，默认关闭）：从社区密钥库一键下载并替换有效 Keybox；有效期不足 1 天时每小时自动定位最新有效密钥。
- 三绿预设：一键应用 Pixel 指纹、对齐补丁日期、补齐 GMS 目标并清理缓存。
- 液态玻璃 UI：全局壁纸与运行中卡片两套独立背景，支持双指缩放/拖动裁剪，背景与玻璃的透明度/模糊/亮度/高光/折射独立调节，悬浮玻璃导航。
- 密钥库管理：状态/备份/恢复/导出、立即测试、暂停定时任务、镜像日志、PIF 补丁一致性检查，更新失败/过期通知。
- 第三方镜像自动更新（可选，默认关闭）：开机后立即检查一次，之后每小时；证书已过期时立即执行。优先取 Evoker 三绿聚合（green=3、未撤销），失败再试 GitHub raw（Yurikey / kp-keybox / keyboxxBot）。
- 安全补丁同步与恢复、Pixel PIF 配置及本机 RKP Keybox 签发
- WebUI 可选的系统级 StrongBox 功能掩码。
- 运行状态诊断、主题与语言设置。
- SOTER 本地随机身份、按应用选择与 32/36 位 CPU-ID 覆盖。

Keybox 至少需要一个完整的 RSA 或 EC 条目，私钥必须与证书链匹配。
仅含 EC 条目时，RSA 密钥的认证证书也使用该 EC 私钥和证书链签名。
详细配置位于 `/data/misc/keystore/omk/`，请勿公开密钥。

## 注意事项

- 软件实现不能替代真实 TEE 或生物认证，不保证通过检测或支付认证。
- 使用前请备份重要数据，实验性功能请谨慎开启。
- KernelSU 卸载时会清除 OMK 配置及密钥数据，可能需要重新登录。其他管理器卸载后可能保留这些数据。禁用模块不会删除数据。

## Restarting keymint and injector

需要手动重启服务时，可执行对应命令：

```sh
touch /data/adb/omk/restart.keymint
touch /data/adb/omk/restart.injector
touch /data/adb/omk/restart.all
```

哪些设置需要重启服务或设备，请参阅[生效说明](docs/CONFIGURATION.md#how-changes-are-loaded)。

## 许可与致谢

使用前须阅读并同时遵守 [General License Agreement v4 或后续版本](LICENSE.md) 和 [Oh My Keymint License](LICENSE-2)。
本软件按原样提供，不作任何担保。独立标明的第三方部分仍遵循各自原有许可。

Copyright (C) 2025, 2026 James Clef <qwq233@qwq2333.top>

部分代码来自 [AOSP](https://source.android.com/)，采用 [Apache-2.0](template/AOSP.Apache-license-2.0.txt)。

Copyright 2022, The Android Open Source Project

其他第三方来源与许可见[第三方软件说明](docs/THIRD_PARTY.md)。
