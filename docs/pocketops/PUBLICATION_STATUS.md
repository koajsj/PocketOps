# 公开发布状态

**BLOCKED · 2026-12-10。独立源码已推送到公开分支。APK 的分发、标签和预发行版受下列门槛约束。**

| 门槛 | 状态 | 实际证据及缺口 |
|---|---|---|
| 单一发布路线 | CLEARED | 发布分支为 GitHub `main`，保留 Flutter 独立根 `d98b1d837555ed204fd88c1fb03af5783870a470`。详见 [上游归属](UPSTREAM_PROVENANCE.md) |
| 历史 ELF Git 排除 | CLEARED / EXCLUDED | 以 Git blob ID、SHA-256 和源码清单对账。准确的二进制对应源仍待取证，真实 APK 路径和 ELF 待远端核验。详见 [ELF 报告](BINARY_PROVENANCE.md) |
| 历史 48 项 | EXCLUDED | 48 条逐项排除。未知的上游权利记录仍为 NEEDS_EVIDENCE。详见 [许可矩阵](legacy-license-dispositions.csv) |
| Android 声明范围 | PARTIAL | 原有安全和主要产品调用链的源码保留。当前是 Flutter + Dart SSH + Kotlin 平台桥。Pub 与 Maven 运行时已用 GitHub 托管解析结果锁定。与最终 APK 对应的完整 Android 许可闭包仍需复核。详见 [Android 闭包](ANDROID_DEPENDENCY_CLOSURE.md) |
| Rust / FRB | EXCLUDED | Android 功能沿 Flutter/Dart SSH 与 Kotlin 平台桥实现。生产入口与构建声明没有 Rust/FRB 调用链。 |
| 第三方许可与对应源码 | PARTIAL / BLOCKED | 本地固定许可、原文和归属已提供，dartssh2 已逐文件嵌入。缺实际解析的完整第三方来源、审核通知、SBOM 与对应源码记录。详见 [许可](LICENSE_COMPLIANCE.md) |
| 远端工作流 | PARTIAL | 已有源码、Dart、隔离 SSH、Android 安装与冷启动证据。完整设备验收和公开制品资格见本页最新运行记录。 [远端流程](SOURCE_BUNDLE.md) |

## 原项目保护

- 本机原 Kotlin `main` / `2a45fd5eddf2a5681bce4a7b6e873295073b7d95`。迁移前记录了 32 个已跟踪未暂存修改、14 个未跟踪文件，暂存为空。该工作树和原提交仍在本机，GitHub `main` 用于 Flutter 发布。
- Flutter `flutter-candidate` / `a58ca5ebc73605df48c36c0fa12ab03628563e98`。远端 `upstream=https://github.com/LollipopKit/flutter_server_box.git`。主工作树干净，递归 11 个引用、10 个初始化且工作树干净，`fl_build` 保持未初始化。
- 前后保护快照比对覆盖路径、权限模式、改动文件的内容摘要、状态、索引、staged/unstaged 差异、分支、HEAD、远端与子模块状态。历史固定源通过只读 Git 导出。
- 原项目在首次推送前的两份保护快照 SHA-256 均为 `0600ee275e24001383803349fe0b083d69e18da54ac5ebbd14b050e2fde9019c`。

## 已取得的证据

