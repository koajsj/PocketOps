# PocketOps 全项目静态审查

原始静态审查基线为 `main` 的 `8b95bb13ce64cca061201ab2369744ddfa2910c7`，覆盖当时 176 个受跟踪文件。2026-12-10 对照 `7d1a7226c8a38b936a938aefa6e4a10dd0079137` 补齐文件清单。该提交有 189 个受跟踪文件，包括 91 个嵌入 dartssh2 文件、20 个应用 Dart 文件和 23 个 CI 文件。文件级责任、审查深度和证据见 [覆盖矩阵](audit-coverage.tsv)。新增文件按实际阅读范围标记为部分语义审查或清单核对。历史第三方审查主要核对固定文件摘要及应用调用的 SSH、会话与 SFTP 边界。文件台账覆盖 189/189，不代表对每个文件完成同等深度的语义审查，也不代表运行验证。

| 编号 | 优先级 | 缺陷及修复 | 源码证据 |
| --- | --- | --- | --- |
| DATA-01 | P1 | 配置提交后回读失败时标为结果未知，冻结依赖旧内存的写入和连接。重新读取成功后按档案 ID 恢复有效的路线选择。 | [Android 原子配置](../../pocketops/android/app/src/main/kotlin/dev/pocketops/candidate/LocalProfiles.kt) · [ProfileStore](../../pocketops/lib/profiles/profile_store.dart) · [主页](../../pocketops/lib/ui/candidate_home.dart) |
| DATA-02 | P1 | 移除服务器先登记待清理 ID，再删除密文与 Keystore 条目。中断后使用原 ID 幂等重试。凭据旋转换用完整密文回读，分别显示提交未知及旧密钥清理未完成。 | [ProfileStore](../../pocketops/lib/profiles/profile_store.dart) · [CredentialVault](../../pocketops/android/app/src/main/kotlin/dev/pocketops/candidate/CredentialVault.kt) |
| APP-01 | P1 | 已提交命令的结果与实际审批绑定。后续草稿编辑、光标变化不会丢弃结果。助手等历史加载完成后才开放审阅。连接失效时清除其输出并提示核对。 | [命令助手](../../pocketops/lib/commands/command_assistant_page.dart) |
| SSH-04 | P1 | 已验证连接发布前复核每跳传输与当前信任。子通道的整链失效回调绑定原连接代际。 | [SSH 工作区](../../pocketops/lib/ssh/workspace.dart) |
| APP-03 | P2 | 非当前终端标签无法取得输入焦点或提交用户输入。剪贴板读取期间切换页面或标签会作废回包，原会话保留自己的缓冲和尺寸。 | [终端](../../pocketops/lib/terminal/terminal_page.dart) · [主页导航](../../pocketops/lib/ui/candidate_home.dart) |
| FILE-02 | P2 | 下载拒绝重复操作，清理消息失败时保留已经判定的下载结果。 | [只读文件服务](../../pocketops/lib/files/read_only_files.dart) |
| CI-02 | P2 | 旧真机体验流程保留 Manifest 和模拟器日志。当前预览仅执行 APK 静态核验。 | [Android 工作流](../../.github/workflows/pocketops-android.yml) |

