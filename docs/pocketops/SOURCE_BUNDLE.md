# GitHub Release 构建与对应源码

[Android 工作流](../../.github/workflows/pocketops-android.yml) 只在本仓库 `main` 上执行一个 `release-build` Job。应用、构建配置和许可输入变更自动触发。README 和常规文档变更跳过构建。也可以在 **Actions → PocketOps Android Release → Run workflow** 选择 `main` 手动运行。新运行可取消同分支较旧的运行。

同一个 Ubuntu 24.04 runner 校验提交与源码、解析固定 Pub 和 Android Release Maven 图、检查 Dart、编译一次 Release，并核对 APK 的真实内容。构建入口是 `flutter build apk --release --no-pub --target-platform android-arm64,android-x64`。报告核验 R8 mapping、APK ID、版本、合并 Manifest、证书状态、两种 ABI、原生 ELF 与 ZIP 16 KiB 对齐。报表保留 14 天。手动勾选 `source_evidence` 时，同一次构建额外采集上游固定源码与通知，供合规审查。候选 SBOM 的缺口仍以 `incomplete` 标记。 [工具链](toolchain.md) · [审查清单](release-build-audit.md)

缓存仅保存按摘要复核的 SDK 归档、Pub 和 Maven 下载。依赖缓存键含宿主架构、工具链、配置和锁摘要，使用精确键。Gradle 的相同发行 ZIP 用于生成项目 wrapper 及其首次安装。独立的 Gradle 依赖取证遇到可识别的 Maven 限流、5xx 或网络瞬断时最多尝试三次，使用指数退避和抖动。APK 构建沿用 Flutter 自带的一次 Gradle 重试上限。SDK 下载由 curl 处理瞬态 HTTP 状态和 Retry-After。固定摘要、签名和锁错误不由项目脚本重试。

## 配置签名与私有工件

