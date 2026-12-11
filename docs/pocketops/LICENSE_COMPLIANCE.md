# 许可、版权和对应源码

## 本地源码快照

PocketOps 的组合应用采用 GNU AGPL-3.0。[原文](../../LICENSE)、[上游归属与修改日期](UPSTREAM_PROVENANCE.md)、[第三方通知](../../THIRD-PARTY-NOTICES.txt)随独立源码一并保存。Android 的“关于与许可证”提供版权与无担保声明、项目源码入口、AGPL 和协议库中 bcrypt 的额外声明。Flutter 收集的其他组件许可与该入口在实际 APK 中的可读性待核对。

[许可清单](dependency-license-inventory.tsv)涵盖直接生产声明、已发现的传递边、工具链、字体、原生和被排除项。**CLEARED** 仅表示对应范围内的文本和来源已经对上；**NEEDS_EVIDENCE** 表示精确版本、字节、版权所有者或适用范围待核对。编译器、SDK 或构建脚本必要性不能作为其工件已进入 APK 的证据。具体 APK 的纳入范围和证据由当次 runner 记录，完整分发审阅仍为 **BLOCKED**。

- **AGPL-3.0** 覆盖组合应用及其修改。准备逐版本对应源码与构建安装材料，保留版权、许可、日期和修改通知。发布页将安装包与同提交对应源码并列提供，按分发渠道复核安装信息和许可证条款，保留适用的交互式法律声明。涉及远程网络交互时，按第 13 节核对适用范围。 [GNU AGPL v3](https://www.gnu.org/licenses/agpl-3.0.html)。
- **MIT / BSD / ISC** 已核对 dartssh2 根 MIT、xterm_plus MIT、crypto 与 Flutter 框架 BSD-3-Clause，以及 dartssh2 加密 OpenSSH 密钥调用到的 Blowfish/BSD-3-Clause 和 bcrypt/ISC 权利声明。原样保留 xuty、Dart、Flutter、Niels Provos、Ted Unangst、Joyent 和移植人员声明。外部依赖版本仍以真实锁和归档文本为准。
- **Apache-2.0** 核对 Material Icons 原项目许可和 Android 构建依赖候选。最终须锁定实际字体字节来源和每个 Maven 制品的原始 LICENSE、NOTICE 及修改声明。原 ServerBox Monitor 的 Apache NOTICE 对应已排除的 SDK，不代替实际 APK 通知。 [Material Icons](https://github.com/google/material-design-icons)。
- **GPL-2.0 / GPL-3.0 / LGPL / MPL-2.0 / 其他** PRoot 源文件有 GPL-2.0-or-later 证据，talloc 源码有 LGPL 证据，原 ELF 来源仍未闭合并已排除。独立 Android 源码未纳入另一个已确认的 GPL-3.0 或 MPL-2.0 组件。实际 SDK、引擎和原生传递图须对照制品逐项检查这些许可、文件级源码义务及兼容性。未知授权不进入可分发制品。

## 历史 48 条记录

[逐项处置矩阵](legacy-license-dispositions.csv)保留原 assessment 清单的顺序、固定版本或 commit、来源路径与重复条目。计数为 1 条 Gitlink、2 条 Dart path、18 条 Cargo manifest、19 条 Cargo path 与 8 条 npm，全部 **EXCLUDED**。逐项排除以独立根快照、实际依赖入口和构建声明为依据。这些组件原许可证或所有权仍保留 NEEDS_EVIDENCE。矩阵中的 EXCLUDED 表示未纳入当前源码和静态依赖声明；实际 APK 仍需复核。

[二进制溯源](BINARY_PROVENANCE.md)的两枚 ELF 来自资产清单，独立于上述 48 条。除了排除 PRoot，还移除了与 Android 闭包无关的上游字体/图标/图片、平台二进制、网站、Agent、Monitor、桌面目录和对应脚本。当前应用图标为 [维护者提供的启动图稿](../../pocketops/android/artwork/launcher-icon.png)，缩放和对应源码记录见[启动图标](SOURCE_BUNDLE.md#android-启动图标)。

## 历史 Pub 解析与当前依赖

[解析工件](https://github.com/koajsj/PocketOps/actions/runs/48480524318)显示 34 个主依赖可达包，加 6 个仅开发包。后者是 flutter_test、fake_async、leak_tracker、leak_tracker_flutter_testing、leak_tracker_testing 和 vm_service。quiver 经 matcher 引入的包须以实际依赖图与 APK 核对。组件名称或锁中的 transitive 标记不能推断 APK 纳入。 当前锁已按 GitHub 托管解析剔除这六项专用测试依赖，其余版本和摘要保持一致。 [锁文件生成记录](https://github.com/koajsj/PocketOps/actions/runs/48699306553)

[前端改动后的分支 CI](https://github.com/koajsj/PocketOps/actions/runs/48499305017) 留存的 Maven 报告在两个变体均记录了 48 个解析组件和 46 个二进制制品。联合图含 51 个组件，其中 3 个 Flutter 工件按变体替换。旧提取范围内两个变体均未采到内嵌通知，结论保留为缺证。新的采集范围深入 AAR 中的 `classes.jar` 与附带 JAR，并保留源 JAR 和 POM 的证据与待核对项。

Hosted 依赖的版本和归档 SHA-256 来自锁文件。提交的候选清单结合远端 LICENSE/NOTICE 与 Pub 图复核。quiver 3.2.2 的独立 NOTICE 要保留，dartssh2 的 MIT 与内嵌 bcrypt 的 BSD / ISC 声明分别保留，sky_engine 的多许可证聚合要对照实际 Flutter 引擎来源和 APK 通知。clock 1.1.3 的 Apache-2.0 正文不能证明组件版权持有人。

## Release 演练取证

`1066aec` 的 Release APK 取证匹配了 37 个既有 Pub 许可文本记录。Flutter 本地化和测试 SDK 包仍需以固定框架来源复核。Maven 两个无源 JAR 的节点是 `kotlin-stdlib-common@2.4.10` 和 `kotlinx-coroutines-bom@1.7.1`，在该变体仅有元数据，未观察到对应 APK 条目。六个 Flutter Maven 工件仍由引擎来源对账。91 个组件的完整许可处置、108 个 Flutter 通知标签的来源映射及对应源码清单仍待审核。 [Release 演练](https://github.com/koajsj/PocketOps/actions/runs/48502988035)

复核同轮报告时，先对 35 个锁定 Pub 归档的许可原文逐文件比对取证 SHA-256，再用 Flutter 通知采用的文本摘要对照同名标签。34 个标签的正文全部匹配。`equatable` 标签含两份正文。2026 年版权文本匹配 Pub 归档，2018 年版权文本匹配引擎 DEPS 固定的 `2117551ff3054f8edb1a58f63ffe1832a8d25623`，去掉上游 LICENSE 的标题后正文 SHA-256 为 `0df5a14ed85c453b0fbc330e9f02d473a60e2974e1100571ed6a2790bc6d2d6d`。两个来源均应保留。 [Equatable 固定版本 LICENSE](https://github.com/felangel/equatable/blob/2117551ff3054f8edb1a58f63ffe1832a8d25623/LICENSE)

实际 APK 的 108 个 Flutter 标签包含 1,708 组标签与正文摘要、1,583 个去重后的正文摘要。按固定 Flutter 收集器从锁定的 Pub 和 SDK 许可输入重新展开，三次历史取证均完全匹配。`sky_engine` 的 SDK 许可原文 SHA-256 为 `0d5050142d6b4605704d8844fcd5656ac23e718cf8f7d1e41149950da5edb4ef`，贡献 73 个标签下的 1,671 组记录。APK 闭包脚本现在保留每组正文的输入包、文件名和原始摘要。SDK 聚合文件到原始第三方源码、版权与通知的映射仍需完成。 [固定版本的 Flutter 许可收集器](https://github.com/flutter/flutter/blob/ae9b586f34a8443573f82ef57c3bf914a908cbf7/packages/flutter_tools/lib/src/license_collector.dart)

同轮 43 个 Maven 源 JAR 的坐标、原始 URL、SHA-256 和实际 APK DEX 类名匹配数已登记。取证深度内各 JAR 都未嵌入许可文件。已对 38 项找到确切上游版本的根许可，其中 29 项为 AndroidX，另外 9 项为 ReLinker、Kotlin、协程、JetBrains Annotations 与 JSpecify。4 项旧版 AndroidX 仍缺已确认的发布源码根，1 项有父 POM 声明。DEX 类名关联用于定位入包代码。逐文件版权、源 JAR 与上游树的等价性和分发处置仍待审阅。 [逐项 Maven 证据](maven-source-license-evidence.tsv) · [AndroidX 发布记录](https://developer.android.com/jetpack/androidx/versions)

`com.google.guava:listenablefuture:1.0` 的 POM 通过 `guava-parent:26.0-android` 继承 Apache-2.0。已核对父 POM 的 SHA-256 `f8698ab46ca996ce889c1afc8ca4f25eb8ac6b034dc898d4583742360016cc04`。发布通知仍需复核该版本原文和版权。 [Maven Central 父 POM](https://repo.maven.apache.org/maven2/com/google/guava/guava-parent/26.0-android/guava-parent-26.0-android.pom)

历史演练中的 Material Icons OTF 对上了 Flutter 字体归档与裁剪输入，生成源材料仍 **NEEDS_EVIDENCE**。当前源码使用固定 Google Material Icons Apache-2.0 SVG，源路径、摘要、转换器及许可已入库，旧 OTF 的当前源码处置为 **EXCLUDED**。最终签名 APK 的字体条目与许可仍为 **NEEDS_REMOTE_VERIFICATION**。 [Flutter 历史字体来源](https://github.com/flutter/flutter/commit/fb2f4c9cb9b1fc503a6eed81fc21a899cbc31150) · [固定 SVG 索引](../../pocketops/third_party/material_icons/sources.json)

下列 `1066aec` APK 正文已与固定上游文件比对。摘要按 APK 取证规则去掉正文首尾空白，覆盖数以对应标签的正文为分母。

| 标签 | 已对上 | APK 正文 SHA-256 | 固定上游原文 |
|---|---:|---|---|
| angle | 1 / 59 | `9844c04b89eb2c53d9f9536fd6aeca21e13756e92a4b288099c1eaf090039b08` | [LICENSE](https://flutter.googlesource.com/third_party/angle/+/a8d74ca3e5e9e4ffa241330ceedcbe302443e472/LICENSE) |
| dart | 1 / 44 | `d5237cd2c5aa5adedde5dba7c125ec7381ace4d7e97e01642a6873a43ce5fa64` | [LICENSE](https://github.com/dart-lang/sdk/blob/fa8c1270c374c1346931583a17c3b7f278d3822d/LICENSE) |
| flutter | 1 / 10 | `3a6b722106e839505eee0dfa62391c5075c50c448904682f9e0cc7a0ad3258a4` | [LICENSE](https://github.com/flutter/flutter/blob/ae9b586f34a8443573f82ef57c3bf914a908cbf7/LICENSE) |
| harfbuzz | 1 / 141 | `52bbb9bf44598471a23ceb9de91f3b89dc488be649d215cc29a2c92d67639774` | [COPYING](https://flutter.googlesource.com/third_party/harfbuzz/+/49844c32a7a3f6be371355a1213c952a3f4a44e7/COPYING) |
| libjpeg-turbo | 1 / 92 | `716cba0b0f61e77a448dd8aa00dd592747beeb531552ad2da3d1e1dba0e19f3e` | [LICENSE.md](https://flutter.googlesource.com/third_party/libjpeg-turbo/+/0fb821f3b2e570b2783a94ccd9a2fb1f4916ae9f/LICENSE.md) |
| rapidjson | 1 / 3 | `fb16237fb93e604c0c83555471d735a2fa69c997252ff1d43b5621f0b55f0232` | [LICENSE](https://flutter.googlesource.com/third_party/rapidjson/+/47253cab97e9cfe99dbd6b90836fc11589d7d802/LICENSE) |
| skia | 1 / 107 | `3938189de0ba4d8659d7b2ea0ad834ddecb4a6bf1da8530ea876cd2fc48b3336` | [LICENSE](https://github.com/google/skia/blob/0e5d8d1be81b22f5529a41cf4810dd89b63527ba/LICENSE) |
| boringssl | 1 / 1，原文节选 | `4bf96504d6e83ce5c6fc7167f1795d9ceaa68e70ab86bc5d08ab93184262bbbe` | [LICENSE](https://github.com/google/boringssl/blob/c7eb007fd10627f1abb41a3e368b85e24cd20af9/LICENSE) |
| icu | 1 / 480，原文节选 | `0a8ae4176a555faab6b9bfce2cbbd46a75da671a28c5251012c90294180b29a8` | [LICENSE](https://chromium.googlesource.com/chromium/deps/icu/+/5aa526207171ecadf31597f0980a7b7ad8872f33/LICENSE) |

## 发布所需证据

### Maven 原始文本

43 个固定源 JAR 坐标共引用 9 个不同的原文摘要。已有 GWT Apache-2.0 文件命中其中 1 个摘要，Guava、Kotlin 和 JSpecify 的各自来源仍按台账记录。下列 8 个原文摘要已定位。源 JAR 的坐标、版本、源地址、既有摘要、DEX 匹配数和版权例外逐项保存在台账。当前分发处置及入包情况仍须核对同一正式签名 APK。所有缺失原文在本轮均为 **NEEDS_REMOTE_VERIFICATION**。 [Maven 逐组件台账](maven-source-license-evidence.tsv) · [已有 Apache-2.0 正文](notices/kotlin-stdlib-2.4.10-gwt.APACHE-2.0.txt)

| 组件、版本及文本 | 原文 SHA-256 前缀 | 版权、许可与固定来源 |
|---|---|---|
| AndroidX 较新源根 LICENSE，27 个版本化坐标 | `809fa1ed` | Apache-2.0，Android Open Source Project 的文件级声明按各版本源码确认。以 Activity 1.8.1 固定提交为例，其余坐标使用台账的各自修订。 [固定根许可](https://android.googlesource.com/platform/frameworks/support/+/b9ef80de74ee258455627f176f46da81e48ac3b2/LICENSE.txt) |
| AndroidX 旧源根 LICENSE，6 个版本化坐标 | `0d542e0c` | Apache-2.0，已找到旧版根许可或源文件对应，仍需确认各坐标的原始版权。以 CustomView 1.0.0、Loader 1.0.0、Interpolator 1.0.0 和 ViewPager 1.0.0 共用的固定源码修订为例。 [固定根许可](https://android.googlesource.com/platform/frameworks/support/+/96237d5a9aabb984d35a07fb2d17f4f01cb905c7/LICENSE.txt) |
| ReLinker 1.4.5 LICENSE | `91a9b0c4` | Apache-2.0，KeepSafe Software, Inc.（2015–2016）。 [固定许可](https://github.com/KeepSafe/ReLinker/blob/41a5e0ce54a171b4633380404bb99dece01a6582/LICENSE) |
| kotlinx-coroutines Android、Core 与 Core JVM 1.7.1 LICENSE | `b1febe63` | Apache-2.0，JetBrains 和贡献者。 [固定许可](https://github.com/Kotlin/kotlinx.coroutines/blob/02382479398518ea1c4507170aa92692595b6839/LICENSE.txt) |
| 同版 kotlinx-coroutines NOTICE | `e2d729c0` | JetBrains 及作者和开发者（2016–2021）的库归属。 [固定通知](https://github.com/Kotlin/kotlinx.coroutines/blob/02382479398518ea1c4507170aa92692595b6839/license/NOTICE.txt) |
| JetBrains Java Annotations 23.0.0 LICENSE | `8c1e966c` | Apache-2.0，台账记录 JetBrains（2000–2016）。 [固定许可](https://github.com/JetBrains/java-annotations/blob/5d06c0c48e0a4fe44b2bc0d5d3e8b113c7a57de2/LICENSE.txt) |
| Kotlin stdlib 2.4.10 来源树 NOTICE | `0b09a83d` | JetBrains 及作者和开发者（2010–2024）。根 NOTICE 标明 Kotlin Compiler，适用的运行库归属另审。GWT 与 ThreeTenBP 通知单列保留。 [固定通知](https://github.com/JetBrains/kotlin/blob/5687445832cd835b4509b9fbc264cdf1a8201093/license/NOTICE.txt) |
| Kotlin stdlib JDK7、JDK8 1.8.20 来源树 NOTICE | `ea709935` | JetBrains 及作者和开发者（2010–2023）。根 NOTICE 标明 Kotlin Compiler，运行时适用性按源 JAR 和最终制品核对。 [固定通知](https://github.com/JetBrains/kotlin/blob/01a381b892f940d7995ec98e05a8a62011064b2b/license/NOTICE.txt) |

在另行授权的托管 runner 上对照每个坐标取得完整固定源 JAR 和所引用的原文，核对原始 SHA-256、源码头、内嵌声明与实际分发范围。经审阅的法定正文放入正式聚合通知，原文摘要按既有门槛校验。未确认的版权及仅有历史 DEX 命中的入包判断继续保留为缺证。维护者 Mac 上只查看网页和已有台账。

托管取证的 `maven-notice-originals.json` 列出实读来源、摘要匹配及失败状态，有匹配的原文随报告存放在 `maven-notice-originals/`。同一原文可由台账中任一固定来源取得。每个坐标的来源对应、源 JAR 与分发结论仍按同次 APK 取证逐项审阅。

### Flutter 通知、正式 SBOM 与对应源码

历史取证的 108 个标签、1,708 组标签及正文摘要已有固定来源记录。Fuchsia 的旧快照记录与实际 Android 分发处置仍需分别审阅。以当前签名 APK 逐项核对 Flutter 通知、加载的原生库、字体条目与组件范围。正式 SBOM、审阅后通知及对应源码均为 **BLOCKED**，完成后需绑定同一 APK、两份锁、证书和源码提交。 [Flutter 逐正文台账](flutter-notice-source-evidence.tsv) · [对应源码流程](SOURCE_BUNDLE.md)

[APK 闭包核验脚本](../../pocketops/ci/review-apk-closure.py) 为候选 APK 产出实际材料清单、CycloneDX、许可矩阵和待补证据。原始 LICENSE、NOTICE 和 AAR/JAR 内嵌文本先按摘要记录。POM 许可声明用于追溯，最终结论还须有实际制品与对应发布源码支持。Flutter 生成的 APK 通知必须按实际解压内容逐标签复核，字体剪裁前后的散列需要保留。历史记录由 APK、有效依赖图和归档实际路径再核对。来源候选保持待审阅。候选报告提供 Maven 制品字节匹配和源 JAR 证据，无法直接匹配的资源继续人工对账。zlib 固定源码选择及原始许可已接入对应源码校验。[固定源码选择](zlib-source-selection.json)

手动取证运行收到正式签名 APK 和同提交来源回执后，会生成 `release-review-candidate.json`。其中包括 APK、证书和非签名内容摘要，组件的已见通知摘要，Flutter 正文对应的固定来源候选，以及 Maven 原文所需的摘要。`NEEDS_REVIEW` 和 `LEDGER_ONLY` 记录分别表示需完成分发审阅和来源仍只见于已有台账。审阅人按 [对应源码流程](SOURCE_BUNDLE.md) 核对实际制品、归属、源码路径和交付范围。

Maven 台账的固定原文摘要随同版本源 JAR 一起核对。已保留的原文可来自本目录的 `notices/`，其余由审阅者把已核实的原始字节提交到 `docs/pocketops/release/maven-notices/<SHA-256>.txt`。最终通知须保留这些原文和实际 AAR/JAR 中观察到的通知。运行时 Maven 二进制制品所对应的完整固定源 JAR 随归档交付。Flutter Maven 制品使用相同引擎修订的源码。只含元数据的坐标继续核对 POM。

审核人先提交来源和通知审阅材料，再对相同应用源码和 APK 重新生成 CycloneDX。`sbomSha256` 在这一步完成后登记。正式流程逐字节核对提交的 SBOM 与重新生成的文件，并验证图引用、分发范围、非签名 APK 条目的摘要、来源和通知。完整 SBOM、对应源码归档、正式签名候选和独立审阅仍需要同一个实际 APK。当前工作树只有校验源码，实际制品和法律声明验收均为 **NOT_RUN**。 [对应源码流程](SOURCE_BUNDLE.md) · [CycloneDX 1.5](https://cyclonedx.org/docs/1.5/json/)
