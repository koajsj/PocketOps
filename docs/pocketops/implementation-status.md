# Flutter Android 候选实施状态

此处记录当前发布线的源码状态。历史 GitHub 托管验收曾观察 API 36 的 16 KiB 模拟器安装、首帧、系统 PIN、Keystore 加密持久化与重启后的直连认证。不同提交和 APK 的结果见 [发布状态](PUBLICATION_STATUS.md)，真机行为和公开分发仍需对应证据。

## 2026-12-12 静态复核

基线 `main` / `9a901e6`。本轮按 Git 当前路径清点，基线 266 项，新增两份 TSV，共 268 项。原有 [audit-coverage.tsv](audit-coverage.tsv)、[本地审查](local-static-audit.md)和[发布审查](release-build-audit.md)按原字节保留。[当前清单](audit-coverage-9a901e6.tsv)包含自身，[问题台账](audit-findings.tsv)按根因分组。FIXED 仅指源码或文字已改，运行验证均为 NOT_RUN。

- FULLY_REVIEWED 共 39 项。31 个手写 Dart 文件和 7 个 Kotlin 文件逐项追踪业务语义，另审查 1 个 Release 工作流。界面范围见 [21 项清单](frontend.md)。
- MECHANICALLY_CHECKED 共 93 项。包括 26 个脚本、其余 14 个配置、44 个文档与许可文件及 9 个资产。脚本同时沿工作流追踪关键入口、失败与交接路径，未执行项目脚本。文档核对入口、引用及与现行实现相关的陈述，历史报告不作为本轮证据。
- THIRD_PARTY_REVIEWED 共 135 项。按边界复核 91 个嵌入库文件及 44 个图标源文件和索引。另有 1 个 GENERATED 图标映射。未排除或漏列工作树文件。此范围不含未物化的外部依赖、托管环境或 APK 内容。
- 无自有自动化测试、测试作业或独立测试依赖。固定 dartssh2 的两个 `*_testing.dart` 是上游库的 part，公共入口隐藏这些扩展。上游开发声明与应用锁内的传递依赖保留，避免破坏嵌入来源和锁。未新增、执行或删除测试。
- 43 个固定字形中界面直接引用 40 个。`flagOutlined`、`menuBookOutlined`、`saveAlt` 仍属于固定 SVG 清单与生成映射。构建入口按清单摘要及逐字节生成结果核验，因此保留原稿和生成物，未单独删改。
- 23 组修复中 P0 为 0，P1 为 5，P2 为 12，P3 为 6。没有将待实机确认的风险或缺少发布材料计作已修复缺陷。

| 链路 | 源码检查与边界 | 台账 |
|---|---|---|
| A 服务器录入 | 新建或编辑、持久化、选择目标、文件选钥、身份核对、授权、打开终端 | PO-05、06、15、16、18 |
| B 直连与多跳 | 逐跳核对公钥、授权后认证、转发、超时、逆序关闭。拒绝授权后不再尝试解锁 | PO-01、02、07 |
| C 终端与剪贴板 | 标签租约、输入代际、焦点、草稿和粘贴、显式发送、销毁。终端交互没有结构化退出码保证 | PO-04、16 |
| D 助手 | 模板、显式补全、审阅与批准、消费一次、提交、断线未知和不重放 | PO-12 至 14、17 |
| E 文件 | 目录流结束检查、只读预览、单件暂存、SAF 新建和本地回读。外部并发限制见 [SFTP](sftp.md) | PO-03、09 至 11、23 |
| F 系统和容器 | 固定查询、详情标识、解析、手动样本、过期和权限不足。核对 CLI 上下文与管理页差异 | PO-17、19、23 |
| G 配置 | v1 过滤、预览、信任失效、原子保存。导出从选定目录后限时 30 秒，开始创建后未完成回读即未知。系统阻塞时保留写入占位 | PO-02、06、08、16、18 |
| H 恢复 | 后台、休眠、权限撤销、Activity 重建、过期回包和存储重读。进程死亡后不能保证旧回包送达，需人工核对未决文件 | PO-02、03、07、08、14 |

动效与文档修正见 PO-20 至 23。未接触真实主机或凭据。无签名候选、SBOM 或本次设备收据。授权后按[托管流程](SOURCE_BUNDLE.md)和[手工矩阵](acceptance-matrix.md)核对同一制品，待正式证据与独立批准齐备再分发。

## 产品能力