在仓库 **Settings → Environments** 创建 `pocketops-release-build`，部署分支仅允许 `main`。如需独立审批再开放签名设备，启用 **Required reviewers** 和 **Prevent self-review**。启用后该环境的整个构建 Job 会等待审批。以下机密添加到该环境。 [仓库环境设置](https://github.com/koajsj/PocketOps/settings/environments) · [GitHub 环境配置](https://docs.github.com/en/actions/how-tos/deploy/configure-and-manage-deployments/manage-environments)

| Environment secret | 用途 |
|---|---|
| `ANDROID_KEYSTORE_BASE64` | 为 `dev.pocketops.candidate` 保管的正式 JKS 或 PKCS12 内容，经 Base64 编码 |
| `ANDROID_KEYSTORE_PASSWORD` | 签名库密码 |
| `ANDROID_KEY_ALIAS` | 签名密钥别名 |
| `ANDROID_KEY_PASSWORD` | 别名对应的密钥密码。PKCS12 若使用同一密码，两项密码填写相同值 |
| `POCKETOPS_RELEASE_ARTIFACT_KEY` | 私有 APK 工件的加密密钥。用 `openssl rand -hex 32` 生成并通过安全渠道向验收人提供 |

签名四项均空时生成未签名 Release，报告标明 `SIGNING_NOT_CONFIGURED`，该 APK 无法安装。只配一部分时签名步骤列出缺少的机密名称并失败。四项齐全时使用配置的证书，`apksigner` 核验签名并记录证书 SHA-256。Android 原地升级要求和设备已安装的同包名应用使用同一证书。 [Android 应用签名](https://developer.android.com/studio/publish/app-signing)

macOS 可用标准输入写入签名库，在自己的可信环境把下方路径换成实际位置。

```sh
base64 -i /受控路径/pocketops-release.p12 | gh secret set ANDROID_KEYSTORE_BASE64 \
  --repo koajsj/PocketOps --env pocketops-release-build
```

公开仓库中，有读取权限的登录用户可下载 Actions 工件。配置工件密钥后，APK、SHA-256 和签名报告放入加密工件 `PocketOps-Android-Release-<commit>-<run>-<attempt>`，保留 7 天。未配置密钥时，工作流仅上传核验报告和候选源码快照，摘要标明 `APK_ARTIFACT_KEY_NOT_CONFIGURED`。 [GitHub Actions 工件下载](https://docs.github.com/en/actions/how-tos/manage-workflow-runs/download-workflow-artifacts)

从运行详情下载工件并解开 GitHub ZIP 后，在空目录中交互解密并核对 APK。只有 `RELEASE-KEY-SIGNED` 工件可按 [手工验收矩阵](acceptance-matrix.md) 在隔离真机上安装。

```sh
gpg --output pocketops-release-apk.tar --decrypt pocketops-release-apk.tar.gpg
mkdir pocketops-release-apk
tar -xf pocketops-release-apk.tar -C pocketops-release-apk
(cd pocketops-release-apk && shasum -a 256 -c app-release.apk.sha256)
```

## 人工安全证据

独立审核人依据 [手工验收矩阵](acceptance-matrix.md) 确认与正式包负载一致的候选。只有取得实际证据后才登记 `docs/pocketops/release/security-review.json`。

- `sourceCommit` 使用已审阅候选的完整 SHA，与 `source-inputs.json.reviewedSourceCommit` 相同。该 SHA 必须是最终提交的祖先，两者在发布证据目录之外的 Git 树必须相同。
- `payloadSha256` 取自同一候选的 `apk-closure.json`。它比对非签名 ZIP 条目的路径、大小及内容摘要。正式 APK 的证书和完整文件 SHA-256 由独立报告核对。
- `reviewer` 记录可辨认的审核人标识。`areas` 须包含 `sshTrust`、`keystore`、`commandApproval`、`terminalClipboard`、`sftp`、`coldStart`。每项只有实审完成后才填 `status: VERIFIED`，并附 `evidenceReference` 指向脱敏证据。当前证据缺失时阻断发布。
- 公开分发另需独立批准同一个最终审阅 SHA，并逐项核对拟公开的 APK、证书、人工记录、对应源码、许可和 SBOM 的摘要。当前工作流仅交付加密工件，公开发布仍关闭。

## Android 启动图标

[原始 PNG](../../pocketops/android/artwork/launcher-icon.png) 为维护者提供的图稿，并随对应源码归档保留。Android 使用从同一原图等比缩放的 48、72、96、144 和 192 像素资源。图稿的构图和配色沿用原图，启动器按设备密度选择 `@mipmap/ic_pocketops`。源码检查校验原图、各密度 PNG 与清单引用。 [Android 清单](../../pocketops/android/app/src/main/AndroidManifest.xml)

## 候选与对应源码

[归档入口](../../pocketops/ci/source-bundle.sh) 有三种调用方式。

| 接口 | 依据与输出 |
|---|---|
| `snapshot AUDIT ARCHIVE` | 按精确 `HEAD` 归档 Git 文件，包含 PocketOps、原生 Kotlin、固定 dartssh2 源码、锁和归属。用于记录源修订和验证历史排除项。 |
| `evidence AUDIT JSON` | 仅在 GitHub 托管 runner 上运行。对照锁和已解析 Pub 文件读取原始包，对 Maven 记录可取得的源 JAR，采集固定 Flutter 框架与引擎、引擎 DEPS、Dart、Skia 和 Material SVG 输入。结果保留来源、SHA-256、可复核的通知及待核对项。 |
| `release AUDIT ARCHIVE APK_REPORT` | 保留供将来经单独授权的发布流程使用。要求注释标签下人工批准的精确提交，并校验正式签名报告、APK 哈希、人工证据、锁、完整 SBOM 和组件审核记录。当前构建只生成候选源码快照。 |

发布审阅保存在 `docs/pocketops/release/`。该目录的审阅文件须由真实候选制品和源码资料支持。

- `sbom.cdx.json` 是审核过的组件基线。构建时另行生成绑定实际 APK SHA-256 的 SBOM，并对账组件身份、范围和许可。已解析的清单保留 Release Maven、Pub 与构建输入，由 `resolvedInventorySha256` 绑定。
- `THIRD-PARTY-NOTICES.txt` 提供实际分发所需的版权、许可正文及 NOTICE。验证器与实际 APK、上游档案及嵌入 dartssh2 的通知对照。
- `source-inputs.json` 绑定 `pubLockSha256`、`mavenLockSha256`、`flutterFrameworkRevision`、`flutterEngineRevision`、`gradleWrapper`、`sbomSha256`、`noticesSha256`、`dartssh2SourceManifestSha256` 和 `resolvedInventorySha256`。以签名类型登记已复核的构建变体和 `apkModes` 闭包材料。每项 `sources` 填固定 `revision`、公共 HTTPS `source`、`sha256`、`license`、`copyright` 及可匹配 `notice`。Android 引擎的已定位源依赖按固定 DEPS 核验并纳入对应源码。Material Icons SVG 以 `delivery: embedded` 记录。源索引、上游许可和 Dart 转换结果随精确提交快照交付。图标组件 ID 为 `material-icons-svg`，摘要使用 [矢量源索引](../../pocketops/third_party/material_icons/sources.json) 的 SHA-256。对同版本原仓库或源码 JAR 的引用记录其适用范围。 [Android 构建源与处置](ANDROID_DEPENDENCY_CLOSURE.md)

`apkModes` 中每个变体的 `flutterNoticeLabels` 以 Flutter 标签为第一层键、实际正文 SHA-256 为第二层键，值是该正文已经核实的 `sources` 记录 ID 数组。同一标签的多份正文分别映射。[Flutter 通知来源台账](flutter-notice-source-evidence.tsv) 将标签与正文摘要绑定到固定来源。每条审核记录至少匹配一个台账中的 URL、版本和内容摘要，归档核验实际的许可路径。发布通知文件还须包含 APK 中各段正文。最终 SBOM 的 `NOTICES.Z` 文件条目记录台账摘要。SBOM 把已由原文确认的授权带入候选结果，审核缺口存在时仍保留 `incomplete`。

同一变体的 `androidPayload` 按实际 ZIP 路径记录 DEX、Android 资源与打包元数据。每项包含 `componentRefs` 和可复核的 `basis`。应用自身用 `pocketops-application`。Flutter 资产逐字节与构建输出比较，着色器另记录编译器及被构建使用的源文件，源码归档检查原文件摘要。签名封装由独立签名报告核对。最终 SBOM 为每个非签名文件保存摘要，在 `sbom-validation.json` 记录图、文件归属、许可证及锁定源码对账，绑定同一提交、APK 和 SBOM 的摘要。

`delivery` 表明如何提供源码，`deliveryBasis` 说明依据。嵌入的 dartssh2 用 `embedded`，并绑定其逐文件清单。归档配送用 `archive`，支持记录确切的 `sourcePaths` 并核对每项已落盘。允许公开固定外部来源的输入用 `reference`，仍实际确认可访问与摘要。可执行原生库、嵌套制品、密钥样式文件和历史排除项会被拒绝。生成的标准 Gradle wrapper 按三文件摘要审核，随对应源码附带。归档内的工具链说明与构建脚本提供构建入口。 [固定工具链](toolchain.md)

RapidJSON 的固定源树包含仅供测试的 gtest 子模块声明。Android 对应源码采用 `sourcePaths`，保留 `include/rapidjson`、`BUILD.gn`、`LICENSE` 和 `license.txt`。先核对整个上游源树，再提取选定路径。`BUILD.gn` 自带 The Fuchsia Authors 的 BSD-3-Clause 声明，作为构建源码一并保留。 [固定 GN 文件](https://flutter.googlesource.com/third_party/rapidjson/+/47253cab97e9cfe99dbd6b90836fc11589d7d802/BUILD.gn)

历史取证已用归档安全检查实读 ICU、FreeType、HarfBuzz 的候选源码选择，以及完整的 libjpeg-turbo 源树。ICU 对应源码还需保留数据生成涉及的 `filters`、`cast/patch_locale.sh` 和 `cast/brkitr.patch`。选择仍须按实际发布的引擎生成入口复核。 [Android 引擎输入及通知](ANDROID_DEPENDENCY_CLOSURE.md)

Wuffs 固定镜像 `600cd96` 的 `sync.txt` 给出原源码 `1b9a6cb`。两份归档中的 `release/c/wuffs-v0.2.c` 与 `release/c/wuffs-v0.3.c` 已分别逐字节核对。对应源码还要求原仓库中的 Wuffs 语言、Go 生成器和构建输入。已按发布归档规则检查候选选择的 222 个文件。 [固定镜像同步清单](https://github.com/google/wuffs-mirror-release-c/blob/600cd96cf47788ee3a74b40a6028b035c9fd6a61/sync.txt) · [固定原源码](https://github.com/google/wuffs/tree/1b9a6cb85b9f359595bd264d4c95da5d1291adc5)

两个归档入口统一输出 `SOURCE_REVISION` 和 `SOURCE_MANIFEST.sha256`。时间戳、归属和排序固定，归档后逐文件回读复核。对应源码额外保留最终 APK 报告、闭包和 SBOM、release 标签、源码取得记录与 wrapper 校验值，供读者查出文件和 APK 的共享版本依据。当前含全部审阅材料的对应源码、最终 SBOM 与制品分发仍待真实 runner 证据和人工复核。 [发布输入验证](../../pocketops/ci/review-release.py)
