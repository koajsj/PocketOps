# Android 源码依赖闭包

## 应用到平台

| 功能 | 入口与依赖 | 边界 |
|---|---|---|
| Flutter 初始化 | [main.dart](../../pocketops/lib/main.dart) → Flutter Material UI 1.13.0 及其中文本地化 → [CandidateHome](../../pocketops/lib/ui/candidate_home.dart) | 中文本地化，固定 SVG 转成 Dart 图标路径。框架、引擎、其他字体输入及通知要与真实 APK 对账 |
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

[源码级许可清单](dependency-license-inventory.tsv) 区分版本锁定、静态声明范围及缺证义务。发布树的 `pubspec.lock` 来自 GitHub 托管解析，含 5 个直接依赖与 29 个传递依赖，应用没有直接开发依赖。`test_api` 是传递依赖，不能据此判定应用含测试入口或最终 APK 含该包。Maven 锁及实际运行证据见 [发布状态](PUBLICATION_STATUS.md)。ServerBox 根锁及历史资产清单可作为取证线索。Android SDK/NDK、Gradle 插件、Flutter embedding/engine、Dart 运行时、实际字体条目、Maven AAR 和原生链接输入须按当前签名制品复核。

## 从依赖锁对账到 APK

[构建取证脚本](../../pocketops/ci/build-android.sh) 记录 Release 的结点、依赖边、制品摘要和构建 classpath。APK 核验以最终制品 SHA-256 为主键，对照构建时的 ZIP 载荷、DEX 类匹配、实际 ELF 以及字体和通知。先列出运行时可达、开发、构建与元数据范围，再逐项判断分发和许可证据。裁剪或合并可能改变原始资源和类，缺少直接的归属证明时，发布审阅使用有证据的保守分发处置并保留原始通知。

上游取证核验锁定 Pub 归档和缓存许可文本，记录 Maven 源 JAR 候选，独立获得框架、引擎、矢量图标和引擎 DEPS 可复核的源修订。候选证据标记 `INCOMPLETE`，其源摘要和文本用于后续逐组件复核。未匹配的 APK 文件、缺少版权或授权依据、未知静态链接输入，以及对应源码缺失均保留为发布阻断。 [对应源码与发布输入](SOURCE_BUNDLE.md)

### 固定 Android 引擎输入

