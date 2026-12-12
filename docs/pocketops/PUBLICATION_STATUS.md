# 公开发布状态

**BLOCKED · 2026-12-12**。本次以 `main` 的 `9a901e6` 为审查基线。本地修改未提交，构建、签名、设备验收和发布均为 **NOT_RUN**。历史运行不能证明当前工作树可安装或可分发。

| 门槛 | 状态 | 实际证据及缺口 |
|---|---|---|
| 单一发布路线 | CLEARED | 发布分支为 GitHub `main`，保留 Flutter 独立根 `d98b1d837555ed204fd88c1fb03af5783870a470`。详见 [上游归属](UPSTREAM_PROVENANCE.md) |
| 历史 ELF Git 排除 | CLEARED / EXCLUDED | 以 Git blob ID、SHA-256 和源码清单对账。准确的二进制对应源仍待取证，真实 APK 路径和 ELF 待远端核验。详见 [ELF 报告](BINARY_PROVENANCE.md) |
| 历史 48 项 | EXCLUDED | 48 条逐项排除。未知的上游权利记录仍为 NEEDS_EVIDENCE。详见 [许可矩阵](legacy-license-dispositions.csv) |
| Android 声明范围 | PARTIAL | 原有安全和主要产品调用链的源码保留。当前是 Flutter + Dart SSH + Kotlin 平台桥。Pub 与 Maven 运行时已用 GitHub 托管解析结果锁定。与最终 APK 对应的完整 Android 许可闭包仍需复核。详见 [Android 闭包](ANDROID_DEPENDENCY_CLOSURE.md) |
| Rust / FRB | EXCLUDED | Android 功能沿 Flutter/Dart SSH 与 Kotlin 平台桥实现。生产入口与构建声明没有 Rust/FRB 调用链。 |
| 第三方许可与对应源码 | PARTIAL / BLOCKED | 本地固定许可、原文和归属已提供，dartssh2 已逐文件嵌入。缺实际解析的完整第三方来源、审核通知、SBOM 与对应源码记录。详见 [许可](LICENSE_COMPLIANCE.md) |
| 历史工作流 | `5a9fca4` 签名核验通过 · 真机 NOT_RUN | 该次 Release-only 运行记录了签名、两种 ABI 和 16 KiB 对齐。新候选需要重新取证。 [远端构建](https://github.com/koajsj/PocketOps/actions/runs/48735276091) |

## 当前审查

本地源码已接通从 `main` 复核候选并发布已验收草稿的流程，首次托管验证仍为 **NOT_RUN**。下列签名记录属于 `5a9fca4`，后续代码改动需重新取证并重新验收。四份正式审阅输入未具备，公开发布保持阻断。 [发布操作](SOURCE_BUNDLE.md)

- `5a9fca4` 两次 GitHub 托管取证的签名 APK 字节一致，SHA-256 为 `2faa2783f4aedee66f56ca86d21a369a4c01f7a50960eb6bf26930c1f11120f9`。第二次取得 zlib 固定源码，候选闭包仍因缺少正式的 `source-inputs.json` 标记 `BLOCKED`。 [构建与来源报告](https://github.com/koajsj/PocketOps/actions/runs/48735276091/artifacts/16497135877)
- zlib `7eda07b` 的 GitHub 和本机取证均得到树摘要 `60d6f6c79395a557fd49fc031c1ff3c4e51c7723d9a53f3a42edcc87f0e42aef`。从完整树筛出 156 个源文件，保留构建入口、许可和 16 条通知对应的源文件，排除 28 个上游 ZIP 测试夹具。筛选归档已逐文件回读，仍待纳入正式对应源码。 [固定源归档](https://chromium.googlesource.com/chromium/src/third_party/zlib/+archive/7eda07b1e067ef3fd7eea0419c88b5af45c9a776.tar.gz)
- 同一签名 APK 的候选 SBOM 含 98 条组件记录、66 个 APK 文件条目和 165 个依赖节点。文件摘要与闭包报告一致，244 个候选源码快照文件通过清单核验。候选 SBOM 有 34 个组件带许可证据，52 个 Android 文件条目仍待分配组件归属。正式组件许可、SBOM 和完整对应源码仍待审核。 [候选 SBOM 与源码证据](https://github.com/koajsj/PocketOps/actions/runs/48735276091/artifacts/16497135877)
- `2f2f3c8` 的分支运行在工作区图标的 Flutter Material 弃用导入和主题文件格式检查处失败，Android job 被前置失败跳过。已改用 Widgets 导入并调整主题格式。 [基线运行](https://github.com/koajsj/PocketOps/actions/runs/48695928609)
- `8ee75b2` 的 Release 演练已完成编译、临时签名、APK 和加密交接核验。后置设备验收在输入法显示时找不到「服务器」。根据新验收政策，当前工作流删除自动化运行步骤。启动、Keystore、SSH、终端和 SFTP 的人工复核仍是发布门槛。 [历史 Release 演练](https://github.com/koajsj/PocketOps/actions/runs/48524860161)

## 原项目保护

- 本机原 Kotlin `main` / `2a45fd5eddf2a5681bce4a7b6e873295073b7d95`。迁移前记录了 32 个已跟踪未暂存修改、14 个未跟踪文件，暂存为空。该工作树和原提交仍在本机，GitHub `main` 用于 Flutter 发布。
- Flutter `flutter-candidate` / `a58ca5ebc73605df48c36c0fa12ab03628563e98`。远端 `upstream=https://github.com/LollipopKit/flutter_server_box.git`。主工作树干净，递归 11 个引用、10 个初始化且工作树干净，`fl_build` 保持未初始化。
- 前后保护快照比对覆盖路径、权限模式、改动文件的内容摘要、状态、索引、staged/unstaged 差异、分支、HEAD、远端与子模块状态。历史固定源通过只读 Git 导出。
- 原项目在首次推送前的两份保护快照 SHA-256 均为 `0600ee275e24001383803349fe0b083d69e18da54ac5ebbd14b050e2fde9019c`。

## 历史源码与构建证据

- 独立 Git 对象检查和 dartssh2 源码校验覆盖 91 个固定文件。源码快照曾对同一提交组装两次，检查归档 SHA-256 与全部 169 个清单条目。发布用对应源码另行组装并绑定最终 APK。
- GitHub 第一次推送的工作流未创建 job。修复 GitHub Actions 上下文后，源码检查通过。首次完整运行取得 Pub 图，并发现 Dart 语法、终端 UTF-8 流类型和 Gradle 初始 ABI 锁不一致。[首轮远端日志](https://github.com/koajsj/PocketOps/actions/runs/48479304570)。
- 后续运行采用 xterm 已使用的 Material UI 1.13.0，锁定版本和归档摘要同远端解析报告。Dart 分析通过，格式补丁从远端回填。Maven 解析和 ABI 锁已对齐，修复了 Kotlin 生命周期通道与 FlutterActivity 同名成员的编译冲突。两跳 SSH 四种拒绝场景已测得被阻断跳的凭据读取请求和服务端认证请求均为零。错误密码重复请求和回放检查失败已纳入下一次远端复核。[后续远端日志](https://github.com/koajsj/PocketOps/actions/runs/48480524318)。
- 这些运行的凭据统计来自生产 Dart 注入边界及真实 OpenSSH 服务端计数。Android 原生 Keystore、模拟器与物理设备须报告其各自的执行证据。
- `dd2b3b4` 的仓库维护者草稿包含临时签名的 Release APK。该 APK 通过合并 Manifest、签名、`arm64-v8a` / `x86_64` 和 16 KiB 对齐检查，并在 16 KiB x86_64 模拟器完成安装和启动。公开分发仍受上述合规门槛约束。 [托管构建与验收](https://github.com/koajsj/PocketOps/actions/runs/48484984045)
- 同一源码的另一轮 Debug 运行在安装和 Activity 启动之后失败。旧报告未记录进程查询状态或退出原因。当时的冒烟脚本随后分别保留进程查询结果、崩溃缓冲以及进程缺失时的系统退出历史。 [原失败日志](https://github.com/koajsj/PocketOps/actions/runs/48484965196)
- `384c10f` 的 Debug 运行验证了 APK 并成功安装。系统退出历史记录了 `LOW_MEMORY`，PocketOps 被 Android 低内存终止器结束，记录的 RSS 为 403 MB。后续修订将模拟器 RAM 固定为 4096 MB，并在启动前停止构建用 Gradle daemon。报告保留启动前后的可用内存与系统事件，低内存退出继续判失败。 [含退出历史的 CI 运行](https://github.com/koajsj/PocketOps/actions/runs/48486434231)

- `cf25a29` 的 Debug 分支 APK 在 16 KiB 模拟器完成安装与冷启动。该次工作流只因 Dart 格式失败，已按 runner 产出的差异修正。 [首轮审查后的托管运行](https://github.com/koajsj/PocketOps/actions/runs/48490734994)
- `e669b76` 的源码、Dart 分析、格式及 11 项隔离 SSH 验证通过。Android 通过构建、APK 静态核验和安装，但 `am start -W` 在 10.454 秒后返回系统等待超时。启动前可用内存约 2.5 GB，旧脚本提前结束，崩溃、退出原因和后续首帧均缺少证据。 [第二轮托管运行](https://github.com/koajsj/PocketOps/actions/runs/48491199514)
- 后续历史运行的冒烟脚本保留同一次启动的系统首帧事件，核对启动后的 PID 和前台 Activity。遇启动等待超时时继续有界观察，失败时收集退出历史与日志。 [AOSP 首帧事件](https://android.googlesource.com/platform/frameworks/base/+/refs/heads/main/services/core/java/com/android/server/wm/ActivityMetricsLogger.java)

## 历史托管证据

- `1066aec` 的 Release 演练生成并核验了临时签名的 AOT APK，API 36 的 16 KiB 模拟器首帧为 2.570 秒，进程保持存活。后续设备授权检查超时，完整设备验收失败。APK SHA-256 为 `ce670330219a8d2726113a0f577a9e17529166915a279b951d7127245ed9deac`，演练只保留审查材料。 [Release 演练](https://github.com/koajsj/PocketOps/actions/runs/48502988035)
- 同一演练取得 65 个 APK ZIP 文件、4 个原生库、34 个 Pub 运行时可达依赖、48 个 Maven 解析组件和 108 个 Flutter 通知标签的证据。引擎、Dart、Skia、ICU、BoringSSL 和字体的固定来源已观察。仍缺完整的 91 个组件审查记录，当前 CycloneDX 的闭包状态为 incomplete。 [依赖和许可](LICENSE_COMPLIANCE.md)
- `47bef3a` 的托管 Dart 分析及 12 项隔离 SSH 检查通过。源码格式差异由 runner 生成，本地应用该差异后由后续提交复核。 [分支 CI](https://github.com/koajsj/PocketOps/actions/runs/48504174882)
- `3246376` 的 Android 首次构建遇到 Maven Central 429，重跑完成构建、安装与冷启动。报告记录 Settings 已接收凭据确认请求，脚本仍未识别系统弹层。 [重跑报告](https://github.com/koajsj/PocketOps/actions/runs/48506472664/attempts/2)
- `8882d35` 的源码、Dart 分析和格式、12 项隔离 SSH 检查均通过。Debug APK 完成签名、两 ABI、16 KiB 检查及模拟器冷启动，首帧 6.311 秒。CI 已识别 API 36 的 SystemUI 凭据弹层，首次凭据保存的成功提示仍未出现，完整设备验收失败。APK SHA-256 为 `a916ac75d7557dffe92f152b9d4d7610d2b8ae6abe8a4d557a7e2171b93f207c`。 [分支报告](https://github.com/koajsj/PocketOps/actions/runs/48508771229)
- `486f980` 的前两次 Android 任务在解析 Kotlin 插件 BOM 时收到 Maven Central HTTP 429。第三次成功构建并通过 Debug APK 核验，API 36 的 16 KiB 模拟器首帧 9.859 秒。实际 SystemUI PIN 输入框获得焦点后，首次加密保存、密文行与应用 UID、Keystore 别名归属、未知主机零认证和取消授权均通过。进程重启后的 Android 授权返回成功，但「打开终端」未出现。该次报告缺少重启后的解密结果和 SSH 计数，完整验收仍失败。APK SHA-256 为 `5586613e02fbfb90af6df39feaacef5685a324a1758a90466f34965d33da9d91`。 [第三次运行](https://github.com/koajsj/PocketOps/actions/runs/48510648267/attempts/3)
- `cb2584b` 的源码、Dart 和 12 项隔离 SSH 检查通过。Debug APK 在 API 36 的 16 KiB 模拟器完成安装，`am start -W` 等待超时后观察到同一次启动首帧 17.561 秒，进程和前台 Activity 均存在。重启后 Android 返回 `prompt-approved` 和 `decrypt-succeeded`，OpenSSH 密码请求与接受数均为 0。Flutter 引擎交给 MethodChannel 的只读回包在旧路径被调用方原地清零，异常发生在发送密码之前。凭据桥现返回可由调用方清零的独立缓冲。 [Android 运行报告](https://github.com/koajsj/PocketOps/actions/runs/48516957825) · [固定 Flutter 引擎实现](https://github.com/flutter/flutter/blob/4d35714800b9266b6693a58e1225ecd7e9e45ed7/engine/src/flutter/lib/ui/window/platform_message_response_dart.cc)

- `ac185dc` 的分支和 Release 演练均验证 API 36 的 SystemUI PIN 焦点、加密存储、Keystore 别名归属、取消授权及新进程回读。OpenSSH 两轮都收到三次用户认证请求，恰有一次密码请求与成功。Debug 首帧 7.182 秒，Release AOT 首帧 2.064 秒。两轮在终端草稿粘贴处失败。原报告只记录预期反馈缺失，因此无法区分复制失败、读取失败与草稿状态已改变。 [分支 CI](https://github.com/koajsj/PocketOps/actions/runs/48519264225) · [Release 演练](https://github.com/koajsj/PocketOps/actions/runs/48519282324)
- 同一 Release 演练将 108 个标签及 1,708 组标签与正文摘要完整对上了实际 SDK、Pub 许可输入。实际 APK 含 65 个 ZIP 条目，许可审阅范围为 91 个组件。RapidJSON 固定归档在该轮未取得，最终来源、许可处置和完整对应源码仍有缺口。APK SHA-256 为 `7d515bc1d8cba589bdc35a8bfa3dadf91554a303d58937637fe00a727a863791`。 [许可取证](LICENSE_COMPLIANCE.md)
- `deeffbf` 的源码、Dart 分析和隔离 SSH 通过。Dart 格式检查生成一处排版差异，Android 按前置失败规则跳过。已应用 runner 生成的差异。 [分支 CI](https://github.com/koajsj/PocketOps/actions/runs/48523403162)

- `5051e38` 的源码、Dart 分析、格式和隔离 SSH 已通过。分支 Android 被后续提交的同组运行取消。 [交接与界面修订](https://github.com/koajsj/PocketOps/commit/5051e3838cb837e82960a1847f6965a5658f9ec0)
- `8ee75b2` 将剪贴板验收的长按位置移入输入文本区域，并在清空源草稿前重新确认输入焦点。分支验证与 Release 演练的源码、Dart 分析、格式及 12 项隔离 SSH 均已通过。截至交接，Debug 和 Release 的完整设备结果及 Release 加密往返结果待运行报告确认。 [分支 CI](https://github.com/koajsj/PocketOps/actions/runs/48524819029) · [Release 演练](https://github.com/koajsj/PocketOps/actions/runs/48524860161)

- Guava 的构建提交 `b62d529` 定义了 `listenablefuture:1.0` 和其 `26.0-android` 父 POM。根 COPYING 的 SHA-256 为 `cfc7749b96f63bd31c3c42b5c471bf756814053e847c10f3eb003417bc523d30`，模块唯一 Java 文件含 Guava Authors（2007）及 Apache-2.0 声明，文件 SHA-256 为 `25e03c1f9be77fe9e7d324c80acca5579f3d3c318dfd04dc7cb6b94f7bf91808`。Maven 源 JAR 的唯一 Java 文件已与该提交逐字节匹配，最终分发处置待审核。 [模块 POM](https://github.com/google/guava/blob/b62d52926b904a8def90fd427acad53d79fa0e9f/futures/listenablefuture1/pom.xml) · [根 COPYING](https://github.com/google/guava/blob/b62d52926b904a8def90fd427acad53d79fa0e9f/COPYING) · [源码版权声明](https://github.com/google/guava/blob/b62d52926b904a8def90fd427acad53d79fa0e9f/futures/listenablefuture1/src/com/google/common/util/concurrent/ListenableFuture.java)

- 补齐四个 1.0.0 AndroidX 源 JAR 的固定来源。`customview` 4/4、`interpolator` 4/4、`loader` 6/6、`viewpager` 4/4 个 Java 文件逐字节匹配 AOSP `96237d5`，文件头均含 The Android Open Source Project（2018）和 Apache-2.0。四个源 JAR 的摘要与托管证据一致。连同 Guava，43/43 项都已找到固定版本上游根许可。其余 38 项的逐文件等价和适用通知、程序裁剪后的实际分发处置还需审核。 [逐项 Maven 证据](maven-source-license-evidence.tsv) · [AOSP 根许可](https://android.googlesource.com/platform/frameworks/support/+/96237d5a9aabb984d35a07fb2d17f4f01cb905c7/LICENSE.txt)

## 本地许可与对应源码复核

- **Material Icons**。历史 APK 内的 Flutter OTF 使用 CC BY 4.0，固定归档未提供原始生成输入。本轮改用 Google 公开仓库提交 `10ecc14790612ca8fd164e3f4ffe9c16fc50d5b7` 的 Apache-2.0 SVG。仓库保留矢量原稿、逐文件摘要、转换脚本及上游许可原文。应用许可证页显示新许可。APK 核验拒绝旧字体，现有页面和控件的设备显示仍待 GitHub 验收。 [旧字体维护说明](https://github.com/flutter/flutter/blob/ae9b586f34a8443573f82ef57c3bf914a908cbf7/docs/libraries/material/Updating-Material-Design-Fonts-%26-Icons.md) · [矢量源清单](../../pocketops/third_party/material_icons/sources.json) · [Apache-2.0 原文](../../pocketops/assets/legal/material-icons-svg.APACHE-2.0.txt)
- **RapidJSON**。取到固定 Gitiles 源码 tar.gz，其下载摘要为 `3083ef19a3d65a812fdd1d87b2316cb8f238debecbe184d2e5ea7bd3f336dff7`，经 218 个条目归一的源树摘要为 `a2d8d5122fc9d773a8995ce3c82f46ea4b6dc8f382d9580fb1e8e639014edd58`。历史 APK 的 3 份正文已全部定位到该树的 `LICENSE`、`include/rapidjson/schema.h` 和 `include/rapidjson/msinttypes/{inttypes,stdint}.h`。后两份匹配去掉 C++ 行注释前缀，保留正文。msinttypes 是通知来源，相关头文件明确仅适用 MSVC。Android 引擎依赖 RapidJSON，分发清单已要求该组件的对应源码。 [固定源归档](https://flutter.googlesource.com/third_party/rapidjson/+archive/47253cab97e9cfe99dbd6b90836fc11589d7d802.tar.gz) · [固定引擎的运行时依赖定义](https://github.com/flutter/flutter/blob/4d35714800b9266b6693a58e1225ecd7e9e45ed7/engine/src/flutter/runtime/BUILD.gn)
- **Maven**。重新从各上游仓库取得 43/43 个源 JAR，均与托管报告的 SHA-256 一致。按 Java、Kotlin 源码文件前导注释计，1,520 个文件中 1,510 个匹配 Apache 2.0 语句。台账逐项列出其余 10 个文件以及含额外归属的 Kotlin 文件。源 JAR 的头部扫描不代表最终 APK 内逐类处置或与上游 Git 树的逐文件等价。两份元数据节点的 POM 也按实际 APK 报告比对了 SHA-256。 [Maven 台账](maven-source-license-evidence.tsv)
- **Kotlin 标准库 2.4.10**。已将 GWT 的 Apache-2.0 和 ThreeTenBP 的 BSD-3-Clause 原文纳入源树，发布审阅必须保留。对应 Kotlin 源 JAR 的 `AbstractList.kt`、`AbstractMap.kt` 和 `Instant.kt` 可直接对到上游归属。历史 DEX 类名核对没有命中这三个名称，按保守范围保留两份通知。 [固定版权索引](https://github.com/JetBrains/kotlin/blob/5687445832cd835b4509b9fbc264cdf1a8201093/license/README.md) · [GWT 原文](notices/kotlin-stdlib-2.4.10-gwt.APACHE-2.0.txt) · [ThreeTenBP 原文](notices/kotlin-stdlib-2.4.10-threetenbp.BSD-3-Clause.txt)

`ac185dc` 的临时签名 Release 曾记录 108 个通知标签、1,708 组标签与正文摘要、65 个 ZIP 条目和 91 条组件记录。现有生成器可单列已核实的许可、查到的 Android 引擎依赖和 APK 路径。正式审阅需用实际签名变体产生的新报告。该轮的聚合通知和 Maven 例外已有逐项来源记录。最终 APK 的字节、组件分发处置和对应源码仍须核对。 [发布流水线](SOURCE_BUNDLE.md)

## 历史 Beta 预检

历史预检针对 `8ee75b24ac76ea2c5b04f4e85892b08e32c0ba36`。该提交的分支 Android 和临时签名 Release 演练均未通过设备验收。演练报告 ZIP 的 SHA-256 `0ba14fffaeaf62f8b86399c1ead3d7e646447e4232402de50f9e04fe6dc795b8` 与 GitHub 的工件摘要一致。 [分支 CI](https://github.com/koajsj/PocketOps/actions/runs/48524819029) · [Release 演练](https://github.com/koajsj/PocketOps/actions/runs/48524860161)

| 门槛 | 状态 | `8ee75b2` 历史证据与当前缺口 |
|---|---|---|
| 正式签名 APK | BLOCKED | 临时签名 Release AOT 的包 ID `dev.pocketops.candidate`、版本 `0.1.0-beta.1`（代码 1）、API 28 起、`arm64-v8a` 与 `x86_64`、16 KiB ELF 和 ZIP 对齐均有历史报告。该 APK 摘要 `9a0c84bfd180d5cdac4ad0064ac5b1cd42855f0f4232f5a7e8943c1b01dd01ff`，临时证书摘要 `8ec2bdf12387be79b1798f7d363a4b0a5cc83a0d869da99c0f5111a2f3c90f2e`。公开 Beta 需要正式签名。 |
| 同提交设备验收 | BLOCKED | Release 首帧 1.755 秒，Keystore 重启读取、合成 SSH 认证、终端草稿粘贴和 PTY 字节已观察。失败时应用在前台，`credentialImeShown=true` 且「服务器」不可见。当前提交的设备行为需人工复核。物理设备 Keystore 与中文选字均为 `NOT_RUN`。 |
| Flutter 聚合许可 | 历史来源 1,708/1,708 | 108 个标签。1,655 组有固定源码文本证据，37 组对到包内或框架许可，16 组有固定上游归属记录。ICU 480/480。Fuchsia 15 组对到 Flutter 固定 SDK 许可快照和原始来源记录，保留在许可清单中，独立审核仍须确认实际 Android 分发范围。 [逐正文证据](flutter-notice-source-evidence.tsv) |
| Material Icons | 源码已替换 · 设备验收 NOT_RUN | 使用固定 Apache-2.0 SVG，保留默认和选中样式、下拉箭头、菜单与返回按钮。发布审查核对 SVG、生成的 Dart 路径、APK 许可、SBOM 及对应源码。 [源清单](../../pocketops/third_party/material_icons/sources.json) |
| CycloneDX 与对应源码 | BLOCKED | 历史候选报告含 91 项组件记录，其中 Pub 图 40 项、运行时可达 34 项，Maven 解析 48 项，原生文件 4 项。对应源码、正式 SBOM、验证报告和校验值须与实际正式签名 APK 对账。目前三份正式审阅输入仍缺失。 |
| 独立审批与正式签名 | BLOCKED | 上次 GitHub 环境核对记录为空。维护者须配置两个受保护环境、禁止自审，提供正式签名材料和交接机密，并由独立审核人在输入与同 SHA CI 齐备后批准精确提交。 [环境设置](https://github.com/koajsj/PocketOps/settings/environments) |

## 当前发布门槛

`main` 的最终审阅 SHA 须在 Gradle 严格校验下完成 Release 构建及 APK 静态核验，并提供同一 APK 的人工安全证据、完整 SBOM、逐组件通知和对应源码。公开分发还要求维护者正式签名与独立审批。缺少 Maven 摘要基线时，私有候选的校验收据标为 `NOT_RUN`，公开发布保持阻断。 [配置和审阅说明](SOURCE_BUNDLE.md) · [手工验收](acceptance-matrix.md)

2026-12-11 的离线交叉复核补齐了发布入口上下文、证书和签名后载荷绑定，收紧了 Gradle 严格启动条件及 Expat 的 ABI 工件来源对账。公开 Beta 仍为 **BLOCKED**。48 个 runtime 坐标完整摘要、包含构建插件的解析范围、Expat 双 ABI 链接及输入可达性、8 份固定 Maven 原文和同一签名 APK 的 SBOM 与对应源码仍须另行授权后在托管 runner 核验。真机验收和独立批准尚待真实证据。 [交叉复核](security-hardening.md#2026-12-11-交叉复核) · [Expat](expat-evidence.md) · [许可](LICENSE_COMPLIANCE.md)
