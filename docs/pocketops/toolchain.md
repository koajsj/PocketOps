# Android 构建前置条件

| 项 | 固定来源或候选要求 |
|---|---|
| Flutter / Dart | 固定上游 CI 参考 Flutter **3.50.1**，框架 `ae9b586f34a8443573f82ef57c3bf914a908cbf7`，Dart **3.14.0**。候选清单最低 Flutter 3.50.1，后续构建冻结该版本的宿主平台 SDK。 |
| Gradle / Android 插件 | 候选使用 Gradle **9.8.0-all**、AGP **9.4.1**、Kotlin **2.3.21**、旧 Android DSL 与 AGP 内建 Kotlin。分发 SHA-256 固定为 `46ac66d47f30f3dacfdf306e0b714a91a34fb94a22ba0a744b280933f47bc0cf`。构建宿主沿用 Zulu JDK **21**，JVM 字节码目标 **17**。 |
| Android SDK | compile SDK **37.0**，Build Tools **36.1.0**，target **36**，min **28**，Gradle 侧 NDK 配置 **28.2.13676358**。本机 SDK 目录只见 34、35、36.1，Build Tools 36.1.0 存在，指定 NDK 未发现。Flutter/Dart 可执行文件未在当前 PATH 或常见安装位置找到。Android Studio 自带 JBR **21.0.10**，具体构建兼容性尚未运行验证。 |
| Rust / FRB | 上游 FFI 钉住 Rust **1.98.1** 及配套 Cargo，Dart FRB 与 hook **2.13.0**。候选不使用上游 native-assets hook，不需要生成 FRB 或运行 Cargo。接入 Rust 后重新核对 NDK、ABI、是否需要 CMake、库的 license 和生成物。 |
| 真实制品 | 先分别构建 arm64 和 x86_64 内测制品，armeabi-v7a 后续决定。逐 ABI 检查 Flutter engine 等实际 ELF 与 APK ZIP 的 16 KiB 页面/对齐能力和 merged manifest。当前源码不能证明兼容。 |
| 生成与依赖 | 固定基线没有跟踪 wrapper 脚本/JAR。候选保留校验配置。后续在隔离环境用精确版本 Gradle 生成其标准 wrapper，填当地 `android/local.properties`，仅在候选包目录解析依赖。候选实现无需自定义代码生成。解析后保存候选真实 Pub/Maven 闭包、锁定摘要和归属。当前没有生成锁文件或制品。 |

## 2026-12-10 本机构建状态

此前候选审查按用户指示取消了本地构建。本机未发现可用的 Flutter 3.50.1 / Dart 3.14.0、Android SDK 平台 37.0 和配置中的 NDK 28.2.13676358。候选目录只有 wrapper 配置，缺少 wrapper 脚本与 JAR，本机 Gradle wrapper 缓存未见已下载分发。Pub 缓存未见。`emulator -list-avds` 输出为空。本机 Rust/Cargo 为 1.99.0，上游对照固定 1.98.1，候选当前闭包未使用 Rust/FRB。

本机存在 `/Applications/Android Studio.app/Contents/jbr/Contents/Home/bin/java`，其 `-version` 报告 JetBrains OpenJDK 21.0.10。候选各 Gradle 文件使用的 AGP、Kotlin、compile SDK 和 JVM 目标与固定上游源码配置对应；未执行 Gradle，不能据此断定组合可以构建。`pubspec.yaml` 的 Flutter/Dart 是最低版本约束，`crypto` 和 `xterm_plus` 是直接版本约束，传递依赖目前没有候选锁文件。

Android Debug APK、依赖解析、Dart 分析、构建时合并 Manifest、APK/ELF ABI 与 16 KiB 检查、模拟器及设备操作均为 **NOT_RUN**。现有的命令行版本与文件清单检查不证明这些运行结果。构建前需准备与固定上游配置匹配的隔离 Flutter SDK、Android SDK/NDK 和 Gradle 9.8.0 分发，验证来源及摘要，并在候选目录生成标准 wrapper 后解析实际依赖。独立 SDK 和缓存不应覆盖本机全局安装；之后从 `pocketops/` 使用合成配置按[手工验收矩阵](acceptance-matrix.md)逐项验证。

## GitHub-hosted 固定环境

候选工作流使用 Ubuntu 24.04 x64、Zulu JDK 21.0.10、Android 37.0/36.1.0、NDK 28.2.13676358。Flutter Linux 官方归档 SHA-256 为 `4ad17fc8462fbcef2ba19ff4a78c0a16b7147fde1add8578e267ea62cdb92678`，与官方元数据中的 3.50.1/Dart 3.14.0 对应。Gradle 9.8.0-all 的分发摘要与当前 wrapper 配置一致。两个 Runner 下载均使用固定摘要，标准 wrapper 在 Runner 临时目录生成。候选不需要 Cargo、Rust、FRB 或 CMake，本轮未引入 Rust 模块。

Debug 和可选 Release 按 arm64-v8a/x86_64 核验 APK。验证脚本读取最终合并 Manifest，核对应用 ID、版本与 SDK，验证证书、JNI 库架构、PT_LOAD 对齐和 ZIP 16 KiB 对齐，保留每个 APK 的 SHA-256。此检查不能证明某台设备的运行兼容性。本轮 GitHub-hosted 构建未执行，实际工具链兼容性及产物均为 **NOT_RUN**。详见[远端构建流程](SOURCE_BUNDLE.md)。