| 工作项 | 状态 | 可审查证据与剩余工作 |
|---|---|---|
| 独立 Android 身份和来源 | IMPLEMENTED | [入口](../../pocketops/lib/main.dart)、[安卓配置](../../pocketops/android/app/build.gradle)。固定 Git 基线与候选 application ID 已设定。 |
| 逐跳 SSH、信任变更、连接代际 | IMPLEMENTED | [工作区](../../pocketops/lib/ssh/workspace.dart)。最多四台显式跳板及一个目标，新增当前跳数、迟到转发销毁和待完成等待器清理。带外原始公钥匹配后保存，再显式重拨。 |
| Keystore 和用户私钥 | PARTIAL | [原生密文](../../pocketops/android/app/src/main/kotlin/dev/pocketops/candidate/CredentialVault.kt)与[惰性签名](../../pocketops/lib/ssh/workspace.dart)。密码、单文件导入和粘贴均已接入。支持 OpenSSH Ed25519、RSA、ECDSA（含受限 bcrypt）和未加密 PKCS#1/SEC1。公钥可推导。SHA-1、PKCS#8、加密传统 PEM 和生物识别保持关闭。新导入路径待真机验收。 |
| 离线助手与审批 | IMPLEMENTED | [准确目标和单次提交](../../pocketops/lib/ssh/command_approval.dart)。38 个模板、11 个常见任务向导入口、受限 systemd 参数向导、收藏与模板 ID/时间历史。 |
| Bash 补全 | PARTIAL | [有界补全](../../pocketops/lib/ssh/bash_completion.dart)。首个命令名及简单路径，支持取消、去重、版本与光标复核。支持有界的 UTF-8 字面路径和含空格的单引号路径。复杂路径、可编程参数、Zsh 和 Fish 继续走真实 Tab。 |
| 三 PTY 与中文草稿 | PARTIAL | [标签状态、键盘与剪贴板](../../pocketops/lib/terminal/terminal_page.dart)。独立粘贴按钮显示读取结果，文本先放进本标签单行草稿，用户显式发送。支持选中复制、回到最新及清除本地显示。中文 IME、键盘、ANSI 和旋转待实机验证。 |
| SFTP 浏览与下载 | IMPLEMENTED | [文件浏览](../../pocketops/lib/files/file_browser_page.dart)支持名称、大小、时间排序、过滤隐藏文件及空状态，可预览 128 KiB 内的严格 UTF-8 文本，系统返回先关闭预览。[读取限额](../../pocketops/lib/files/read_only_files.dart)为单操作、1,000 项、单文件 32 MiB、32 KiB/块、传输和发布窗口 120 秒。[SAF 发布](../../pocketops/android/app/src/main/kotlin/dev/pocketops/candidate/DownloadDocuments.kt)执行本地暂存和回读。 |
| SFTP 远端写入 | BLOCKED | 只读能力类型无写操作。SFTP v3 缺少可证明的条件发布与无竞态 no-follow。上传、覆盖、删除、移动、改名、改权限、编辑保存、批量写保持关闭。 |
| 配置合并、导出与诊断 | PARTIAL | [配置验证](../../pocketops/lib/profiles/profile_store.dart)、[Android SAF](../../pocketops/android/app/src/main/kotlin/dev/pocketops/candidate/LocalProfiles.kt)和[脱敏预览](../../pocketops/lib/ui/candidate_home.dart)。v1 UTF-8、256 KiB/200 条，重复或超限整批拒绝。合并清除导入端点旧信任，可另行确认清理无档案引用的信任。导出可预览，仅含标签、分组、端点、账号、认证方式。每个目标在本机保存自己的跳板顺序。端点、账号或认证方式变更经确认后换用新凭据标识，旧凭据按持久清理队列处理。整库替换与其他设置保存待后续。 |
| Linux、Docker / Podman | PARTIAL | [管理查询](../../pocketops/lib/ssh/management_probe.dart)与[管理页](../../pocketops/lib/management/management_page.dart)提供系统、进程、systemd、网络、包清单、引擎及容器资源的手动快照。Docker 用宿主 Unix socket，Podman 用本地模式。含按 CPU、内存或 PID 排序的进程查询、最近系统日志与 Docker/Podman 引擎信息。支持从当前快照选取单个进程或容器，仅读取固定字段。变更动作保持关闭，权限差异及字段兼容性待真机核对。 |
| 按需监测 | PARTIAL | [样本解析](../../pocketops/lib/management/system_sample.dart)与[图表](../../pocketops/lib/management/management_page.dart)展示本连接最多 24 个 CPU、内存、根盘样本，附按远端单调时间计算的网络平均速率、当前连接可调的根盘阈值、读取时间和旧快照提示。样本只在当前内存。持久阈值、长时间历史和后台监控未启用。 |
| Port Forward、Mosh、Restic、Rust/FRB | DEFERRED | 候选运行链未接入这些组件，发布树排除相应上游源。当前 Android 应用使用 Flutter/Dart 和 Android 原生 Kotlin，未发现生产 Rust/FRB 调用链。 |
| AI/MCP、远端 Agent、自动重连/执行、云同步 | DEFERRED | 候选清单没有上游代理、模型、同步及监控依赖和入口。 |
| 构建、设备与分发 | PARTIAL / BLOCKED | [远端流水线](SOURCE_BUNDLE.md)已准备。实际运行证据与完整依赖许可列在[发布状态](PUBLICATION_STATUS.md)。发布须通过真实 APK、签名、ABI、SBOM、对应源码及隔离 SSH 验证。 |

