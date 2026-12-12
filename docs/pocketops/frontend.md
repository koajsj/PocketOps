# Flutter 工作区界面与交互

本页记录 Android 发布树的源码设计和静态审查范围。界面重构以 `f377292` 为基线，后续静态复核以 `main` 的 `9a901e6` 为基线。所有条目均为 **NOT_RUNTIME_VERIFIED**，没有构建、截图、帧耗时或设备验收结论。

## 界面清单

按用户可进入的完整界面计数。5 个主目的地、1 个全页文件预览、13 个应用弹窗或底部面板、2 个框架提供的页面，共 21 项。新增和编辑共用一个表单。页内筛选、状态、菜单、图表、详情和不同认证方式归入所属界面。Android 锁屏授权、文件选择器和输入法属于系统界面，仅审查调用边界。

| # | 界面 | 状态 | 操作与边界 |
|---|---|---|---|
| 1 | [服务器](../../pocketops/lib/ui/server_directory.dart) | REFACTORED | 分组、搜索、空列表、当前选择和[逐跳连接路径](../../pocketops/lib/ui/connection_path.dart)。选中、待核对、认证中、失败与连接成功分别显示。 |
| 2 | [终端](../../pocketops/lib/terminal/terminal_page.dart) | REFACTORED | 最多三个 PTY。常规标签和小窗口会话菜单共用现有会话。中文草稿、复制、粘贴、按键与滚动操作见[工具栏](../../pocketops/lib/terminal/terminal_controls.dart)。 |
| 3 | [文件](../../pocketops/lib/files/file_browser_page.dart) | REFACTORED | 横向路径、隐藏项、排序、目录截断、重试。选择保存位置、传输、保存并回读、取消及结果未知各自反馈。 |
| 4 | [助手](../../pocketops/lib/commands/command_assistant_page.dart) | REFACTORED | [模板目录](../../pocketops/lib/commands/command_catalog_view.dart)含 38 个模板、11 项常见任务、分类、收藏与最近使用。离线补词和显式 Bash 查询只更新草稿。 |
| 5 | [管理](../../pocketops/lib/management/management_page.dart) | REFACTORED | 6 组 32 项只读查询。系统与磁盘、网络、进程与服务、软件包、Docker、Podman 共用读取、取消、缓存和过期反馈。 |
| 6 | 文件预览 | IMPROVED | 仅预览符合条件的 UTF-8 文件，区分空文件与不支持。返回时恢复列表位置，目录操作已变化则丢弃旧回调。 |
| 7 | [添加或编辑服务器](../../pocketops/lib/ui/profile_dialogs.dart) | IMPROVED | 分开填写本地标识和 SSH 连接信息，说明更换身份对凭据的影响。 |
| 8 | 录入或更换凭据 | IMPROVED | 显示账号、端点和文件读取、校验、授权阶段。密码与私钥口令遮挡，私钥文本不做预览。 |
| 9 | 主机身份核对 | IMPROVED | 区分首次与换钥，显示端点、算法及新旧指纹。修改带外公钥会撤销勾选。保存后仍需显式重拨。 |
| 10 | [更换连接身份](../../pocketops/lib/ui/candidate_home.dart) | IMPROVED | 对照新旧身份并提示原凭据清理。 |
| 11 | 移除服务器和凭据 | IMPROVED | 标识具体移除对象，说明端点信任保留。 |
| 12 | 清理未使用的主机信任 | IMPROVED | 提示数量和再次核对要求，单独确认。 |
| 13 | 脱敏诊断 | IMPROVED | 只预览允许字段，提示剪贴板风险，用户决定是否复制。 |
| 14 | [选择跳板](../../pocketops/lib/ui/profile_sheets.dart) | IMPROVED | 标出目标和次序，排除重复端点，最多四台跳板。 |
| 15 | 合并预览 | IMPROVED | 标出重复、超出 200 项、共享端点信任失效。冲突时不能合并。 |
| 16 | 导出预览 | IMPROVED | 提示导出字段和中断风险。保留原生独立文件、回读校验及结果未知提示。 |
| 17 | 服务单元参数 | IMPROVED | 说明允许字符与权限，校验后填入草稿。 |
| 18 | 常见任务向导 | IMPROVED | 先显示目的、命令和权限，再选择是否准备草稿。 |
| 19 | [命令审阅](../../pocketops/lib/commands/command_approval_view.dart) | IMPROVED | 完整端点、账号、路径、原文、风险、影响与倒计时。高风险须额外确认。批准和提交分开。 |
| 20 | [关于](../../pocketops/lib/ui/workspace_shell.dart) | IMPROVED | 工作区选项进入标准关于对话框，保留源码地址与上游归属。 |
| 21 | 许可证 | IMPROVED | 复用关于对话框中的框架入口，沿用[许可登记](../../pocketops/lib/main.dart)及统一主题。只审查项目接入。 |

已审查 21/21，重构 5 个主页面，改进 14 个自有辅助界面和 2 个框架入口。清单内 **NOT_REVIEWED** 为 0。工作区选项和本次连接的磁盘阈值是现有设置入口。监控限手动快照，没有独立设置中心、常驻监控或远端文件写入入口。

本次复核保留原有 21 个入口。添加服务器后明确选中新目标，取消重选私钥保留已读草稿，更换密钥清空关联口令与选填公钥。慢速打开 PTY 时以最新标签选择为准。超限命令显示长度说明。面板和通知的 Material 属性过渡遵守减少动态效果设置。详见[问题台账](audit-findings.tsv)。

## 组件、主题与动效

