# 源码归档与 GitHub 托管构建

[Android 工作流](../../.github/workflows/pocketops-android.yml) 接受本仓库的 `main` 和匹配的 `flutter-v*` 标签。应用、构建配置和用于发布的许可资料变更触发构建。README 和常规文档变更跳过自动构建。分支校验和所有者预览属于不同并发组。新分支运行可取消同组旧运行。标签运行独立。

| Job | 入口和时限 | 依赖及产出 |
|---|---|---|
| `source` | 所有入口，10 分钟 | 校验独立 Git 历史、源码范围、dartssh2 和图标摘要、Android 清单。标签另核对注释标签、版本、同 SHA 的分支构建、审阅输入及受保护环境。 |
| `android` | 标准 `main` 验证，60 分钟 | 先经 `source`，再用同一个 runner 解析锁定的 Pub、分析和核对格式、编译 Debug 与 Release。报告保留 14 天，格式差异保留 7 天。 |
| `device-preview` | 所有者手动启用，45 分钟 | 先经 `source`，独立环境提供预览密钥。核验 Release APK 后只上传加密工件，保留 7 天。 |
| `release-verify` | 有效 Beta 标签，60 分钟 | 先经 `source`，使用签名环境构建并签名一次，校验正式 APK、SBOM、对应源码和人工审查记录。加密交接保留 7 天。 |
| `publish` | 有效 Beta 标签，20 分钟 | 独立发布环境审批后，按交接工件 ID 和摘要解密，逐项重核拟发布资产。仅此 job 有 `contents: write`。 |

标准分支流水线为 Debug 和 Release 共用 Flutter SDK、Pub 解析、Gradle daemon 和依赖取证。Release 使用临时证书。两种 APK 都核对包 ID、版本、合并 Manifest、签名、ABI 及 16 KiB ELF 和 ZIP 对齐。分支构建仅上传依赖与许可报告、APK 摘要、候选 SBOM 和精确源码快照。候选 SBOM 有审阅缺口时标记为 `incomplete`。GitHub 托管流程执行编译与制品检查。应用运行行为按 [手工验收](acceptance-matrix.md) 另行记录。

Gradle 下载缓存键包含构建配置、锁、宿主架构及工具链脚本。构建与 APK 核验通过后移除锁和回收标记，再保存公开依赖下载。工具链及第三方 Actions 固定版本或完整提交 SHA。Gradle 解析和 APK 构建遇明确的 HTTP 429、5xx 或依赖仓库连接瞬断，最多尝试三次同一命令。校验不符、制品缺失及其他构建错误直接失败。Gitiles 源归档用 `archiveTreeSha256` 核对内容树，实际文件传输摘要另记于收据。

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

仓库所有者可在 GitHub 的 `pocketops-private-preview` 环境设置独立的 `POCKETOPS_PREVIEW_ARTIFACT_KEY`，然后在 `main` 手动启用 `device_preview`。预览使用临时证书签名，核验合并 Manifest、签名、两种 ABI 和 16 KiB 对齐后，由所有者在隔离真机上安装并按手工矩阵验收。预览报告 `pocketops-preview-signed.json` 记录同一算法的 `payloadSha256`。

从对应运行下载 `pocketops-preview-encrypted-…` 工件，解开 GitHub 的 ZIP 后，用 GnuPG 交互输入预览密钥解密 `pocketops-device-preview.tar.gpg`。先解到空目录，再核对其中的 APK 和 `SHA256SUMS`。每次预览的临时签名不同，安装包可与原 Kotlin 版共存，同包名的旧体验包升级前需确认配置备份及签名。此流程通过加密工件交付，GitHub 上的历史体验草稿单独保留。

```sh
gpg --output pocketops-device-preview.tar --decrypt pocketops-device-preview.tar.gpg
mkdir pocketops-device-preview
tar -xf pocketops-device-preview.tar -C pocketops-device-preview
(cd pocketops-device-preview && shasum -a 256 -c SHA256SUMS)
```

## 人工安全证据

独立审核人依据 [手工验收矩阵](acceptance-matrix.md) 确认与正式包负载一致的候选。只有取得实际证据后才登记 `docs/pocketops/release/security-review.json`。

- `sourceCommit` 使用已审阅候选的完整 SHA，与 `source-inputs.json.reviewedSourceCommit` 相同。该 SHA 必须是最终提交的祖先，两者在发布证据目录之外的 Git 树必须相同。
- `payloadSha256` 取自同一候选的 `apk-closure.json`。它比对非签名 ZIP 条目的路径、大小及内容摘要。正式 APK 的证书和完整文件 SHA-256 由独立报告核对。
- `reviewer` 记录可辨认的审核人标识。`areas` 须包含 `sshTrust`、`keystore`、`commandApproval`、`terminalClipboard`、`sftp`、`coldStart`。每项只有实审完成后才填 `status: VERIFIED`，并附 `evidenceReference` 指向脱敏证据。当前证据缺失时阻断发布。
- 签名与公开发布环境分别校验同一个最终审阅 SHA。核验后的签名 APK、人工记录、源码归档、许可和 SBOM 加密交接，发布前再次核对 SHA-256 和实际上传的字节。

## Android 启动图标

[原始 PNG](../../pocketops/android/artwork/launcher-icon.png) 为维护者提供的图稿，并随对应源码归档保留。Android 使用从同一原图等比缩放的 48、72、96、144 和 192 像素资源。图稿的构图和配色沿用原图，启动器按设备密度选择 `@mipmap/ic_pocketops`。源码检查校验原图、各密度 PNG 与清单引用。 [Android 清单](../../pocketops/android/app/src/main/AndroidManifest.xml)

## 候选与对应源码

[归档入口](../../pocketops/ci/source-bundle.sh) 有三种调用方式。

| 接口 | 依据与输出 |
|---|---|
| `snapshot AUDIT ARCHIVE` | 按精确 `HEAD` 归档 Git 文件，包含 PocketOps、原生 Kotlin、固定 dartssh2 源码、锁和归属。用于记录源修订和验证历史排除项。 |
| `evidence AUDIT JSON` | 仅在 GitHub 托管 runner 上运行。对照锁和已解析 Pub 文件读取原始包，对 Maven 记录可取得的源 JAR，采集固定 Flutter 框架与引擎、引擎 DEPS、Dart、Skia 和 Material SVG 输入。结果保留来源、SHA-256、可复核的通知及待核对项。 |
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