- 独立 Git 对象检查和 dartssh2 源码校验覆盖 91 个固定文件。源码快照曾对同一提交组装两次，检查归档 SHA-256 与全部 169 个清单条目。发布用对应源码另行组装并绑定最终 APK。
- GitHub 第一次推送的工作流未创建 job。修复 GitHub Actions 上下文后，源码检查通过。首次完整运行取得 Pub 图，并发现 Dart 语法、终端 UTF-8 流类型和 Gradle 初始 ABI 锁不一致。[首轮远端日志](https://github.com/koajsj/PocketOps/actions/runs/48479304570)。
- 后续运行采用 xterm 已使用的 Material UI 1.13.0，锁定版本和归档摘要同远端解析报告。Dart 分析通过，格式补丁从远端回填。Maven 解析和 ABI 锁已对齐，修复了 Kotlin 生命周期通道与 FlutterActivity 同名成员的编译冲突。两跳 SSH 四种拒绝场景已测得被阻断跳的凭据读取请求和服务端认证请求均为零。错误密码重复请求和回放检查失败已纳入下一次远端复核。[后续远端日志](https://github.com/koajsj/PocketOps/actions/runs/48480524318)。
- 这些运行的凭据统计来自生产 Dart 注入边界及真实 OpenSSH 服务端计数。Android 原生 Keystore、模拟器与物理设备须报告其各自的执行证据。
- `dd2b3b4` 的仓库维护者草稿包含临时签名的 Release APK。该 APK 通过合并 Manifest、签名、`arm64-v8a` / `x86_64` 和 16 KiB 对齐检查，并在 16 KiB x86_64 模拟器完成安装和启动。公开分发仍受上述合规门槛约束。 [托管构建与验收](https://github.com/koajsj/PocketOps/actions/runs/48484984045)
- 同一源码的另一轮 Debug 运行在安装和 Activity 启动之后失败。旧报告未记录进程查询状态或退出原因。冒烟脚本现在分别保留进程查询结果、崩溃缓冲以及进程缺失时的系统退出历史。 [原失败日志](https://github.com/koajsj/PocketOps/actions/runs/48484965196)
- `384c10f` 的 Debug 运行验证了 APK 并成功安装。系统退出历史记录了 `LOW_MEMORY`，PocketOps 被 Android 低内存终止器结束，记录的 RSS 为 403 MB。后续修订将模拟器 RAM 固定为 4096 MB，并在启动前停止构建用 Gradle daemon。报告保留启动前后的可用内存与系统事件，低内存退出继续判失败。 [含退出历史的 CI 运行](https://github.com/koajsj/PocketOps/actions/runs/48486434231)

- `cf25a29` 的 Debug 分支 APK 在 16 KiB 模拟器完成安装与冷启动。该次工作流只因 Dart 格式失败，已按 runner 产出的差异修正。 [首轮审查后的托管运行](https://github.com/koajsj/PocketOps/actions/runs/48490734994)
- `e669b76` 的源码、Dart 分析、格式及 11 项隔离 SSH 验证通过。Android 通过构建、APK 静态核验和安装，但 `am start -W` 在 10.454 秒后返回系统等待超时。启动前可用内存约 2.5 GB，旧脚本提前结束，崩溃、退出原因和后续首帧均缺少证据。 [第二轮托管运行](https://github.com/koajsj/PocketOps/actions/runs/48491199514)
- 冒烟现保留同一次启动的系统首帧事件，核对启动后的 PID 和前台 Activity。遇启动等待超时时继续有界观察，失败时收集退出历史与日志。 [AOSP 首帧事件](https://android.googlesource.com/platform/frameworks/base/+/refs/heads/main/services/core/java/com/android/server/wm/ActivityMetricsLogger.java)

## 本轮托管证据

- `1066aec` 的 Release 演练生成并核验了临时签名的 AOT APK，API 36 的 16 KiB 模拟器首帧为 2.570 秒，进程保持存活。后续设备授权检查超时，完整设备验收失败。APK SHA-256 为 `ce670330219a8d2726113a0f577a9e17529166915a279b951d7127245ed9deac`，演练只保留审查材料。 [Release 演练](https://github.com/koajsj/PocketOps/actions/runs/48502988035)
- 同一演练取得 65 个 APK ZIP 文件、4 个原生库、34 个 Pub 运行时可达依赖、48 个 Maven 解析组件和 108 个 Flutter 通知标签的证据。引擎、Dart、Skia、ICU、BoringSSL 和字体的固定来源已观察。仍缺完整的 91 个组件审查记录，当前 CycloneDX 的闭包状态为 incomplete。 [依赖和许可](LICENSE_COMPLIANCE.md)
- `47bef3a` 的托管 Dart 分析及 12 项隔离 SSH 检查通过。源码格式差异由 runner 生成，本地应用该差异后由后续提交复核。 [分支 CI](https://github.com/koajsj/PocketOps/actions/runs/48504174882)
- `3246376` 的 Android 首次构建遇到 Maven Central 429，重跑完成构建、安装与冷启动。报告记录 Settings 已接收凭据确认请求，脚本仍未识别系统弹层。 [重跑报告](https://github.com/koajsj/PocketOps/actions/runs/48506472664/attempts/2)
- `8882d35` 的源码、Dart 分析和格式、12 项隔离 SSH 检查均通过。Debug APK 完成签名、两 ABI、16 KiB 检查及模拟器冷启动，首帧 6.311 秒。CI 已识别 API 36 的 SystemUI 凭据弹层，首次凭据保存的成功提示仍未出现，完整设备验收失败。APK SHA-256 为 `a916ac75d7557dffe92f152b9d4d7610d2b8ae6abe8a4d557a7e2171b93f207c`。 [分支报告](https://github.com/koajsj/PocketOps/actions/runs/48508771229)
- `486f980` 的前两次 Android 任务在解析 Kotlin 插件 BOM 时收到 Maven Central HTTP 429。第三次成功构建并通过 Debug APK 核验，API 36 的 16 KiB 模拟器首帧 9.859 秒。实际 SystemUI PIN 输入框获得焦点后，首次加密保存、密文行与应用 UID、Keystore 别名归属、未知主机零认证和取消授权均通过。进程重启后的 Android 授权返回成功，但「打开终端」未出现。该次报告缺少重启后的解密结果和 SSH 计数，完整验收仍失败。APK SHA-256 为 `5586613e02fbfb90af6df39feaacef5685a324a1758a90466f34965d33da9d91`。 [第三次运行](https://github.com/koajsj/PocketOps/actions/runs/48510648267/attempts/3)
- `cb2584b` 的源码、Dart 和 12 项隔离 SSH 检查通过。Debug APK 在 API 36 的 16 KiB 模拟器完成安装，`am start -W` 等待超时后观察到同一次启动首帧 17.561 秒，进程和前台 Activity 均存在。重启后 Android 返回 `prompt-approved` 和 `decrypt-succeeded`，OpenSSH 密码请求与接受数均为 0。Flutter 引擎交给 MethodChannel 的只读回包在旧路径被调用方原地清零，异常发生在发送密码之前。凭据桥现返回可由调用方清零的独立缓冲。 [Android 运行报告](https://github.com/koajsj/PocketOps/actions/runs/48516957825) · [固定 Flutter 引擎实现](https://github.com/flutter/flutter/blob/4d35714800b9266b6693a58e1225ecd7e9e45ed7/engine/src/flutter/lib/ui/window/platform_message_response_dart.cc)

## 发布门槛

- 最近完成的界面迭代经过 GitHub 托管检查。提交 `9e2c1bf` 的源码、Dart 分析和格式、11 项隔离 SSH 验收以及 Debug APK 的安装与冷启动通过。该次模拟器记录首帧 7.412 秒，APK SHA-256 为 `22b7e4f57c07c29bdff0a247b47118b8a792d9f1a0290607a5f06b2f61575f4e`。 [运行与报告](https://github.com/koajsj/PocketOps/actions/runs/48499305017)
- 维护者可在 `main` 手动勾选 `beta_rehearsal`。该流程生成与 Beta 使用同一版本规则的 Release AOT 包，以临时 Android Debug 证书签名，核对签名、合并 Manifest、ELF 和实际 APK 的许可输入，并保留逐项审查材料。报告中的缺口必须逐项处理。
- 正式标签要求准确提交已通过分支 CI，审核人批准同一 SHA，Release 的许可和对应源码可复核。最终发布 job 检查标签、制品交接、所有 Release 资产的字节数与 SHA-256。物理设备结果单独列于[验收矩阵](acceptance-matrix.md)。
- 2026-12-10 通过 GitHub 环境 API 核对，仓库尚无签名和公开发布环境。管理员需在许可、对应源码与设备验收完成后配置环境审核人及精确提交批准。 [仓库部署环境设置](https://github.com/koajsj/PocketOps/settings/environments)
