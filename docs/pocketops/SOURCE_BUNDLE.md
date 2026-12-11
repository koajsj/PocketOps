# 源码归档与 GitHub-hosted 流程

[Android workflow](../../.github/workflows/pocketops-android.yml) 针对 `koajsj/PocketOps` 的 `main` 和匹配的 `flutter-v*` 标签。实际远端运行证据见 [发布状态](PUBLICATION_STATUS.md)。普通推送先运行源码、Dart 和隔离 SSH，再构建并验收 Debug APK。手动 Release 演练通过同一前置校验后，构建并验收 Release AOT。

| 入口 | 必需任务顺序 | 产出 |
|---|---|---|
| `main` 源码推送或普通手动运行 | Source → Dart/隔离 SSH → Android Debug | 设备报告、依赖审查与精确源码快照 |
| `beta_rehearsal` | Source → Dart/隔离 SSH → Release 演练 | AOT、托管设备和加密交接的审查报告，未审完的许可记录为 BLOCKED |
| `device_preview` | Source → Dart/隔离 SSH → 所有者预览 | 仅加密预览 |
| 有效 Beta 标签 | 同 SHA 分支 CI、Source → Dart/隔离 SSH → 受保护签名验证 → 受保护发布 | 审批完成后公开的签名 APK 与完整配套文件 |

## 工作流清单

仓库跟踪一个工作流，无本地 composite action。流水线仅接受本仓库的 `main` 和 `flutter-v*` 标签。手动模式互斥，正式 Beta 标签还校验注释标签、版本和同一提交的 Android 验收。普通验证、演练和预览各有并发组，同组新运行可取消旧的分支运行。标签运行不受分支取消影响。

| Job | 执行边界与时限 | 工件及下游 |
|---|---|---|
| `source` | 10 分钟。校验独立 Git 根、跟踪文件及 Android 安全策略。标签额外只读查询 Actions 和审批配置。 | 分支模式通过后开始 `dart`。标签模式要求同一 SHA 的成功分支运行，其中的 SSH 和设备工件仍可取用。 |
| `dart` | 30 分钟。锁定 Pub 输入，在同一 runner 完成分析、格式及隔离 OpenSSH。 | Pub 清单和格式差异保留 7 天，SSH 证据保留 14 天。失败阻断所有 APK 构建。 |
| `android` | 60 分钟。标准 `main` 验证，使用精确键复用 Gradle 下载，构建 Debug 并运行 16 KiB 模拟器及设备验收。 | 诊断及依赖报告保留 14 天，成功的设备报告保留 30 天，供同 SHA 的标签核验。 |
| `release-rehearsal` | 85 分钟。手动构建临时签名的 Release AOT，收集实际依赖和对应源码证据，演练加密交接，运行同一设备验收。 | 仅审查报告和失败诊断，保留 14 天。 |
| `device-preview` | 45 分钟。仓库所有者手动触发，使用独立环境密钥。临时签名和安装检查通过才生成加密工件。 | 加密预览或失败诊断保留 7 天。 |
| `release-verify` | 60 分钟。受签名环境保护，仅有源码和 Actions 读取权限。对账正式 APK、设备、源码和合规证据后加密交接。 | 交接工件保留 7 天，失败诊断保留 14 天。仅 `publish` 消费同一运行的已核验交接。 |
| `publish` | 20 分钟。独立发布环境审批后，按工件 ID 和摘要解密并复核。仅该 job 获得 `contents: write`。 | 公开资产由发布脚本核对实际上传字节。签名或审批缺失时不发布。 |

工作流固定了六个 Actions 实现，涵盖检出、Java、缓存恢复与保存、工件上传与下载。构建和模拟器入口在 [CI 脚本目录](../../pocketops/ci/)，可从工作流中逐项追到工具链、依赖验证、安装验收和发布。前置检查失败时，后续构建跳过，且已生成的审查报告按各步条件上传。

