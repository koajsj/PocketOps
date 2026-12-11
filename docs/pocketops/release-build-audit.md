# Android Release 构建审查

历史基线 `b61de7a7859cfaab7b6d6d749e606f07f2534aef` 将多个构建入口收敛到一次 Release 编译。安全审查基线 `3acdc07` 在工作树中拆出独立签名 runner。编译、依赖解析和取证仍只在构建 runner 执行。签名 runner 通过固定证书的密文交接取得精确构建及审核输入，复核 APK 后进入私有交付或独立发布审批。新链路的托管执行仍为 `NOT_RUN`。 [构建与交付约定](SOURCE_BUNDLE.md) · [安全审查](security-hardening.md)

## 已核实的失败与对照

| 证据 | 根因 | 状态 |
|---|---|---|
| [48695928609](https://github.com/koajsj/PocketOps/actions/runs/48695928609) | Dart 因废弃 import 在 fatal infos 检查失败，格式另有差异，未进入构建。 | **FIXED（基线）**。当前 import 用 widgets，保留分析和只读格式判定。 |
| [48699211449](https://github.com/koajsj/PocketOps/actions/runs/48699211449) | Job 级环境用了该位置不可用的 `runner.temp`，未创建 Job。 | **FIXED（基线）**。路径由 runner 步骤写入 `GITHUB_ENV`。 |
| [48699306553](https://github.com/koajsj/PocketOps/actions/runs/48699306553) | 删除测试入口后旧 Pub 锁仍含六个已移除包，托管锁差异门槛结束该次运行。 | **FIXED（基线）**。保留已校正的 `pubspec.lock` 和 `--enforce-lockfile`。 |
| [48699601160](https://github.com/koajsj/PocketOps/actions/runs/48699601160) | `workspace_theme.dart` 一行格式差异阻断后续构建。 | **FIXED（基线）**。GitHub 生成的修改已进入 `b61de7a`。 |
| [48510648267](https://github.com/koajsj/PocketOps/actions/runs/48510648267/attempts/2) | Kotlin BOM 下载收到 Maven Central HTTP 429。 | **外部瞬态**。Release Maven 取证按错误种类最多重试两次。Flutter 的 APK 入口另有一次工具自带重试上限。 |
| [48519282324](https://github.com/koajsj/PocketOps/actions/runs/48519282324)、[48524860161](https://github.com/koajsj/PocketOps/actions/runs/48524860161) | 已编译 Release APK，旧设备验收分别在草稿交互与 `服务器` 控件断言失败。 | **REMOVED（旧自动化入口）**。真机行为仍由独立人工验收确认。 |
| [48699877736](https://github.com/koajsj/PocketOps/actions/runs/48699877736/job/149696568546) | `assembleRelease` 通过，生成约 42.2 MB 的 Release APK，R8 mapping 已保存。工件用临时 Debug 证书，未安装到设备。 | **VERIFIED（历史构建）**。正式分发闭包仍缺 `docs/pocketops/release/source-inputs.json`。 [核验报告工件](https://github.com/koajsj/PocketOps/actions/runs/48699877736/artifacts/16481735436) |

历史 APK 为 `0.1.0-beta.1+1`，SHA-256 为 `c444c3c0739e5496e0f35c8d48a0faa406bfe64f4a06ffc230f6a5d4a62f71e3`。`arm64-v8a` 和 `x86_64` 的 4 个库通过实际 ELF 和 ZIP 16 KiB 对齐核验。新流程从 `pubspec.yaml` 读取 Release 版本并在没有配置签名时报告 `SIGNING_NOT_CONFIGURED`。上述历史证据只绑定旧 APK。

## 文件和调用清单

| 路径 | 调用方与职责 | Release 必要性、重复与处置 |
|---|---|---|
| `.github/workflows/pocketops-android.yml` | `main` push 或手动，管理工具链、锁、制品和工件 | 必需。合并源码 Job，移除 Debug、预览、标签重复构建及自动发布。保留文件路径。 |
| `.github/actions/` | 基线无仓库自有 Composite Action | 无清理项。第三方 Actions 的 5 个完整提交 SHA 已通过上游 API 核对。 |
| `pocketops/ci/toolchain.sh` | 工作流调用，安装固定 Flutter、SDK、NDK 和生成 Gradle wrapper | 必需。构建 Job 使用已验证 Gradle ZIP。签名 Job 只用固定版本的 Android Build Tools，正式源码归档校验已经生成的 wrapper。 |
| `pocketops/ci/build-android.sh` | 工作流调用，Pub 获取、Maven 取证与唯一 APK 构建 | 必需。移除 Debug、preview 和标签分支，删除重复 classpath 打印任务。 |
| `pocketops/ci/gradle-runtime-evidence.gradle` | app Gradle 脚本加载，取证任务记录锁定图、类、POM、许可和构建 classpath | 必需。仅解析 Release runtime，不生成 Debug 报告。 |
| `pocketops/ci/inventory.py` | `build-android.sh release` 读取同一次 Gradle 构建生成的证据和 Pub 图，核对锁并记录已解析 SBOM | 必需。单配置校验取代两变体图合并。 |
| `pocketops/ci/record-apk-inputs.py` | APK 构建结束后记录未签名负载、R8、引擎和 SDK 输入 | 必需。非空 Release mapping 是强制证据。 |
| `pocketops/ci/sign-android.sh` | 工作流对齐 APK，有完整签名配置时使用维护者密钥 | 必需。移除临时证书生成及旧模式，区分未配置和配置错误。 |
| `pocketops/ci/verify-apk.py` | 工作流实读最终 APK、签名或未签名状态、Manifest、ELF、校验摘要 | 必需。移除 Debug 与预览文件名映射。 |
| `pocketops/ci/protect-artifact.sh` | 工作流加密已核验 APK | 私有交付必需。移除旧发布交接的解密、校验模式。 |
| `pocketops/ci/source-check.py` | 工作流及源码归档检查独立 Git 历史、嵌入源码、图标和 Android 安全边界 | 必需。保留。 |
| `pocketops/ci/apk_evidence.py` | APK、发布与许可证据脚本共享读取和摘要 | 必需。共享未签名输入检查，保留同一负载摘要。 |
| `pocketops/ci/source-bundle.sh` | 工作流归档精确提交并可选取证。保留严格的对应源码核验入口 | 许可与对应源码需要。严格入口增加人工安全记录和正式签名报告检查。 |
| `pocketops/ci/archive-source.py` | `source-bundle.sh` 归档并回读清单 | 候选与对应源码需要，保留。 |
| `pocketops/ci/collect-source-evidence.py` | 手动构建选择上游源码取证时调用 | 对应源码需要。只记录 Release Maven 清单。 |
| `pocketops/ci/source_acquisition.py` | 源码取证与对应源码审阅共享固定来源、下载及归档约束 | 许可证据需要，保留。 |
| `pocketops/ci/review-apk-closure.py` | 工作流核对真实 APK 字节与来源并生成候选 SBOM，正式模式严格核对处置 | 必需。两种签名状态共享同一 Release 核验路径。 |
| `pocketops/ci/review_apk_notice.py` | APK 闭包和对应源码核对 Flutter 通知正文及来源 | 许可证据需要，保留。 |
| `pocketops/ci/review-release.py` | 严格对应源码入口校验正式 APK、许可、SBOM、上游源和锁 | 公开分发门槛，保留。当前工作流生成候选取证。 |
| `pocketops/ci/review-security-evidence.py` | 严格对应源码入口比对人工验收、负载及审核提交 | 公开分发门槛，保留。 |
| `pocketops/ci/legacy-exclusions.py` | 工作流核对 APK 与源码快照中的历史排除项 | 必需，保留。 |
| `pocketops/ci/material_icons.py` | 源码检查、构建和许可证据脚本核对原始 SVG 与归属 | 必需，保留。 |
| `pocketops/ci/fetch-publication-history.sh` | 旧 Job 分别拉取历史和发布标签 | **REMOVED**。唯一 Job 在 checkout 后只补齐 main 历史。 |
| `pocketops/ci/publish-beta.py` | 旧 publish Job 写 GitHub 草稿并公开发布 | **旧实现已移除**。当前发布入口复用已验收草稿，只在独立审批后上传核验材料及公开。 |
| `pocketops/android/settings.gradle` | 固定 Flutter 插件加载、AGP、Kotlin 和插件仓库 | 必需，保留。 |
| `pocketops/android/build.gradle` | Gradle 仓库与实际应用输出目录 | 必需，保留。 |
| `pocketops/android/gradle.properties` | AndroidX、JVM 参数、AGP 9 Kotlin 兼容 | 必需，保留。 |
| `pocketops/android/gradle/wrapper/gradle-wrapper.properties` | 固定 Gradle 分发、摘要及标准 wrapper 路径 | 必需，保留。 |
| `pocketops/android/app/build.gradle` | Release 变体、插件、Android SDK、ABI 证据任务和锁 | 必需。只激活 Release 锁，保留 AGP 标准变体。 |
| `pocketops/android/app/gradle.lockfile` | Gradle 严格运行时锁，供 SBOM 和 APK 核对 | 必需。删除 3 个 Debug 专有 Flutter 坐标及 Debug 配置字段，48 个 Release 坐标与版本保持原样。 |
| `pocketops/android/app/src/main/AndroidManifest.xml` | 生产 Manifest 与 AndroidX receiver 合并规则 | 必需。保留现有权限和导出边界。 |
| `pocketops/pubspec.yaml`、`pocketops/pubspec.lock` | Flutter 生产依赖、SDK、资产和固定 Pub 版本 | 必需。无自有测试依赖。上游运行依赖仍有 `matcher → test_api` 解析边，保留原锁。 |
| `packages/dartssh2/pubspec.yaml` | 固定第三方源码的发布与开发声明 | 运行依赖和对应源码需要。原包开发声明不由应用解析运行。 |
| `README.md`、`docs/pocketops/SOURCE_BUNDLE.md`、`docs/pocketops/toolchain.md`、`docs/pocketops/PUBLICATION_STATUS.md` | 维护者查阅构建、工件和分发门槛 | 更新现行操作。移除预览、重复构建及自动发布使用说明，保留历史证据。 |

## 验收边界

- **VERIFIED（静态）**。核对唯一 Release 编译入口、构建与签名隔离、固定 Actions、候选 APK 报告边界、锁差集、源码与文档引用。在静态环境保留现有构建配置及生产代码。
- **NOT_RUN（本轮构建）**。新 Release 流程的编译、R8、签名、实际 APK SHA-256、ABI、16 KiB 和工件上传要由同一 GitHub 运行证明。暂停推送期间工作流保持本地待审阅。
- **BLOCKED（公开分发）**。仍需实际签名 APK、完整 SBOM、组件许可、对应源码、真机验收及独立审批。候选工件不等于公开分发凭据。