- **IMPLEMENTED** · [主题](../../pocketops/lib/ui/workspace_theme.dart)用 Material 3 浅色与深色语义色区分背景、内容层、边框、禁用、正常、警告、错误与信息。连接状态同时使用图标和文字。采用系统中文字体，12–32 逻辑像素的文字层级，命令、账号、指纹和原始输出使用等宽字体。间距为 4、8、12、16、24，圆角按菜单、控件、内容、对话框、底部面板分别为 8、12、16、20、24。常用按钮最小尺寸为 48 × 48。
- **REFACTORED** · [共享组件](../../pocketops/lib/ui/workspace_components.dart)沿用并审查 `WorkspacePanel`、`WorkspaceNotice`、`WorkspaceEmptyState` 和 [WorkspaceIcon](../../pocketops/lib/ui/workspace_icon.dart)。新增 `WorkspaceHeading`、`WorkspaceSearch`、`WorkspaceStatus`、`WorkspaceProgress` 和 `WorkspaceReveal`。危险操作统一按钮样式。现有矢量图标常用 20/24，空态使用 32，交互语义放在所属控件。
- **IMPLEMENTED** · 按压与进度 120 ms，局部提示与弹窗 180 ms，面板与主题 220 ms，工作区切换 260 ms。仅移动进入的页面 8 个逻辑像素，进入终端直接切换。状态图标轻微淡入，不保留旧账号或旧审批画面。减少动态效果时关闭自定义位移、淡入、缩放和面板过渡，无确定进度时保留阶段文字。标准关于、许可和系统界面的过渡由框架或平台控制。

## 状态与资源归属

- `CandidateHome` 持有连接和已访问页，`WorkspaceShell` 只展示当前选项与身份。宽度达到 760 且键盘收起时使用侧栏。输入时收起导航，保留工作区在组件树中的位置。Android 返回依次退出文件预览、回到服务器、交还系统。页面动画控制器由 `_WorkspaceDeck` 释放。不可见页禁用焦点和 Flutter 时钟，审批有效期仍按实际经过时间计算。
- 当前目标的上次连接时间只在工作区内存按配置 ID 记录，来自成功创建的已验证连接。删除或更换身份时移除。不得以时间推断信任。逐跳核对、凭据解密和通道回收仍由 [SSH 工作区](../../pocketops/lib/ssh/workspace.dart) 负责。
- 终端输出直接写入各自的模拟器。每个视口隔离绘制，修饰键和草稿按钮单独更新。每个标签保留 2,000 行和最多 64 KiB 待发送数据。异步剪贴板读取复核当前会话、切换次数与草稿版本。粘贴只进草稿，显式发送不附加回车。
- 助手的目录筛选、草稿和审批分别持有状态。倒计时局部刷新，取消或销毁时停止计时。连接失效时撤销旧草稿、候选和批准。30 秒时限与一次性消费仍由[审批逻辑](../../pocketops/lib/ssh/command_approval.dart)执行。结果区区分未提交、结果未知、成功和失败。
- 服务器、文件、模板和快照行按需构建。文件最多加载 1,000 条，预览上限 128 KiB，下载上限 32 MiB。目录投影仅在数据、排序或隐藏项变化时更新。传输字节数单独刷新，只有本地回读校验通过才能显示成功。
- [系统历史](../../pocketops/lib/management/system_history.dart)最多保留 24 份手动样本，序列按读取顺序排列，缺值留空。CPU 与速率需要同一次开机的可比较样本。[结果列表](../../pocketops/lib/management/probe_results.dart)提供筛选、展开原文和受限详情。列表过期后关闭详情查询。空或截断的系统结果不展示旧图表。

## 设计来源与依赖

Taste 离线生成三种布局方向，取宽屏分区、清晰的主次排版和克制的终端界面。BoardUI 用于组件职责、内容层级与语义颜色。UnsloP 用于去掉重复卡片、装饰与冗余文案。Animate 用于入场、按压和减少动态效果。UI UX Pro Max 的 Flutter 指南用于惰性列表、触控、焦点和文字缩放。没有单独使用 Flutter 或无障碍专项技能。仅发现 MCP 工具，未调用 MCP 安装组件。BoardUI 的 React/Tailwind 实现未引入 Flutter。

新增包、字体、图标资产和依赖锁变动均为 0。沿用 [pubspec](../../pocketops/pubspec.yaml) 中的 `material_ui 1.13.0`、`xterm_plus 4.1.0` 和现有 Flutter 动画 API。图标继续使用已固定的 Google Material Icons SVG（Apache-2.0）。第三方声明见[许可清单](LICENSE_COMPLIANCE.md)。

## 验证边界

**STATICALLY_VERIFIED** · 检查本地引用、Dart 分文件关系、图标映射、模板 ID、控制器和计时器释放链路。按主题常量估算，浅色与深色正文对背景分别约 14.63∶1、16.87∶1。五种通知文字对各自 7% 混色底的最低估值分别为 5.94∶1、8.32∶1。此计算不涵盖系统控件、实际字体栅格或主题过渡中间帧。

**PARTIAL / NOT_RUNTIME_VERIFIED** · 仍需单独授权的 Release 流程核对 Dart 分析、格式、工具链与依赖 API。之后按[真机验收矩阵](acceptance-matrix.md)确认窄屏、大字体、TalkBack、深浅主题、减少动态效果、旋转和键盘、三 PTY 输入隔离、快速切页、剪贴板、断线、审批过期、文件中断和低端机帧耗时。没有运行验收或改写发布门槛。
