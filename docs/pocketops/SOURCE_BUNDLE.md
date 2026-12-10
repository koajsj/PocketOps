# 源码归档与 GitHub-hosted 流程

[Android workflow](../../.github/workflows/pocketops-android.yml) 针对 `koajsj/PocketOps` 的 `main` 和匹配的 `flutter-v*` 标签。实际远端运行证据见 [发布状态](PUBLICATION_STATUS.md)。

## 后续 CI 的产出边界

1. `main` 上的应用源码、构建配置或许可输入变更触发 GitHub 托管 CI。README 和一般文档变更跳过自动构建。发布标签要求同一提交在 `main` 已成功完成标准 Android CI，可由 push 触发，也可手动运行并保持 `device_preview` 关闭。源码检查仍以 Flutter 独立根为准，并满足 [合规门槛](PUBLICATION_STATUS.md)。 [GitHub Actions 工作流语法](https://docs.github.com/en/actions/reference/workflows-and-actions/workflow-syntax)。
2. 源码门槛校验 Git、嵌入 dartssh2 的逐文件 SHA-256、Android 安全声明和敏感内容。Dart 分析、格式检查和隔离 SSH 验证共用一个 runner 与 Flutter 环境，与 Android 构建并行。Android runner 在连续的 Gradle 调用间复用 daemon，并在一次调用中采集构建环境和实际制品证据。两个 job 使用仓库中的依赖锁。 [版本和 Android 工具链](toolchain.md)。
3. 分支 CI 在 runner 内构建并核验 Debug APK，保留合并 Manifest、签名、两 ABI 和 16 KiB ELF/ZIP 报告、实际 Flutter 通知、SHA-256、Pub/Maven 图、AAR/JAR 摘要与可提取的许可原文、候选 SBOM 与源码快照。分支检查工件不含 APK。标准分支 CI 要求 16 KiB x86_64 模拟器实测同一 APK 的页大小、安装和启动。检查启动请求、系统首帧、存活进程、前台 Activity 和崩溃缓冲。缺少模拟器或启动证据会使验证步骤失败。设备锁、Keystore 操作和中文输入仍按独立验收记录。候选 CycloneDX 标为 incomplete。缺少引擎、字体、动态/静态原生项和准确的 AAR 通知资料时，保持未完成。未引入真实 Rust 时，无 Cargo 元数据或 Rust 编译产物。 [Rust 接入前置条件](ANDROID_DEPENDENCY_CLOSURE.md)。
4. 首签和分发要求已经通过上一步的精确提交、隔离验收、锁和人工审核的对应源码、SBOM、通知。标签构建复用相同锁，签名环境与发布环境分别批准 `POCKETOPS_BETA_REVIEWED_COMMIT`。四个 `ANDROID_KEY*` 齐备才签 Release。部分配置会失败，全无时仅产生明确标识的 DEBUG-SIGNED 工件。标签流水线在只读 runner 内完成构建、对应源码、签名、实际 APK 的 16 KiB 冒烟和闭包核验。只有通过这些检查的 APK 才打包成审查工件。最终发布 job 拥有 `contents: write`，并复核注释标签指向和工件摘要。工作流没有 PR 或 pull_request_target 入口。配置和密钥只在授权阶段设置。

## 仓库维护者真机体验包

仓库所有者可在 `main` 手动运行 Android 工作流并启用 `device_preview`。流程使用同一套依赖锁，要求源码、Dart 分析和隔离 SSH 安全检查通过。此模式只构建 Release APK，使用仅本次运行有效的临时签名，并核验合并 Manifest、证书、两个 ABI、16 KiB 对齐和包内许可资源。需要在 16 KiB 模拟器通过安装与启动，才能生成维护者草稿。

APK、SHA-256 和同提交的源码快照放在只有仓库写权限账号可见的 Release 草稿中。不同运行使用不同签名，需要卸载同包名的旧体验包才能安装签名不同的新包。公开发行继续使用标签流程和完整许可审核门槛。

## 两跳 SSH 验证

[安全 job](../../.github/workflows/pocketops-android.yml)在 GitHub 托管 Linux runner 创建仅启用回环网卡的网络命名空间，启动两个临时 OpenSSH。测试通过生产 `SshWorkspace` 与 `ProfileStore`，凭据提供和存储平台边界注入合成数据。四种未知或变更指纹场景分别对比凭据解锁请求数和各 hop 服务端接收的 userauth 包数，已信任和错误密码场景提供正对照。结果仅保留计数和状态。Android Keystore 的实际解密、设备锁与硬件支持需另行验收。签名和预发行 job 都依赖安全 job 通过。

## 两种归档输出

[归档脚本](../../pocketops/ci/source-bundle.sh) 从精确 `HEAD` 的 Git archive 取源码，排除未跟踪产物和本地状态。规整 tar 排序、时间戳、归属及 gzip 表头，并生成 `SOURCE_REVISION`、`SOURCE_MANIFEST.sha256`。原生 Kotlin、Gradle 配置、嵌入的 dartssh2、项目许可和上游归属随归档提供，不依赖 GitHub 自动补取子模块。没有 Cargo 文件是由于当前批准候选闭包没有 Rust。

- **snapshot** 用于审核源码，包含合规说明和 SHA-256 清单。依赖锁与实际 APK 证据需在后续远端取得。
- **release** 仅在标签启用。要求归档中的锁与当次真实锁字节一致，并通过 [发布输入验证](../../pocketops/ci/review-release.py)。源码和许可证实际可取得性须在签名前由审查人员核对，登记公开、固定且可按摘要复核的归档及说明。缺证时拒绝生成对应源码。

发布审阅记录位于 `docs/pocketops/release/`。在许可与制品复核前，该目录的三个交付物保持缺席。所需的是完整的 `sbom.cdx.json`、逐源完整的 `THIRD-PARTY-NOTICES.txt`，以及绑定这些文件和锁的 `source-inputs.json`。输入索引字段为 `pubLockSha256`、`mavenLockSha256`、`flutterEngineRevision`、`sbomSha256`、`noticesSha256`、`dartssh2SourceManifestSha256`、`resolvedInventorySha256` 和 `sources`。运行时清单摘要绑定实际解析组件、依赖边和 Maven 工件字节。每项记录 SBOM PURL（或引擎、字体、工具链补充 ID）、固定 `revision`、公共 HTTPS `source`、`sha256`、适用 `license`、`copyright` 和 notices 中可匹配的 `notice`。必须覆盖真实观察到的组件。Flutter 引擎、Material Icons 和 Android 工具链另有独立记录。对应源核验仅在 GitHub runner 上读取并比对外部归档的 SHA-256，缺失或摘要不符就停止。每条记录明确 `delivery` 与 `deliveryBasis`。需要随包分发的材料使用 `archive` 并按摘要装入 `upstream-sources/`。审核确认可使用固定外部来源的材料使用 `reference`。已嵌入的 dartssh2 使用 `embedded` 并引用 `docs/pocketops/dartssh2-source.sha256` 和其自身文件摘要。`apkModes` 按签名类型保存审核过的原生库、字体和实际 Flutter 通知摘要，分发 job 逐项比对签名后 APK。应用源码生成的 AOT 库另由制品报告按 ABI 记录。审核时对 APK 实物和完整对应源逐件核对。审核索引只有在真实资料齐备后才能提交。

快照模式只归档 Git 提交，不解析依赖、不执行应用代码。对应源码模式要求 GitHub 托管标签 CI 和注解标签。生产制品的构建可复现性仍要用干净 runner 依据来源与锁重建并比对。