| SSH-05 | P1 | 当前传输缺少 strict KEX，过去仍继承含 ChaCha20-Poly1305 的默认套件。应用端改为 AES-GCM 或 AES-CTR 加标准 SHA-2 MAC。 | [算法策略](../../pocketops/lib/ssh/workspace.dart) · [兼容性说明](ssh-trust.md) |
| SSH-01 | P1 | SSH KEX 的 RSA 签名类型曾由报文单独决定，未约束主机 RSA 长度。现在校验签名与协商一致、RSA 至少 2048 位，并绑定 ECDSA 曲线、类型和签名。 | [传输验签](../../packages/dartssh2/lib/src/ssh_transport.dart) |
| SSH-02 | P1 | exec 等待通道建立期间审批可能过期、撤销。现于实际发送前复核，密钥重新协商期间安全拒绝提交；退出信号处理器提前安装，避免丢失快速返回的退出状态。 | [审批网关](../../pocketops/lib/ssh/command_approval.dart) · [SSH client](../../packages/dartssh2/lib/src/ssh_client.dart) |
| SSH-03 | P1 | 关闭通道曾只发 EOF，子通道请求拒绝也可能导致整条连接失效。现发送 CLOSE 并等待对端确认；已确认关闭的拒绝保留其它通道，回收超时仍触发整链失效。 | [SSH channel](../../packages/dartssh2/lib/src/ssh_channel.dart) · [工作区](../../pocketops/lib/ssh/workspace.dart) |
| CI-01 | P1 | 既有冒烟曾记录 Android LOW_MEMORY；模拟器固定为 4096 MB，启动前停止 Gradle daemon。此流程已随自动验收移除。 | [工作流](../../.github/workflows/pocketops-android.yml) |
| REL-01 | P1 | 未签 APK 及未验收的签名 APK 曾可进入中间 Actions 工件。标签运行在同一只读 job 完成所有制品核验，再向发布 job 交付已核验工件。 | [工作流](../../.github/workflows/pocketops-android.yml) · [对应源码门槛](../../pocketops/ci/review-release.py) |
| FILE-01 | P2 | 下载分块写入和发布前同步曾阻塞 Android 主线程。现经同一个 I/O worker 串行处理，取消后的回包仍绑定该暂存操作。 | [下载桥](../../pocketops/android/app/src/main/kotlin/dev/pocketops/candidate/DownloadDocuments.kt) |
| APP-02 | P2 | 收藏或历史保存失败后页面可能继续显示持久化状态。现立即更新失败提示，写入仍只包含内置 ID 和时间。 | [命令库](../../pocketops/lib/commands/command_library.dart) |
| MGMT-01 | P2 | `df` 失败曾被管道和后续命令掩盖。根目录占用只从成功查询解析，缺失时指标显示不可用。 | [固定查询](../../pocketops/lib/ssh/management_probe.dart) · [管理页](../../pocketops/lib/management/management_page.dart) |

## 历史续审

基线为 `1066aec0550bd5e33183259496736075f07c4175`。全表共 189 个 Git 文件，覆盖 20 个第一方应用 Dart 文件和 5 个 Android Kotlin 文件。CI、配置、锁、文档与第三方按覆盖矩阵所列方法核对。静态复核和设备执行记录各以对应证据为准。