### SFTP 内容与发布语义

协议库对部分 SFTP 解码错误自行启动关闭且不公开底层句柄。该路径的回收需隔离服务器验收。客户端拒绝显式符号链接，按规范路径、类型、大小及修改时间核对读取前后状态，并复核打开的远端句柄。SFTP v3 的属性缺少可靠稳定的文件身份令牌，也没有原子 no-follow 打开与内容快照，服务器可在检查间替换文件，同尺寸同时间的改动可能无法识别。SHA-256 证明本地新文档与私有暂存一致，来源不是服务器签名的内容摘要。

Android 仅接受用户选择的本机 ExternalStorageProvider 目录，在该授权目录创建新文档，以 append 打开并核对普通文件、初始长度和实际打开模式，发布后回读核对。权限不足及取消可报告。发布已经开始后的失败或中断按未知，用户需检查目标目录。只自动清理本次应用私有临时件，进程重启也清理此类临时文件，已创建的新文档由用户核对和决定处置。

### 配置与查询语义

Android 配置导出仅接受系统本机 ExternalStorageProvider 目录。收到有效目录后开始 30 秒计时，回到前台才提交写入。每次创建独立子文档，同名时允许新文件带后缀。写入前检查普通空文件和追加标志。同步后重新打开，核对设备号、inode、长度、全部字节及文件末尾，均匹配才报告成功。路由、审批、凭据和信任不进入便携 v1 配置。

超时或离开前台时，尚未进入创建步骤的请求停止创建。创建已开始且未确认成功时显示「导出结果未知，请检查所选目录」。系统调用可能仍在执行，同一进程在它返回前拒绝再次导出，迟到的结果不会改写先前提示。Activity 保存的导出状态仅含下一请求码和待核对标志。恢复时不重放请求。若进程被强制终止且系统未保存状态，无法保证恢复提示，重试前须人工检查目录。以上为源码行为，真机验收待授权。

固定查询使用当前 SSH 账号，兼容性取决于远端工具、Linux 发行版和 socket 权限。系统概览使用 ServerBox 同类 procfs 字段，直接读取数据，不引入上游 Rust 运行时。管理页每次手动触发占用一个共享命令槽，最多 32 KiB 及 20 秒读取，过量回报截断；取消只结束本地等待，远端程序可能仍在运行。两分钟后快照标记为过期。

## 历史候选审核记录

- 候选 Git 为 detached HEAD `2aa0fbf04f4aba90172ab2a0d1dc5b24854f1e15`，完整历史。递归 11 个 pin 中 10 个已检出，`fl_build` 未初始化。保留 43 个原有未跟踪路径，增量修改其中 24 个，新加 3 个。原始上游受跟踪文件、索引、提交和远端未变。
- 在原 Kotlin 仓 `main` / `2a45fd5eddf2a5681bce4a7b6e873295073b7d95`，`cmp` 比对本轮前后 Git 快照相同。范围为 32 项已修改和 14 项未跟踪文件的字节哈希、模式、路径，及 Git 状态、差异、索引、引用和远端。两份快照 SHA-256 均为 `2eb59bc61f1d75da9401eceeb20fca650dc544d573072ae804e0f8ce0535b8ed`。
- `git diff --check`、`git diff --cached --check` 及 46 个未跟踪路径的 `git diff --no-index --check` 未报告空白错误。核对了候选 18 个 Dart 文件的导入及部件图、5 条 Flutter/Kotlin 方法通道和 33 个原生模板 ID。Kotlin PSI 检查 5 个 Kotlin 文件，0 个语法错误。4 个 XML、Pub YAML、11 份文档的相对链接及固定 Shell 语法检查通过。凭据扫描限候选文件中的常见密钥和令牌字面量。
- 依赖解析、Dart 分析、Dart 格式化、类型检查、Gradle、Flutter、Cargo 构建、设备、SSH/SFTP、发布和签名均为 **NOT_RUN**。后续设备行为按[手工验收矩阵](acceptance-matrix.md)核对。

## 历史 Flutter Beta 静态复核

- 原 Kotlin 仓与既有保护快照的 SHA-256 对账一致。32 个已跟踪修改和 14 个未跟踪文件逐一核对字节与模式。分支、HEAD、暂存区、远端和两个完整差异摘要一致。
- 候选保留全部 11 个递归 gitlinks，其中 10 个已初始化。GitHub workflow YAML、固定 Action SHA、脚本语法、Python AST、Android XML、相对导入及文档链接均经源码核对。离线目录的 38 个模板 ID 与原生白名单一致。
- 该历史审核时 CI、依赖锁、证书、APK、Release、SBOM、模拟器、两跳 SSH 协议和 Android Keystore 尚无运行结果。后续运行证据见本文开头。公开源码阻塞及逐项复核见[远端流程](SOURCE_BUNDLE.md)、[许可状态](LICENSE_COMPLIANCE.md)和[验收矩阵](acceptance-matrix.md)。
