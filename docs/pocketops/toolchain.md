# Android 构建前置条件

| 项 | 固定来源或候选要求 |
|---|---|
| Flutter / Dart | 固定上游 CI 参考 Flutter **3.50.1**，框架 `ae9b586f34a8443573f82ef57c3bf914a908cbf7`，Dart **3.14.0**。候选清单最低 Flutter 3.50.1，后续构建冻结该版本的宿主平台 SDK。 |
| Gradle / Android 插件 | 候选使用 Gradle **9.8.0-all**、AGP **9.4.1**、Kotlin **2.3.21**、旧 Android DSL 与 AGP 内建 Kotlin。分发 SHA-256 固定为 `46ac66d47f30f3dacfdf306e0b714a91a34fb94a22ba0a744b280933f47bc0cf`。构建宿主沿用 Zulu JDK **21**，JVM 字节码目标 **17**。 |
| Android SDK | compile SDK **37.0**，Build Tools **36.1.0**，target **36**，min **28**，Gradle 侧 NDK 配置 **28.2.13676358**。本机 SDK 目录只见 34、35、36.1，Build Tools 36.1.0 存在，指定 NDK 未发现。Flutter/Dart 可执行文件未在当前 PATH 或常见安装位置找到。Android Studio 自带 JBR **21.0.10**，具体构建兼容性尚未运行验证。 |
| Rust / FRB | 上游 FFI 钉住 Rust **1.98.1** 及配套 Cargo，Dart FRB 与 hook **2.13.0**。候选不使用上游 native-assets hook，不需要生成 FRB 或运行 Cargo。接入 Rust 后重新核对 NDK、ABI、是否需要 CMake、库的 license 和生成物。 |
| 真实制品 | 同一 APK 包含 arm64-v8a 和 x86_64。Gradle 解析与 Flutter 构建使用相同 ABI 范围。逐 ABI 检查 Flutter engine 等实际 ELF 与 APK ZIP 的 16 KiB 页面/对齐能力和 merged manifest。当前源码不能证明兼容。 |
| 生成与依赖 | 固定基线没有跟踪 wrapper 脚本/JAR。候选保留校验配置。后续在隔离环境用精确版本 Gradle 生成其标准 wrapper，填当地 `android/local.properties`，仅在候选包目录解析依赖。候选实现无需自定义代码生成。解析后保存候选真实 Pub/Maven 闭包、锁定摘要和归属。依赖锁来自 GitHub 托管解析。 |

## 本机边界

本机操作限源码和 Git 静态检查。依赖解析、Dart 分析、Gradle 与 APK 生成只在 GitHub 托管 runner 上执行。真机行为独立人工验收。独立发布快照只归档选定 Git 提交。

## GitHub-hosted 固定环境

候选工作流使用 Ubuntu 24.04 x64、Zulu JDK 21.0.10、Android 37.0/36.1.0、NDK 28.2.13676358。Flutter Linux 官方归档 SHA-256 为 `4ad17fc8462fbcef2ba19ff4a78c0a16b7147fde1add8578e267ea62cdb92678`，与官方元数据中的 3.50.1/Dart 3.14.0 对应。Gradle 9.8.0-all 的分发摘要与当前 wrapper 配置一致。两个 Runner 下载均使用固定摘要，标准 wrapper 在 Runner 临时目录生成。候选不需要 Cargo、Rust、FRB 或 CMake，本轮未引入 Rust 模块。

正式发布要求在 Gradle 执行项目代码前，以独立审阅的 Maven 摘要生成严格校验配置。该配置和解析后的校验收据随对应源码留存。现有 runtime 锁用于约束版本，执行前校验另行覆盖元数据、插件和依赖制品字节。 [Maven 审阅与收据](SOURCE_BUNDLE.md#gradle-与-maven-执行前校验)

唯一的 Release APK 包含 arm64-v8a 和 x86_64。验证脚本读取最终合并 Manifest，核对应用 ID、版本与 SDK，核验签名状态及已配置的证书、R8 mapping、JNI 库架构、PT_LOAD 对齐和 ZIP 16 KiB 对齐，保留每个 APK 的 SHA-256。此检查不能证明某台设备的运行兼容性。各提交的实际运行状态见 [公开发布状态](PUBLICATION_STATUS.md)。详见[远端构建流程](SOURCE_BUNDLE.md)。