| 编号 | 优先级 | 源码修复 | 证据 |
|---|---|---|---|
| SSH-06 | P1 | 打开每跳凭据前后和进入鉴权前检查整条路由，丢弃关闭传输上的迟到密码。信任保存回包跳过已销毁的工作区。 | [工作区](../../pocketops/lib/ssh/workspace.dart) · [密码回调](../../packages/dartssh2/lib/src/ssh_client.dart) |
| VAULT-01 | P1 | Android 锁屏授权回包按包含设备休眠的单调时钟检查 35 秒截止时间。 | [凭据保管](../../pocketops/android/app/src/main/kotlin/dev/pocketops/candidate/CredentialVault.kt) |
| DATA-03 | P1 | 配置读写互斥，已存在但无法读取的文件及非法 UTF-8 会阻止旧快照继续用于连接或写入。 | [配置状态](../../pocketops/lib/profiles/profile_store.dart) · [原生读取](../../pocketops/android/app/src/main/kotlin/dev/pocketops/candidate/LocalProfiles.kt) |
| FILE-03 | P2 | 目录提前结束时关闭句柄，SFTP 握手和请求随通道结束终止，租约所有者可以等待对端关闭。 | [SFTP 协议](../../packages/dartssh2/lib/src/sftp/sftp_client.dart) |
| SSH-07 | P2 | 结构化 exec 发送 stdin EOF 后继续收集输出和退出状态。 | [审批执行](../../pocketops/lib/ssh/command_approval.dart) |
| FILE-04 | P2 | 保留取消语义和上次成功目录，复核规范路径并显示 SAF 新文档名称及未知结果。 | [文件服务](../../pocketops/lib/files/read_only_files.dart) · [SAF](../../pocketops/android/app/src/main/kotlin/dev/pocketops/candidate/DownloadDocuments.kt) |
| MGMT-02 | P1 | Podman 项目查询直接走本地引擎，避免外部 Compose 提供方继承其他端点。 | [固定只读查询](../../pocketops/lib/ssh/management_probe.dart) |
| MGMT-03 | P2 | CPU 和网络只在远端同一次开机中计算差分，保留真实根盘占用并限制图形高度。 | [采样](../../pocketops/lib/management/system_sample.dart) · [管理页](../../pocketops/lib/management/management_page.dart) |
| APP-04 | P2 | 相同原文重新选模板也撤销审批；仅记录实际选中的模板，按实际执行结果显示状态。离线补词只改草稿。 | [命令助手](../../pocketops/lib/commands/command_assistant_page.dart) |
| APP-05 | P2 | 审核后的草稿逐字发送，避免修饰键改写。终端控件在键盘调起时有高度上限。 | [终端](../../pocketops/lib/terminal/terminal_page.dart) |
| APP-06 | P1 | 同一端点切换不同档案时丢弃旧账号连接。 | [工作区导航](../../pocketops/lib/ui/candidate_home.dart) |
| CI-03 | P2 | API 36 已启动系统凭据确认，脚本从窗口列表取焦点却读不到 SystemUI 弹层。改读显示器焦点并保留真实 PIN 输入与后续 Keystore 断言。 | [托管失败报告](https://github.com/koajsj/PocketOps/actions/runs/48506472664/attempts/2) |
| CI-04 | P2 | Kotlin 插件的 BOM 下载在 Maven Central 限流时中断。按明确瞬态状态退避重试，当时分支缓存只在 Debug APK 构建并核验后保存。 | [失败日志](https://github.com/koajsj/PocketOps/actions/runs/48510648267/attempts/2) · [构建脚本](../../pocketops/ci/build-android.sh) |
| VAULT-02 | P1 | 原生解密成功后的 MethodChannel 字节只读，旧 Dart 回调在返回密码前尝试清零时抛异常。平台桥分配独立可写字节，SSH 调用方继续在使用或作废时清零。 | [托管报告](https://github.com/koajsj/PocketOps/actions/runs/48516957825) · [Dart 凭据桥](../../pocketops/lib/platform/credential_vault.dart) |
| REL-02 | P1 | 三个固定 Gitiles 源在两轮演练的 gzip 字节摘要不同。按归档成员和内容校验源树，保留实际下载摘要及原有分发检查。 | [对应源码门槛](../../pocketops/ci/review-release.py) · [两轮证据](SOURCE_BUNDLE.md) |

## 剪贴板、前端与流水线续审

从 `ac185dc` 起，基线有 190 个 Git 文件。本轮新增一个加密交接脚本。当前台账涵盖 191 个路径，按当前台账状态计 84 个语义审查、83 个机械核对、24 个第三方边界审查，其中保留先前的审查记录。续审按域交叉核对 Flutter 20 个应用文件、5 个 Kotlin 文件及 CI 调用链。逐文件状态和证据见 [覆盖矩阵](audit-coverage.tsv)。

| 编号 | 优先级 | 源码修复 | 证据 |
|---|---|---|---|
| DATA-04 | P1 | 导入在清零前复制平台桥的只读字节，避免覆盖解析结果或行号错误。 | [配置仓储](../../pocketops/lib/profiles/profile_store.dart) |
| DATA-05 | P2 | 用户可确认清理不再被任何配置引用的主机信任，解除旧记录占满 200 项的限制。 | [服务器页](../../pocketops/lib/ui/candidate_home.dart) |
| APP-07 / CI-06 | P1 | 终端提供可直接访问的粘贴动作和分类反馈。读取期间草稿、会话或页面变化会作废，仍须显式发送。托管验收分别观察输入、编辑、实际复制、草稿回读、发送前无远端字节和发送后字节一致。 | [终端页](../../pocketops/lib/terminal/terminal_page.dart) · [历史验收](https://github.com/koajsj/PocketOps/actions/runs/48524860161) |
| APP-08 | P2 | 系统返回先关闭当前文件预览，再按正常顺序返回服务器页。 | [文件页](../../pocketops/lib/files/file_browser_page.dart) |
| APP-09 | P2 | 私钥剪贴板读取期间禁用重复操作，失败或超时就地反馈。 | [凭据对话框](../../pocketops/lib/ui/profile_dialogs.dart) |
| APP-10 | P2 | 原样运行 DNF 更新查询模板时，退出码 100 显示有可用更新，保留实际退出码与通用执行行为。 | [命令助手](../../pocketops/lib/commands/command_assistant_page.dart) |
| MGMT-04 | P2 | 查询失败时单独标明下面是上次快照。网络速率按同次开机的远端单调时间差计算，本机计时仍用于过期提示。 | [管理页](../../pocketops/lib/management/management_page.dart) |
| CI-05 | P2 | 分支 Debug 和 Release 演练明确依赖源码与 Dart。README 和常规文档的变更跳过 Android 构建。 | [工作流](../../.github/workflows/pocketops-android.yml) |
| CI-07 | P2 | 草稿发送后终端重新取得输入焦点。验收等待重新打开的输入法，关闭它并确认终端仍在前台，再点底栏返回服务器。 | [历史验收](https://github.com/koajsj/PocketOps/actions/runs/48524860161) |
| REL-03 | P1 | 正式签名与独立发布审批之间只交接加密工件。手动预览使用另一个密钥，发布权限只授给正式标签 job。 | [工作流](../../.github/workflows/pocketops-android.yml) · [归档流程](SOURCE_BUNDLE.md) |

## 验证及发行限制

发布合规续审后，路径台账包含 194 项，其中 84 项语义审查、86 项机械核对及 24 项第三方边界审查。新增的三项均为原始许可文本。 [许可和对应源码进度](PUBLICATION_STATUS.md)

本地以 Git、源代码、解析和依赖边界检查为准。GitHub Actions [运行 48499305017](https://github.com/koajsj/PocketOps/actions/runs/48499305017) 在提交 `9e2c1bf18229a64674c3b046624435565c46a6d9` 完成 source、Dart 和 Android 任务，包含 Dart 分析、格式、隔离 OpenSSH、Debug APK 和 16 KiB 模拟器启动。该证据不覆盖后续提交，最新结果见 [发布状态](PUBLICATION_STATUS.md)。历史体验包属于旧提交。

历史合成凭据读取计数属于对应提交的隔离运行证据。原生 Keystore、真机中文 IME、完整 UI 验收、服务器侧 SFTP 并发变化和各发行版兼容性需要单独的运行证据。公开制品还缺最终 APK 的逐组件许可、完整 SBOM、可核对的对应源码以及发行环境批准。 [手工验收](acceptance-matrix.md) · [发布流程](SOURCE_BUNDLE.md)

## 2026-12-11 全仓续审

审查起点为 `main` / `2f2f3c8facfb5de4e4e27c3b260eff446ad02191`。本轮台账覆盖现行 244 个跟踪路径和已移除的 5 个历史路径。21 个非生成的 Dart 文件与 5 个 Kotlin 文件按实际调用链审查。55 个路径完成语义审查，53 个完成结构与引用核对，135 个为固定第三方来源及集成边界审查，1 个为生成路径。CI 和许可工具按 [逐文件台账](audit-coverage.tsv) 区分全文件审查与关键接口核对。上游源保留固定清单和调用边界，生成路径按原文件与生成器核对。

| 编号 | 优先级 | 当前发现和处置 | 源码证据 |
|---|---|---|---|
| BUILD-01 | P1 | `2f2f3c8` 的 Dart 分析将图标旧 Material 导入作为错误拦截，主题文件还存在格式差异。改用 Widgets 导入，按托管格式报告应用排版。 | [图标](../../pocketops/lib/ui/workspace_icon.dart) · [工作区主题](../../pocketops/lib/ui/workspace_theme.dart) |
| BUILD-02 | P1 | 首次合并工作流在 job 级 `env` 读取只能在 step 展开的 `runner.temp`。从 runner 的步骤初始化输出目录。 | [工作流](../../.github/workflows/pocketops-android.yml) |
| CI-08 | P1 | 旧分支和签名流水线串联模拟器和隔离 SSH 工件。现集中处理锁定依赖、Debug、Release、APK 分发检查，独立人工安全证据缺失时禁止发布。 | [工作流](../../.github/workflows/pocketops-android.yml) · [人工门槛](../../pocketops/ci/review-security-evidence.py) |
| REL-04 | P1 | 通知源摘要和候选摘要均缺失时可能通过空值比较。先确认原始或归一化摘要确实存在，再允许来源匹配。 | [Flutter 通知](../../pocketops/ci/review_apk_notice.py) |
| DATA-06 | P1 | 旧配置导出可选已有文件经系统替换，应用校验发生在选择后。改选本机目录、创建独立子文档、检查普通空文件和追加标志，并按字节回读。 | [原生导出](../../pocketops/android/app/src/main/kotlin/dev/pocketops/candidate/LocalProfiles.kt) |
| APP-11 | P2 | 终端复制失败与超时原来没有明确反馈。按当前会话接收真实结果。 | [终端](../../pocketops/lib/terminal/terminal_page.dart) |
| UI-01 | P3 | 明确本机目录和可能的文件名后缀，补充文件操作提示、收藏语义名称和读取状态。 | [服务器](../../pocketops/lib/ui/candidate_home.dart) · [文件](../../pocketops/lib/files/file_browser_page.dart) · [命令助手](../../pocketops/lib/commands/command_assistant_page.dart) |

移除五个自有测试文件、相关工作流步骤及仅为夹具提供的 Debug 日志。flutter_test 自有直接依赖从声明移除，以 GitHub 托管解析结果更新锁。保留固定第三方对应源码与现有生产诊断入口。实际本地检查和托管结果分别见 [发布状态](PUBLICATION_STATUS.md)。
