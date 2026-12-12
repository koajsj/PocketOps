# 候选 Android 架构

| 层 | 候选职责 |
|---|---|
| 组合和导航 | [main.dart](../../pocketops/lib/main.dart) 启动中文 Material 应用。[CandidateHome](../../pocketops/lib/ui/candidate_home.dart) 持有唯一的连接工作区和配置，向 [WorkspaceShell](../../pocketops/lib/ui/workspace_shell.dart) 传递选中页、连接标识和操作回调。只有用户打开终端或文件页时才建立相应通道。见[界面清单](frontend.md)。 |
| 本地配置 | [ProfileStore](../../pocketops/lib/profiles/profile_store.dart) 管理最多 200 条档案与逐端点信任。Android `AtomicFile` 在 `noBackupFilesDir` 保存 v1 状态和待清理的已移除档案 ID。提交无法确认时须重读。配置合并时一并撤销导入端点的旧信任。跳板顺序按目标保存在本机，SAF 只导出便携 v1 允许字段。当前选中的目标和界面显示的上次连接时间只在工作区内存中保留。 |
| SSH | [SshWorkspace](../../pocketops/lib/ssh/workspace.dart) 管理每跳确切端点、鉴权及连接代际。PTY、SFTP 和结构化 exec 使用独立有界租约。子通道关闭超时，或 OPEN/通道请求失败后库未提供可确认回收的句柄时，使整条连接失效。通道 OPEN 明确被拒且未创建通道时保留其他通道。断链沿路由逆序回收。 |
| 终端 | [TerminalPage](../../pocketops/lib/terminal/terminal_page.dart) 使用 ServerBox 同一版 xterm_plus，以及固定 dartssh2 的远端 PTY API。三个标签各有 emulator、PTY、输入队列、焦点、滚动和中文草稿。 |
| 文件 | [SFTP 能力](../../pocketops/lib/ssh/read_only_sftp.dart) 只暴露目录与读取。应用服务做文件身份复核、限额及取消，Android 负责选择文档树、私有暂存和本地回读。 |
| 助手 | [助手页面](../../pocketops/lib/commands/command_assistant_page.dart) 持有草稿和显示状态。工作区负责一次性审批、执行和 Bash 查询。历史仅限模板 ID 和时间。 |
| 服务器管理 | [固定查询](../../pocketops/lib/ssh/management_probe.dart) 在已验证连接复用有界 exec。用户显式刷新后才提交。管理页按当前连接存放缓存、时间和最近 24 条系统样本。页面拆除或断线后这些值失效，不写入本地文件。 |
| Android | [MainActivity](../../pocketops/android/app/src/main/kotlin/dev/pocketops/candidate/MainActivity.kt) 连接设备锁、配置导入、SAF 下载、历史和前后台事件。锁屏和离开应用会撤销 SSH 工作区。系统设备授权与文件选择器有各自的短时窗口。 |
| Rust/FRB | 上游 Cargo 工作区、通用 hook 和 FRB 源码的引用见 [Android 依赖闭包](ANDROID_DEPENDENCY_CLOSURE.md)。首条 SSH 路径使用已有 Dart 协议和 Android 原生机制，候选依赖闭包不接入 Rust hook 或生成器。后续为有具体收益的解析组件单独审核许可、平台数据边界与 ABI，再引入 FRB。 |

基线的 `lib/main.dart` 仍负责上游 Riverpod、FlLib/SQLite、Agent、其他平台插件及 Rust runtime。候选的 `pocketops/pubspec.yaml` 和 `pocketops/android/` 独立，启动过程不导入基线入口。独立发布树仅导出当前入口的依赖范围，上游路径通过固定提交文档归属。AI/MCP、Sentry、后台监控、安全写入和上游提前打开凭据的 SSH 入口均不在候选依赖路径中。

每个终端最多 2,000 行滚动与 64 KiB 等待发送的数据。文件与 exec 分别限一个会话，固定管理查询与批准命令共用 exec 槽，补全另占一个固定用途槽。批准命令超出 32 KiB 时回报结果未知。管理查询显示已收到的完整行并明确标记截断。Android 旋转走配置变化声明，因进程销毁失效的连接、终端、审批和文件任务没有恢复路径。

## 远端构建边界

[Android workflow](../../.github/workflows/pocketops-android.yml) 只从候选目录解析与编译。Flutter APK 构建没有 Rust、FRB 或上游根 pubspec 输入。本仓库使用 [独立发布历史](UPSTREAM_PROVENANCE.md)。对应源码和远端验证见 [发布流程](SOURCE_BUNDLE.md)。
