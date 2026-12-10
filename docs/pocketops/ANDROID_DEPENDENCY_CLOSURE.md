# Android 源码依赖闭包

## 应用到平台

| 功能 | 入口与依赖 | 边界 |
|---|---|---|
| Flutter 初始化 | [main.dart](../../pocketops/lib/main.dart) → Flutter Material UI 1.13.0 及其中文本地化 → [CandidateHome](../../pocketops/lib/ui/candidate_home.dart) | 中文本地化，默认 Material 图标。框架、引擎、字体及其 notices 要与真实 APK 对账 |
| SSH 和代际 | [workspace.dart](../../pocketops/lib/ssh/workspace.dart) → 固定 dartssh2、`dart:io`、crypto | 每跳指纹通过后才读凭据。未知或变更阻断，带外核对后由用户重拨 |
| 凭据与 SAF | [MainActivity](../../pocketops/android/app/src/main/kotlin/dev/pocketops/candidate/MainActivity.kt) → Android Keystore、设备锁、SAF、AtomicFile | 原生 Kotlin，五条应用 MethodChannel，无社区原生插件声明。密钥和现有用户数据均未迁入新仓库 |
| 终端 | [terminal_page.dart](../../pocketops/lib/terminal/terminal_page.dart) → xterm_plus 4.1.0 与固定 dartssh2 PTY | 一条连接的三会话、独立输入草稿与中文 IME 路由。保留真实 Tab |
| 文件 | [read_only_sftp.dart](../../pocketops/lib/ssh/read_only_sftp.dart) 、[read_only_files.dart](../../pocketops/lib/files/read_only_files.dart) → dartssh2 SFTP 与 Kotlin SAF 下载 | 目录与读取、校验、限额、取消；远端写入保持关闭 |
| 命令助手与管理 | [command_approval.dart](../../pocketops/lib/ssh/command_approval.dart)、[bash_completion.dart](../../pocketops/lib/ssh/bash_completion.dart)、[management_probe.dart](../../pocketops/lib/ssh/management_probe.dart) | 审批后才提交，结构化 Bash 候选只改草稿。固定查询经当前 SSH 账号读取 Linux、Docker、Podman 数据 |
| 监控、诊断与导入导出 | [management_page.dart](../../pocketops/lib/management/management_page.dart)、[profile_store.dart](../../pocketops/lib/profiles/profile_store.dart)、[CandidateHome](../../pocketops/lib/ui/candidate_home.dart) | 按用户操作查询，样本在当前连接内存。脱敏诊断和非秘密 v1 配置由用户预览 |
| Android 打包 | [app/build.gradle](../../pocketops/android/app/build.gradle)、[settings.gradle](../../pocketops/android/settings.gradle)、[AndroidManifest.xml](../../pocketops/android/app/src/main/AndroidManifest.xml) | Flutter 标准插件、AGP/Kotlin、Android SDK。静态声明仅 INTERNET，备份和明文流量关闭。合并后清单须实查 |
| Rust / FRB | 原 ServerBox 有 Cargo 工作区、hook 和原生插件。批准候选独立采用 Dart + Kotlin 平台桥 | **EXCLUDED**。Android 生产入口、Pub 与 Gradle 声明均未引入 Dart FFI、Cargo 或 Flutter Rust Bridge |

## Dart 依赖边

