# 源码归档与 GitHub-hosted 流程

[Android workflow](../../.github/workflows/pocketops-android.yml) 针对 `koajsj/PocketOps` 的 `main` 和匹配的 `flutter-v*` 标签。实际远端运行证据见 [发布状态](PUBLICATION_STATUS.md)。手动 Release 演练运行制品和来源检查，标准分支 CI 负责 Dart 分析、格式、隔离 SSH 及 Debug 验收。

## 后续 CI 的产出边界

1. `main` 上的应用源码、构建配置或许可输入变更触发 GitHub 托管 CI。README 和一般文档变更跳过自动构建。发布标签要求同一提交在 `main` 已成功完成标准 Android CI，可由 push 触发，也可手动运行并保持 `device_preview` 关闭。源码检查仍以 Flutter 独立根为准，并满足 [合规门槛](PUBLICATION_STATUS.md)。 [GitHub Actions 工作流语法](https://docs.github.com/en/actions/reference/workflows-and-actions/workflow-syntax)。
2. 源码门槛校验 Git、嵌入 dartssh2 的逐文件 SHA-256、Android 安全声明和敏感内容。Dart 分析、格式检查和隔离 SSH 验证共用一个 runner 与 Flutter 环境，与 Android 构建并行。Android runner 在连续的 Gradle 调用间复用 daemon，并在一次调用中采集构建环境和实际制品证据。两个 job 使用仓库中的依赖锁。 [版本和 Android 工具链](toolchain.md)。
3. 分支 CI 在 runner 内构建并核验 Debug APK，保留合并 Manifest、签名、两 ABI 和 16 KiB ELF/ZIP 报告、实际 Flutter 通知、SHA-256、Pub/Maven 图、AAR/JAR 摘要与可提取的许可原文、候选 SBOM 与源码快照。分支检查工件不含 APK。标准分支 CI 要求 16 KiB x86_64 模拟器实测同一 APK 的页大小、安装和启动。检查启动请求、系统首帧、存活进程、前台 Activity 和崩溃缓冲。缺少模拟器或启动证据会使验证步骤失败。设备锁、Keystore 操作和中文输入仍按独立验收记录。候选 CycloneDX 标为 incomplete。缺少引擎、字体、动态/静态原生项和准确的 AAR 通知资料时，保持未完成。未引入真实 Rust 时，无 Cargo 元数据或 Rust 编译产物。 [Rust 接入前置条件](ANDROID_DEPENDENCY_CLOSURE.md)。
4. 首签和分发要求已经通过上一步的精确提交、隔离验收、锁和人工审核的对应源码、SBOM、通知。标签构建复用相同锁，签名环境与发布环境分别批准 `POCKETOPS_BETA_REVIEWED_COMMIT`。四个 `ANDROID_KEY*` 齐备才签 Release。部分配置会失败，全无时仅产生明确标识的 DEBUG-SIGNED 工件。标签流水线在只读 runner 内完成构建、对应源码、签名、实际 APK 的 16 KiB 冒烟和闭包核验。只有通过这些检查的 APK 才打包成审查工件。最终发布 job 拥有 `contents: write`，并复核注释标签指向和工件摘要。工作流没有 PR 或 pull_request_target 入口。配置和密钥只在授权阶段设置。

标准分支 CI 可按 Gradle 配置、依赖锁和工具链脚本的摘要复用公开依赖下载。成功构建并核对 Debug APK 后停止 Gradle，再排除锁和回收标记并保存依赖缓存，因此设备验收失败时也能复用已解析输入。每次运行仍重新构建与核验 APK，Release 演练和签名流程各自解析依赖。 [GitHub 依赖缓存](https://docs.github.com/en/actions/reference/workflows-and-actions/dependency-caching) · [Gradle 依赖缓存](https://docs.gradle.org/current/userguide/dependency_caching.html)

Gradle 解析与 APK 构建收到明确的依赖仓库 HTTP 429、500、502、503 或 504 时，最多执行三次同一锁定命令，间隔 15–22 秒和 30–37 秒。校验失败、缺失制品和其他错误保留失败状态。Gradle 的诊断没有返回 `Retry-After`，因此使用有界退避。工具链下载沿用 curl 的 HTTP 重试及 SHA-256 校验。

同一固定 Gitiles 源 URL 的 gzip 文件在两次历史演练中出现了不同的传输摘要。对应源码审阅对 Gitiles 使用 `archiveTreeSha256`，绑定归档路径、对象类型、可执行位、文件字节和符号链接目标。实际下载的文件 SHA-256 另记于收据。Pub 锁、Maven 制品及其他固定归档继续核对原始字节 SHA-256。 [首轮源码取证](https://github.com/koajsj/PocketOps/actions/runs/48502988035) · [第二轮源码取证](https://github.com/koajsj/PocketOps/actions/runs/48504821584)

正式标签需要仓库管理员事先配置 `pocketops-beta-signing` 和 `pocketops-beta-release` 的必需审核人，并开启禁止发起者自审。审核通过后由维护者在这两个环境配置精确的 `POCKETOPS_BETA_REVIEWED_COMMIT`。标签预检读取保护规则，签名和发布分别等待所在环境批准。 [GitHub 部署环境文档](https://docs.github.com/en/actions/how-tos/deploy/configure-and-manage-deployments/manage-environments)

## 仓库维护者真机体验包

仓库所有者可在 `main` 手动运行 Android 工作流并启用 `device_preview`。流程使用同一套依赖锁，要求源码、Dart 分析和隔离 SSH 安全检查通过。此模式只构建 Release APK，使用仅本次运行有效的临时签名，并核验合并 Manifest、证书、两个 ABI、16 KiB 对齐和包内许可资源。需要在 16 KiB 模拟器通过安装与启动，才能生成维护者草稿。

APK、SHA-256 和同提交的源码快照放在只有仓库写权限账号可见的 Release 草稿中。不同运行使用不同签名，需要卸载同包名的旧体验包才能安装签名不同的新包。公开发行继续使用标签流程和完整许可审核门槛。

## 两跳 SSH 验证

[安全 job](../../.github/workflows/pocketops-android.yml)在 GitHub 托管 Linux runner 创建仅启用回环网卡的网络命名空间，启动两个临时 OpenSSH。测试通过生产 `SshWorkspace` 与 `ProfileStore`，凭据提供和存储平台边界注入合成数据。四种未知或变更指纹场景分别对比凭据解锁请求数和各 hop 服务端接收的 userauth 包数，已信任和错误密码场景提供正对照。夹具也核对 SFTP 目录提前结束、结构化 exec 的 stdin EOF 和独立 PTY。结果仅保留计数和状态。Android Keystore 的实际解密、设备锁与硬件支持需另行验收。签名和预发行 job 都依赖安全 job 通过。

## 候选与对应源码

[归档入口](../../pocketops/ci/source-bundle.sh) 有三种调用方式。

| 接口 | 依据与输出 |
|---|---|
| `snapshot AUDIT ARCHIVE` | 按精确 `HEAD` 归档 Git 文件，包含 PocketOps、原生 Kotlin、固定 dartssh2 源码、锁和归属。用于记录源修订和验证历史排除项。 |
| `evidence AUDIT JSON` | 仅在 GitHub 托管 runner 上运行。对照锁和已解析 Pub 文件读取原始包，对 Maven 记录可取得的源 JAR，采集固定 Flutter 框架与引擎、引擎 DEPS、Dart、Skia 和 Material 字体输入。结果保留来源、SHA-256、可复核的通知及待核对项。 |
| `release AUDIT ARCHIVE APK_REPORT` | 只接受注释标签下经人工批准的精确提交。校验 APK 哈希、锁、构建入口、实际 APK 完整 SBOM 和对应的组件审核记录，再按审核清单下载并复核所需的源码。 |

发布审阅保存在 `docs/pocketops/release/`。该目录的审阅文件须由真实候选制品和源码资料支持。

- `sbom.cdx.json` 是审核过的组件基线。构建时另行生成绑定实际 APK SHA-256 的 SBOM，并对账组件身份、范围和许可。联合解析清单单独保留 Debug 和 Release 输入，由 `resolvedInventorySha256` 绑定。Debug 专有依赖无需伪装成最终 APK 组件。
- `THIRD-PARTY-NOTICES.txt` 提供实际分发所需的版权、许可正文及 NOTICE。验证器与实际 APK、上游档案及嵌入 dartssh2 的通知对照。
- `source-inputs.json` 绑定 `pubLockSha256`、`mavenLockSha256`、`flutterFrameworkRevision`、`flutterEngineRevision`、`gradleWrapper`、`sbomSha256`、`noticesSha256`、`dartssh2SourceManifestSha256` 和 `resolvedInventorySha256`。以签名类型登记已复核的构建变体和 `apkModes` 闭包材料。每项 `sources` 填固定 `revision`、公共 HTTPS `source`、`sha256`、`license`、`copyright` 及可匹配 `notice`。Dart 和 Skia 的修订必须与引擎 DEPS 对上。字体来源需要与实际字体归档和 APK 字节相互印证。对同版本原仓库或源码 JAR 的引用记录其适用范围。

`delivery` 表明如何提供源码，`deliveryBasis` 说明依据。嵌入的 dartssh2 用 `embedded`，并绑定其逐文件清单。归档配送用 `archive`，支持记录确切的 `sourcePaths` 并核对每项已落盘。允许公开固定外部来源的输入用 `reference`，仍实际确认可访问与摘要。可执行原生库、嵌套制品、密钥样式文件和历史排除项会被拒绝。生成的标准 Gradle wrapper 按三文件摘要审核，随对应源码附带。归档内的工具链说明与构建脚本提供构建入口。 [固定工具链](toolchain.md)

两个归档入口统一输出 `SOURCE_REVISION` 和 `SOURCE_MANIFEST.sha256`。时间戳、归属和排序固定，归档后逐文件回读复核。对应源码额外保留最终 APK 报告、闭包和 SBOM、release 标签、源码取得记录与 wrapper 校验值，供读者查出文件和 APK 的共享版本依据。当前含全部审阅材料的对应源码、最终 SBOM 与制品分发仍待真实 runner 证据和人工复核。 [发布输入验证](../../pocketops/ci/review-release.py)
