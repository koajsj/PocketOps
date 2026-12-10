# Android 源码依赖闭包

## 应用到平台

| 功能 | 入口与依赖 | 边界 |
|---|---|---|
| Flutter 初始化 | [main.dart](../../pocketops/lib/main.dart) → Flutter Material、`flutter_localizations` → [CandidateHome](../../pocketops/lib/ui/candidate_home.dart) | 中文本地化，默认 Material 图标。框架、引擎、字体及其 notices 要与真实 APK 对账 |
| SSH 和代际 | [workspace.dart](../../pocketops/lib/ssh/workspace.dart) → 固定 dartssh2、`dart:io`、crypto | 每跳指纹通过后才读凭据。未知或变更阻断，带外核对后由用户重拨 |
| 凭据与 SAF | [MainActivity](../../pocketops/android/app/src/main/kotlin/dev/pocketops/candidate/MainActivity.kt) → Android Keystore、设备锁、SAF、AtomicFile | 原生 Kotlin，五条应用 MethodChannel，无社区原生插件声明。密钥和现有用户数据均未迁入新仓库 |
| 终端 | [terminal_page.dart](../../pocketops/lib/terminal/terminal_page.dart) → xterm_plus 4.1.0 与固定 dartssh2 PTY | 一条连接的三会话、独立输入草稿与中文 IME 路由。保留真实 Tab |
| 文件 | [read_only_sftp.dart](../../pocketops/lib/ssh/read_only_sftp.dart) 、[read_only_files.dart](../../pocketops/lib/files/read_only_files.dart) → dartssh2 SFTP 与 Kotlin SAF 下载 | 目录与读取、校验、限额、取消；远端写入保持关闭 |
| 命令助手与管理 | [command_approval.dart](../../pocketops/lib/ssh/command_approval.dart)、[bash_completion.dart](../../pocketops/lib/ssh/bash_completion.dart)、[management_probe.dart](../../pocketops/lib/ssh/management_probe.dart) | 审批后才提交，结构化 Bash 候选只改草稿。固定查询经当前 SSH 账号读取 Linux、Docker、Podman 数据 |
| 监控、诊断与导入导出 | [management_page.dart](../../pocketops/lib/management/management_page.dart)、[profile_store.dart](../../pocketops/lib/profiles/profile_store.dart)、[CandidateHome](../../pocketops/lib/ui/candidate_home.dart) | 按用户操作查询，样本在当前连接内存。脱敏诊断和非秘密 v1 配置由用户预览 |
| Android 打包 | [app/build.gradle](../../pocketops/android/app/build.gradle)、[settings.gradle](../../pocketops/android/settings.gradle)、[AndroidManifest.xml](../../pocketops/android/app/src/main/AndroidManifest.xml) | Flutter 标准插件、AGP/Kotlin、Android SDK。静态声明仅 INTERNET，备份和明文流量关闭。合并后清单须实查 |
| Rust / FRB | 原 ServerBox 有 Cargo 工作区、hook 和原生插件。批准候选独立采用 Dart + Kotlin 平台桥 | **BLOCKED**。同一批准候选没有 Dart FFI 入口、Cargo 工程、锁或 Rust Android 构建任务，当前源码范围没有“必需 Rust”文件可导出 |

## Dart 依赖边

- 应用直接保留 Flutter 3.50.1、同 SDK 的 `flutter_localizations`、crypto 3.0.8、dartssh2 2.22.5 固定源码和 xterm_plus 4.1.0。 [应用 Pub 清单](../../pocketops/pubspec.yaml)。
- dartssh2 声明 `asn1lib ^1.5.8`、`convert ^3.1.2`、`meta ^1.16.0`、`pointycastle ^4.0.0`、`pinenacl ^0.6.0`。固定路径依赖的开发依赖不会由应用导入为生产依赖。 [dartssh2 Pub 清单](../../packages/dartssh2/pubspec.yaml)。
- Flutter SDK 固定框架提交 `ae9b586f34a8443573f82ef57c3bf914a908cbf7`，框架声明 characters、collection、listen、material_color_utilities、meta、vector_math 与 SDK sky_engine。本地化另声明 intl、path。 [Flutter 框架 Pub 清单](https://github.com/flutter/flutter/blob/ae9b586f34a8443573f82ef57c3bf914a908cbf7/packages/flutter/pubspec.yaml)、[Flutter 本地化清单](https://github.com/flutter/flutter/blob/ae9b586f34a8443573f82ef57c3bf914a908cbf7/packages/flutter_localizations/pubspec.yaml)。
- xterm_plus 的固定 Pub 版声明 meta、quiver、zmodem、convert、Flutter、equatable、collection 和 material_ui。范围还可引入 typed_data、matcher、async、cupertino_ui 等。是否按版本与许可进入 APK 由后续锁、解析图、资源与二进制对账确定。 [xterm_plus 4.1.0 元数据](https://pub.dev/api/packages/xterm_plus/versions/4.1.0)。

[源码级许可清单](dependency-license-inventory.tsv) 区分版本锁定、静态声明范围及缺证义务。批准候选没有真实的应用 `pubspec.lock` 和 `android/app/gradle.lockfile`。ServerBox 根锁及历史资产清单可作为取证线索。使用它们代替 PocketOps 的解析结果会掩盖新旧依赖图差异。Android SDK/NDK、Gradle 插件、Flutter embedding/engine、Dart 运行时、Material 字体，以及 Maven AAR 和原生链接输入须按远端真实产物复核。

## 排除与来源

`fl_build` 在原候选始终未初始化，许可证待取证。发布树无该路径及 gitlink。 [独立引导脚本](../../pocketops/ci/toolchain.sh)只用 Flutter CLI、固定发行版 Gradle 的标准 wrapper 命令和 Android SDK 接口。 [构建入口](../../pocketops/ci/build-android.sh)调 Flutter 的 Android APK 入口。来源指南为 [Flutter Android 部署](https://docs.flutter.dev/deployment/android) 与 [Gradle Wrapper](https://docs.gradle.org/current/userguide/gradle_wrapper.html)。接口适配与工具链组合为 **NOT_VERIFIED**。

iOS、macOS、Windows、Linux 桌面、watchOS、Web 前端、Go Agent、ServerBox Monitor、云、AI、Mosh、IronRDP、本地 shell、SQLite、上游 Rust 和相关二进制均 **EXCLUDED**。当单独批准并选定实际 Flutter↔Rust 集成后，须先限定源码和 crate 图，固定 Cargo.lock、工具链与 ABI，再在同一 GitHub runner 流程补充 `cargo metadata --locked`、两 ABI 编译、来源和许可证证据。该范围选择不能由复制整棵上游来代替。 [子模块清单](submodule-manifest.tsv)、[二进制报告](BINARY_PROVENANCE.md)。