- 应用直接保留 Flutter 3.50.1、Material UI 1.13.0、crypto 3.0.8、dartssh2 2.22.5 固定源码和 xterm_plus 4.1.0。 [应用 Pub 清单](../../pocketops/pubspec.yaml)。
- dartssh2 声明 `asn1lib ^1.5.8`、`convert ^3.1.2`、`meta ^1.16.0`、`pointycastle ^4.0.0`、`pinenacl ^0.6.0`。固定路径依赖的开发依赖不会由应用导入为生产依赖。 [dartssh2 Pub 清单](../../packages/dartssh2/pubspec.yaml)。
- Flutter SDK 固定框架提交 `ae9b586f34a8443573f82ef57c3bf914a908cbf7`，框架声明 characters、collection、listen、material_color_utilities、meta、vector_math 与 SDK sky_engine。本地化另声明 intl、path。 [Flutter 框架 Pub 清单](https://github.com/flutter/flutter/blob/ae9b586f34a8443573f82ef57c3bf914a908cbf7/packages/flutter/pubspec.yaml)、[Flutter 本地化清单](https://github.com/flutter/flutter/blob/ae9b586f34a8443573f82ef57c3bf914a908cbf7/packages/flutter_localizations/pubspec.yaml)。
- xterm_plus 的固定 Pub 版声明 meta、quiver、zmodem、convert、Flutter、equatable、collection 和 material_ui。范围还可引入 typed_data、matcher、async、cupertino_ui 等。是否按版本与许可进入 APK 由后续锁、解析图、资源与二进制对账确定。 [xterm_plus 4.1.0 元数据](https://pub.dev/api/packages/xterm_plus/versions/4.1.0)。

[源码级许可清单](dependency-license-inventory.tsv) 区分版本锁定、静态声明范围及缺证义务。独立发布分支的 `pubspec.lock` 来自 GitHub 托管解析，包含直接、传递和开发依赖。Maven 锁及实际运行证据见 [发布状态](PUBLICATION_STATUS.md)。ServerBox 根锁及历史资产清单可作为取证线索。使用它们代替 PocketOps 的解析结果会掩盖新旧依赖图差异。Android SDK/NDK、Gradle 插件、Flutter embedding/engine、Dart 运行时、Material 字体，以及 Maven AAR 和原生链接输入须按远端真实产物复核。

## 从依赖锁对账到 APK

[构建取证脚本](../../pocketops/ci/build-android.sh) 分别记录 Debug 和 Release 的结点、依赖边、制品摘要和构建 classpath。APK 核验以签名后制品 SHA-256 为主键，对照构建时的 ZIP 载荷、DEX 类匹配、实际 ELF 以及字体和通知。先列出运行时可达、开发、构建与元数据范围，再逐项判断分发和许可证据。裁剪或合并可能改变原始资源和类，缺少直接的归属证明时，发布审阅使用有证据的保守分发处置并保留原始通知。

上游取证核验锁定 Pub 归档和缓存许可文本，记录 Maven 源 JAR 候选，独立获得框架、引擎、字体归档和引擎 DEPS 可复核的源修订。候选证据标记 `INCOMPLETE`，其源摘要和文本用于后续逐组件复核。未匹配的 APK 文件、缺少版权或授权依据、未知静态链接输入，以及对应源码缺失均保留为发布阻断。 [对应源码与发布输入](SOURCE_BUNDLE.md)

## 排除与来源

`fl_build` 在原候选始终未初始化，许可证待取证。发布树无该路径及 gitlink。 [独立引导脚本](../../pocketops/ci/toolchain.sh)只用 Flutter CLI、固定发行版 Gradle 的标准 wrapper 命令和 Android SDK 接口。 [构建入口](../../pocketops/ci/build-android.sh)调 Flutter 的 Android APK 入口。来源指南为 [Flutter Android 部署](https://docs.flutter.dev/deployment/android) 与 [Gradle Wrapper](https://docs.gradle.org/current/userguide/gradle_wrapper.html)。工具链与制品的运行证据按提交记录在[发布状态](PUBLICATION_STATUS.md)。

iOS、macOS、Windows、Linux 桌面、watchOS、Web 前端、Go Agent、ServerBox Monitor、云、AI、Mosh、IronRDP、本地 shell、SQLite、上游 Rust 和相关二进制均 **EXCLUDED**。Flutter 构建负责 UI 与 Dart SSH，Android 平台桥负责 Keystore、SAF 和应用私有数据。上述功能没有生产 Rust 依赖，GitHub Actions 无需 Rust 工具链。 [子模块清单](submodule-manifest.tsv)、[二进制报告](BINARY_PROVENANCE.md)。