| 组件 | 固定来源和 Android 用途 | 正文来源核对 |
|---|---|---|
| FreeType | `db7276f`，Android Skia 字形路径启用 FreeType。 [Skia 配置](https://github.com/google/skia/blob/0e5d8d1be81b22f5529a41cf4810dd89b63527ba/gn/skia.gni) · [源归档](https://flutter.googlesource.com/third_party/freetype2/+archive/db7276fd53cda30c7f0fcd6b11e2e8f43b4b5e82.tar.gz) | 19/19 组，其中上游原文 `docs/FTL.TXT`。 |
| HarfBuzz | `49844c3`，Android shell 的 `txt` 构建依赖及 `font-subset` 工具使用该库。 [引擎文本构建](https://github.com/flutter/flutter/blob/4d35714800b9266b6693a58e1225ecd7e9e45ed7/engine/src/flutter/txt/BUILD.gn) · [源归档](https://flutter.googlesource.com/third_party/harfbuzz/+archive/49844c32a7a3f6be371355a1213c952a3f4a44e7.tar.gz) | 141/141 组，含 HarfBuzz 源许可和 Skia 的第三方归属。 |
| ICU | `5aa5262`，Android 引擎 `txt` 依赖 ICU。历史同摘要的 arm64 与 x86_64 `libflutter.so` 均包含固定树 `flutter/icudtl.dat` 的完整字节。 [源归档](https://chromium.googlesource.com/chromium/deps/icu/+archive/5aa526207171ecadf31597f0980a7b7ad8872f33.tar.gz) | 480/480 组，包含 Unicode 版权、IBM 源注释，以及 APK 摘录所取的完整许可段落。 |
| libjpeg-turbo | `0fb821f`，固定引擎的 Skia 构建接入 Android JPEG 解码。 [引擎 Skia 构建](https://github.com/flutter/flutter/blob/4d35714800b9266b6693a58e1225ecd7e9e45ed7/engine/src/flutter/skia/BUILD.gn) · [源归档](https://flutter.googlesource.com/third_party/libjpeg-turbo/+archive/0fb821f3b2e570b2783a94ccd9a2fb1f4916ae9f.tar.gz) | 92/92 组，包括 `LICENSE.md`、`README.ijg` 与原始源码注释。 |
| RapidJSON | `47253ca`，Flutter runtime 的改编 GN 构建依赖。 [引擎运行时构建](https://github.com/flutter/flutter/blob/4d35714800b9266b6693a58e1225ecd7e9e45ed7/engine/src/flutter/runtime/BUILD.gn) | 3/3 组，包含仅为 MSVC 提供的头文件通知。 |

聚合许可证扫描覆盖引擎源码树，包含工具、测试、其他平台和 Android 的内容。表中分母是历史 APK 所见标签的正文组数。注释匹配可去除行注释、缩进和装饰分隔线，保留文字与原文位置。实际链接、版权义务和可交付源码另行审核。 [逐正文证据](flutter-notice-source-evidence.tsv) · [聚合通知生成入口](https://github.com/flutter/flutter/blob/4d35714800b9266b6693a58e1225ecd7e9e45ed7/engine/src/flutter/ci/licenses_cpp.sh)

固定的 Android 构建还通过 Skia 选择 Expat、libpng、libwebp 和 Wuffs。libpng 源 GN 图指向 zlib。这些源输入也进入归档核对范围。Vulkan Validation Layers、glslang 和 SPIRV-Tools 的聚合通知分别定位了 150/150、100/100 和 78/78 组。glslang 的最后一条来自固定 Chromium 包装层的 `glslang/LICENSE`。历史 APK 没有单独的 Vulkan 验证层 `.so`。Vulkan 和 SPIR-V 静态输入及工具的实际分发范围仍按 Android Release 变体核对。 [固定 Android 引擎配置](https://github.com/flutter/flutter/blob/4d35714800b9266b6693a58e1225ecd7e9e45ed7/engine/src/flutter/tools/gn) · [固定 Skia 构建](https://github.com/flutter/flutter/blob/4d35714800b9266b6693a58e1225ecd7e9e45ed7/engine/src/flutter/skia/BUILD.gn)

`8ee75b2` 的 Release 记录含三份已编译着色器。Flutter 框架的 `ink_sparkle.frag` 与 `stretch_effect.frag` 来自固定框架树，Material UI 的 `ink_sparkle.frag` 来自固定的 1.13.0 Pub 归档，其输出恰与框架同名着色器相同。闭包按各自的输入文件、工具摘要和 APK 路径分别核对。 [Flutter 打包入口](https://github.com/flutter/flutter/blob/ae9b586f34a8443573f82ef57c3bf914a908cbf7/packages/flutter_tools/lib/src/asset.dart) · [固定 Material UI 源归档](https://pub.dev/api/archives/material_ui-1.13.0.tar.gz)

历史 APK 的 1,708 组 Flutter 通知全部定位到固定来源档案。Fuchsia 的 15 组沿引擎树中的 `ci/licenses_golden/third_party/fuchsia_sdk/NOTICES` 追到旧版生成记录的 `ORIGIN`，包括 SDK 许可、musl、LLVM 与带年份的 Fuchsia 文件。该快照是 Flutter 聚合许可的输入。Android 对应源码的分发范围还须结合实际库和签名 APK 闭包确认。 [Flutter 固定快照说明](https://github.com/flutter/flutter/blob/4d35714800b9266b6693a58e1225ecd7e9e45ed7/engine/src/flutter/ci/licenses_golden/third_party/fuchsia_sdk/README.md) · [原始来源记录](https://github.com/flutter/flutter/blob/87d5b753196cd8eaec15bf4080f4dffbe0c36617/engine/src/flutter/ci/licenses_golden/licenses_fuchsia)

应用图标从固定 SVG 转换为 Dart 绘制路径。发布审查核对上游 SVG、生成的 Dart、应用内 Apache-2.0 许可和 APK 的 AOT 库归属。APK 检查拒绝打包旧 SDK Material Icons 字体。 [矢量来源](../../pocketops/third_party/material_icons/sources.json) · [转换脚本](../../pocketops/ci/material_icons.py)

## 排除与来源

`fl_build` 在原候选始终未初始化，许可证待取证。发布树无该路径及 gitlink。 [独立引导脚本](../../pocketops/ci/toolchain.sh)只用 Flutter CLI、固定发行版 Gradle 的标准 wrapper 命令和 Android SDK 接口。 [构建入口](../../pocketops/ci/build-android.sh)调 Flutter 的 Android APK 入口。来源指南为 [Flutter Android 部署](https://docs.flutter.dev/deployment/android) 与 [Gradle Wrapper](https://docs.gradle.org/current/userguide/gradle_wrapper.html)。工具链与制品的运行证据按提交记录在[发布状态](PUBLICATION_STATUS.md)。

iOS、macOS、Windows、Linux 桌面、watchOS、Web 前端、Go Agent、ServerBox Monitor、云、AI、Mosh、IronRDP、本地 shell、SQLite、上游 Rust 和相关二进制均 **EXCLUDED**。Flutter 构建负责 UI 与 Dart SSH，Android 平台桥负责 Keystore、SAF 和应用私有数据。上述功能没有生产 Rust 依赖，GitHub Actions 无需 Rust 工具链。 [子模块清单](submodule-manifest.tsv)、[二进制报告](BINARY_PROVENANCE.md)。