## 后续 CI 的产出边界

1. `main` 上的应用源码、构建配置或许可输入变更触发 GitHub 托管 CI。README 和一般文档变更跳过自动构建。发布标签要求同一提交在 `main` 已成功完成标准 Android CI，可由 push 触发，也可手动运行并关闭两个模式开关。源码检查仍以 Flutter 独立根为准，并满足 [合规门槛](PUBLICATION_STATUS.md)。 [GitHub Actions 工作流语法](https://docs.github.com/en/actions/reference/workflows-and-actions/workflow-syntax)。
2. 源码门槛校验 Git、嵌入 dartssh2 的逐文件 SHA-256、Android 安全声明和敏感内容。Dart 分析、格式检查和隔离 SSH 验证共用一个 runner 与 Flutter 环境，通过后才启动 Android 构建，减少前置检查失败时的 runner 耗用。Android runner 在连续的 Gradle 调用间复用 daemon，并在一次调用中采集构建环境和实际制品证据。两个 job 使用仓库中的依赖锁。 [版本和 Android 工具链](toolchain.md)。
3. 分支 CI 在 runner 内构建并核验 Debug APK，保留合并 Manifest、签名、两 ABI 和 16 KiB ELF/ZIP 报告、实际 Flutter 通知、SHA-256、Pub/Maven 图、AAR/JAR 摘要与可提取的许可原文、候选 SBOM 与源码快照。分支检查工件不含 APK。标准分支 CI 要求 16 KiB x86_64 模拟器实测同一 APK 的页大小、安装和启动。检查启动请求、系统首帧、存活进程、前台 Activity 和崩溃缓冲。缺少模拟器或启动证据会使验证步骤失败。设备锁、Keystore 操作和中文输入仍按独立验收记录。候选 CycloneDX 标为 incomplete。缺少引擎、字体、动态/静态原生项和准确的 AAR 通知资料时，保持未完成。未引入真实 Rust 时，无 Cargo 元数据或 Rust 编译产物。 [Rust 接入前置条件](ANDROID_DEPENDENCY_CLOSURE.md)。
4. 标签要求精确提交已经通过标准 CI，并提供人工审核的对应源码、SBOM 与通知。标签复用同一成功分支运行的 SSH 和设备工件，继续在正式签名 APK 上执行设备验收。两个审批环境分别核对 `POCKETOPS_BETA_REVIEWED_COMMIT`，正式签名要求四项签名材料齐备。签名 job 核验实际 APK、许可证闭包、对应源码和托管设备结果，然后仅上传加密工件。发布 job 在独立审批后核对工件 ID、下载摘要、密文摘要及解密后的 `SHA256SUMS`，核对注释标签和 GitHub 所收资产字节再公开。仓库的 Actions 工件可供有读取权限的账号下载。 [工件权限说明](https://docs.github.com/en/actions/how-tos/manage-workflow-runs/download-workflow-artifacts)

标准分支 CI 可按 Gradle 配置、依赖锁和工具链脚本的摘要复用公开依赖下载。成功构建并核对 Debug APK 后停止 Gradle，再排除锁和回收标记并保存依赖缓存，因此设备验收失败时也能复用已解析输入。每次运行仍重新构建与核验 APK，Release 演练和签名流程各自解析依赖。 [GitHub 依赖缓存](https://docs.github.com/en/actions/reference/workflows-and-actions/dependency-caching) · [Gradle 依赖缓存](https://docs.gradle.org/current/userguide/dependency_caching.html)

Gradle 解析与 APK 构建收到明确的依赖仓库 HTTP 429、500、502、503、504，或 HTTPS 仓库 DNS、连接重置与连接或读取超时时，最多执行三次同一锁定命令，间隔 15–22 秒和 30–37 秒。校验失败、缺失制品和其他错误保留失败状态。Gradle 的诊断没有返回 `Retry-After`，因此使用有界退避。工具链下载沿用 curl 的 HTTP 重试及 SHA-256 校验。

同一固定 Gitiles 源 URL 的 gzip 文件在两次历史演练中出现了不同的传输摘要。对应源码审阅对 Gitiles 使用 `archiveTreeSha256`，绑定归档路径、对象类型、可执行位、文件字节和符号链接目标。实际下载的文件 SHA-256 另记于收据。Pub 锁、Maven 制品及其他固定归档继续核对原始字节 SHA-256。 [首轮源码取证](https://github.com/koajsj/PocketOps/actions/runs/48502988035) · [第二轮源码取证](https://github.com/koajsj/PocketOps/actions/runs/48504821584)

### 仓库所有者配置正式签名和审核

1. 在仓库 **Settings → Environments** 新建 `pocketops-beta-signing` 与 `pocketops-beta-release`。两个环境都启用 **Required reviewers** 和 **Prevent self-review**，选一位能独立审核这次发布并有仓库读取权限的协作者。取消管理员绕过保护规则。部署分支与标签选择 **Selected branches and tags**，添加类型为 **Tag** 的 `flutter-v0.1.0-beta.1` 规则。 [仓库环境设置](https://github.com/koajsj/PocketOps/settings/environments) · [GitHub 环境配置](https://docs.github.com/en/actions/how-tos/deploy/configure-and-manage-deployments/manage-environments)
2. 在 `pocketops-beta-signing` 的 **Environment secrets** 添加以下四项。使用为 `dev.pocketops.candidate` 保管的正式签名密钥和别名。后续 Beta 原地升级继续用同一证书。 [Android 应用签名](https://developer.android.com/studio/publish/app-signing) · [GitHub 环境机密](https://docs.github.com/en/actions/how-tos/write-workflows/choose-what-workflows-do/use-secrets)

   | Secret | 值 |
   |---|---|
   | `ANDROID_KEYSTORE_BASE64` | 正式 `.jks` 或 `.p12` 的 Base64 正文 |
   | `ANDROID_KEYSTORE_PASSWORD` | 签名库密码 |
   | `ANDROID_KEY_ALIAS` | 正式签名密钥的别名 |
   | `ANDROID_KEY_PASSWORD` | 该别名对应的密钥密码 |

   如果这是首次正式分发且尚无专用签名密钥，可在有 JDK 的可信环境用下面的命令交互式创建。用受控目录替换示例路径并做好加密备份。使用同一密码的 PKCS12 将同一个值填入两项密码机密。

   ```sh
   keytool -genkeypair -storetype PKCS12 -keystore /受控路径/pocketops-release.p12 \
     -alias pocketops -keyalg RSA -keysize 4096 -validity 10000
   ```

   macOS 可将签名库编码后经标准输入直接写入环境机密。用本机真实路径替换示例路径。签名库、Base64 正文和密码只保存在受控位置。

   ```sh
   base64 -i /受控路径/pocketops-release.p12 | gh secret set ANDROID_KEYSTORE_BASE64 \
     --repo koajsj/PocketOps --env pocketops-beta-signing
   ```

3. 生成一个 32 字节随机值，例如用 `openssl rand -hex 32` 取得 64 个十六进制字符。将同一个值保存为两个环境各自的 **Environment secret** `POCKETOPS_BETA_HANDOFF_KEY`。发布环境只需要交接机密。
4. 等待签名以外的审阅输入齐备、`main` 同一完整 40 位 SHA 的强制分支 CI 通过，再由独立审核人确认该 SHA。维护者随后在两个环境的 **Environment variables** 添加 `POCKETOPS_BETA_REVIEWED_COMMIT`，两处填同一个已审阅 SHA。
5. 发布标签创建后，独立审核人在 Actions 的 **Review deployments** 先批准签名。签名、最终 APK、对应源码与资产校验完成后再批准公开发布。 [GitHub 部署审批](https://docs.github.com/en/actions/how-tos/deploy/configure-and-manage-deployments/review-deployments)

## 仓库维护者真机体验包

仓库所有者可在 GitHub 的 `pocketops-private-preview` 环境设置独立的 `POCKETOPS_PREVIEW_ARTIFACT_KEY`，然后在 `main` 手动启用 `device_preview`。预览使用临时证书签名，核验合并 Manifest、签名、两种 ABI 和 16 KiB 对齐后，在 16 KiB 模拟器完成安装、冷启动和前台进程确认。需要完整设备验收时使用标准 CI 和 Release 演练。

从对应运行下载 `pocketops-preview-encrypted-…` 工件，解开 GitHub 的 ZIP 后，用 GnuPG 交互输入预览密钥解密 `pocketops-device-preview.tar.gpg`。先解到空目录，再核对其中的 APK 和 `SHA256SUMS`。每次预览的临时签名不同，安装包可与原 Kotlin 版共存，同包名的旧体验包升级前需确认配置备份及签名。此流程通过加密工件交付，GitHub 上的历史体验草稿单独保留。

```sh
gpg --output pocketops-device-preview.tar --decrypt pocketops-device-preview.tar.gpg
mkdir pocketops-device-preview
tar -xf pocketops-device-preview.tar -C pocketops-device-preview
(cd pocketops-device-preview && shasum -a 256 -c SHA256SUMS)
```

## 两跳 SSH 验证

[安全 job](../../.github/workflows/pocketops-android.yml)在 GitHub 托管 Linux runner 创建仅启用回环网卡的网络命名空间，启动两个临时 OpenSSH。测试通过生产 `SshWorkspace` 与 `ProfileStore`，凭据提供和存储平台边界注入合成数据。四种未知或变更指纹场景分别对比凭据解锁请求数和各 hop 服务端接收的 userauth 包数，已信任和错误密码场景提供正对照。夹具也核对 SFTP 目录提前结束、结构化 exec 的 stdin EOF 和独立 PTY。结果仅保留计数和状态。Android Keystore 的实际解密、设备锁与硬件支持需另行验收。签名和预发行 job 都依赖安全 job 通过。

## Android 启动图标

[原始 PNG](../../pocketops/android/artwork/launcher-icon.png) 为维护者提供的图稿，并随对应源码归档保留。Android 使用从同一原图等比缩放的 48、72、96、144 和 192 像素资源。图稿的构图和配色沿用原图，启动器按设备密度选择 `@mipmap/ic_pocketops`。源码检查校验原图、各密度 PNG 与清单引用。 [Android 清单](../../pocketops/android/app/src/main/AndroidManifest.xml)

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
- `source-inputs.json` 绑定 `pubLockSha256`、`mavenLockSha256`、`flutterFrameworkRevision`、`flutterEngineRevision`、`gradleWrapper`、`sbomSha256`、`noticesSha256`、`dartssh2SourceManifestSha256` 和 `resolvedInventorySha256`。以签名类型登记已复核的构建变体和 `apkModes` 闭包材料。每项 `sources` 填固定 `revision`、公共 HTTPS `source`、`sha256`、`license`、`copyright` 及可匹配 `notice`。Android 引擎的已定位源依赖按固定 DEPS 核验并纳入对应源码。Material Icons SVG 以 `delivery: embedded` 记录。源索引、上游许可和 Dart 转换结果随精确提交快照交付。图标组件 ID 为 `material-icons-svg`，摘要使用 [矢量源索引](../../pocketops/third_party/material_icons/sources.json) 的 SHA-256。对同版本原仓库或源码 JAR 的引用记录其适用范围。 [Android 构建源与处置](ANDROID_DEPENDENCY_CLOSURE.md)

`apkModes` 中每个变体的 `flutterNoticeLabels` 以 Flutter 标签为第一层键、实际正文 SHA-256 为第二层键，值是该正文已经核实的 `sources` 记录 ID 数组。同一标签的多份正文分别映射。[Flutter 通知来源台账](flutter-notice-source-evidence.tsv) 将标签与正文摘要绑定到固定来源。每条审核记录至少匹配一个台账中的 URL、版本和内容摘要，归档核验实际的许可路径。发布通知文件还须包含 APK 中各段正文。最终 SBOM 的 `NOTICES.Z` 文件条目记录台账摘要。SBOM 把已由原文确认的授权带入候选结果，审核缺口存在时仍保留 `incomplete`。

同一变体的 `androidPayload` 按实际 ZIP 路径记录 DEX、Android 资源与打包元数据。每项包含 `componentRefs` 和可复核的 `basis`。应用自身用 `pocketops-application`。Flutter 资产逐字节与构建输出比较，着色器另记录编译器及被构建使用的源文件，源码归档检查原文件摘要。签名封装由独立签名报告核对。最终 SBOM 为每个非签名文件保存摘要，在 `sbom-validation.json` 记录图、文件归属、许可证及锁定源码对账，绑定同一提交、APK 和 SBOM 的摘要。

`delivery` 表明如何提供源码，`deliveryBasis` 说明依据。嵌入的 dartssh2 用 `embedded`，并绑定其逐文件清单。归档配送用 `archive`，支持记录确切的 `sourcePaths` 并核对每项已落盘。允许公开固定外部来源的输入用 `reference`，仍实际确认可访问与摘要。可执行原生库、嵌套制品、密钥样式文件和历史排除项会被拒绝。生成的标准 Gradle wrapper 按三文件摘要审核，随对应源码附带。归档内的工具链说明与构建脚本提供构建入口。 [固定工具链](toolchain.md)

RapidJSON 的固定源树包含仅供测试的 gtest 子模块声明。Android 对应源码采用 `sourcePaths`，保留 `include/rapidjson`、`BUILD.gn`、`LICENSE` 和 `license.txt`。先核对整个上游源树，再提取选定路径。`BUILD.gn` 自带 The Fuchsia Authors 的 BSD-3-Clause 声明，作为构建源码一并保留。 [固定 GN 文件](https://flutter.googlesource.com/third_party/rapidjson/+/47253cab97e9cfe99dbd6b90836fc11589d7d802/BUILD.gn)

历史取证已用归档安全检查实读 ICU、FreeType、HarfBuzz 的候选源码选择，以及完整的 libjpeg-turbo 源树。ICU 对应源码还需保留数据生成涉及的 `filters`、`cast/patch_locale.sh` 和 `cast/brkitr.patch`。选择仍须按实际发布的引擎生成入口复核。 [Android 引擎输入及通知](ANDROID_DEPENDENCY_CLOSURE.md)

Wuffs 固定镜像 `600cd96` 的 `sync.txt` 给出原源码 `1b9a6cb`。两份归档中的 `release/c/wuffs-v0.2.c` 与 `release/c/wuffs-v0.3.c` 已分别逐字节核对。对应源码还要求原仓库中的 Wuffs 语言、Go 生成器和构建输入。已按发布归档规则检查候选选择的 222 个文件。 [固定镜像同步清单](https://github.com/google/wuffs-mirror-release-c/blob/600cd96cf47788ee3a74b40a6028b035c9fd6a61/sync.txt) · [固定原源码](https://github.com/google/wuffs/tree/1b9a6cb85b9f359595bd264d4c95da5d1291adc5)

两个归档入口统一输出 `SOURCE_REVISION` 和 `SOURCE_MANIFEST.sha256`。时间戳、归属和排序固定，归档后逐文件回读复核。对应源码额外保留最终 APK 报告、闭包和 SBOM、release 标签、源码取得记录与 wrapper 校验值，供读者查出文件和 APK 的共享版本依据。当前含全部审阅材料的对应源码、最终 SBOM 与制品分发仍待真实 runner 证据和人工复核。 [发布输入验证](../../pocketops/ci/review-release.py)
