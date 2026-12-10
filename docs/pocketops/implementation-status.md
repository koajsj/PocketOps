# Flutter Android 候选实施状态

此处记录 `main` 发布源码的实现。GitHub Actions [运行 48499305017](https://github.com/koajsj/PocketOps/actions/runs/48499305017) 在提交 `9e2c1bf18229a64674c3b046624435565c46a6d9` 通过 Dart 分析、格式检查、隔离 SSH 场景、Debug APK 检查及 16 KiB 模拟器安装和冷启动。后续提交的证据按实际运行记录，真机、公开 Beta 发行及最终许可闭包仍未验证。

| 工作项 | 状态 | 可审查证据与剩余工作 |
|---|---|---|
| 独立 Android 身份和来源 | IMPLEMENTED | [入口](../../pocketops/lib/main.dart)、[安卓配置](../../pocketops/android/app/build.gradle)。固定 Git 基线与候选 application ID 已设定。 |
| 逐跳 SSH、信任变更、连接代际 | IMPLEMENTED | [工作区](../../pocketops/lib/ssh/workspace.dart)。最多四台显式跳板及一个目标，新增当前跳数、迟到转发销毁和待完成等待器清理。带外原始公钥匹配后保存，再显式重拨。 |
| Keystore 和用户私钥 | PARTIAL | [原生密文](../../pocketops/android/app/src/main/kotlin/dev/pocketops/candidate/CredentialVault.kt)与[惰性签名](../../pocketops/lib/ssh/workspace.dart)。密码及 OpenSSH Ed25519、RSA、ECDSA，支持受限 bcrypt 和同密文中的可选口令。SHA-1、PKCS#1/SEC1/PKCS#8、生物识别保持关闭。 |
| 离线助手与审批 | IMPLEMENTED | [准确目标和单次提交](../../pocketops/lib/ssh/command_approval.dart)。38 个模板、11 个常见任务向导入口、受限 systemd 参数向导、收藏与模板 ID/时间历史。 |
| Bash 补全 | PARTIAL | [有界补全](../../pocketops/lib/ssh/bash_completion.dart)。首个命令名及简单路径，支持取消、去重、版本与光标复核。支持安全字符范围内的单引号含空格路径。Unicode 路径、可编程参数、Zsh 和 Fish 继续走真实 Tab。 |
| 三 PTY 与中文草稿 | PARTIAL | [标签状态、键盘与剪贴板](../../pocketops/lib/terminal/terminal_page.dart)。粘贴先放进本标签单行草稿，用户显式发送。支持选中复制、回到最新及清除本地显示。中文 IME、键盘、ANSI 和旋转待实机验证。 |
| SFTP 浏览与下载 | IMPLEMENTED | [文件浏览](../../pocketops/lib/files/file_browser_page.dart)支持名称、大小、时间排序、过滤隐藏文件及空状态，可预览 128 KiB 内的严格 UTF-8 文本。[读取限额](../../pocketops/lib/files/read_only_files.dart)为单操作、1,000 项、单文件 32 MiB、32 KiB/块、传输和发布窗口 120 秒。[SAF 发布](../../pocketops/android/app/src/main/kotlin/dev/pocketops/candidate/DownloadDocuments.kt)执行本地暂存和回读。 |
| SFTP 远端写入 | BLOCKED | 只读能力类型无写操作。SFTP v3 缺少可证明的条件发布与无竞态 no-follow。上传、覆盖、删除、移动、改名、改权限、编辑保存、批量写保持关闭。 |
| 配置合并、导出与诊断 | PARTIAL | [配置验证](../../pocketops/lib/profiles/profile_store.dart)、[Android SAF](../../pocketops/android/app/src/main/kotlin/dev/pocketops/candidate/LocalProfiles.kt)和[脱敏预览](../../pocketops/lib/ui/candidate_home.dart)。v1 UTF-8、256 KiB/200 条，重复或超限整批拒绝。合并清除导入端点旧 pin。导出可预览，仅含标签、分组、端点、账号、认证方式。整库替换、路由与设置保存还未接。 |
| Linux、Docker / Podman | PARTIAL | [管理查询](../../pocketops/lib/ssh/management_probe.dart)与[管理页](../../pocketops/lib/management/management_page.dart)提供系统、进程、systemd、网络、包清单、引擎及容器资源的手动快照。Docker 用宿主 Unix socket，Podman 用本地模式。含按 CPU、内存或 PID 排序的进程查询、最近系统日志与 Docker/Podman 引擎信息。单个资源详情、变更动作及权限差异验证待后续。 |
| 按需监测 | PARTIAL | [样本解析](../../pocketops/lib/management/system_sample.dart)与[图表](../../pocketops/lib/management/management_page.dart)展示本连接最多 24 个 CPU、内存、根盘样本，附网络平均速率、当前连接可调的根盘阈值、快照时间和过期状态。样本只在当前内存。持久阈值、长时间历史和后台监控未启用。 |
| Port Forward、Mosh、Restic、Rust/FRB | DEFERRED | 候选运行链未接入这些组件，发布树排除相应上游源。当前 Android 应用使用 Flutter/Dart 和 Android 原生 Kotlin，未发现生产 Rust/FRB 调用链。 |
| AI/MCP、远端 Agent、自动重连/执行、云同步 | DEFERRED | 候选清单没有上游代理、模型、同步及监控依赖和入口。 |
| 构建、设备与分发 | PARTIAL / BLOCKED | [远端流水线](SOURCE_BUNDLE.md)已准备。实际运行证据与完整依赖许可列在[发布状态](PUBLICATION_STATUS.md)。发布须通过真实 APK、签名、ABI、SBOM、对应源码及隔离 SSH 验证。 |

### SFTP 内容与发布语义

协议库对部分 SFTP 解码错误自行启动关闭且不公开底层句柄。该路径的回收需隔离服务器验收。客户端拒绝显式符号链接，按规范路径、类型、大小及修改时间核对读取前后状态，并复核打开的远端句柄。SFTP v3 的属性缺少可靠稳定的文件身份令牌，也没有原子 no-follow 打开与内容快照，服务器可在检查间替换文件，同尺寸同时间的改动可能无法识别。SHA-256 证明本地新文档与私有暂存一致，来源不是服务器签名的内容摘要。

Android 仅接受用户选择的本机 ExternalStorageProvider 目录，在该授权目录创建新文档，以 append 打开并核对普通文件、初始长度和实际打开模式，发布后回读核对。权限不足及取消可报告。发布已经开始后的失败或中断按未知，用户需检查目标目录。只自动清理本次应用私有临时件，进程重启也清理此类临时文件，已创建的新文档由用户核对和决定处置。

### 配置与查询语义

Android 通过系统创建文档选择器导出配置，限本机 ExternalStorageProvider。写入前确认文件为空且为普通文件，使用 append，写后按字节回读。回读失败或发布中断时用户需核对所选新文档。配置表保留内部 v1，旧应用通过原非秘密格式迁移。路由、审批、凭据和信任不进入导出。

固定查询使用当前 SSH 账号，兼容性取决于远端工具、Linux 发行版和 socket 权限。系统概览使用 ServerBox 同类 procfs 字段，直接读取数据，不引入上游 Rust 运行时。管理页每次手动触发占用一个共享命令槽，最多 32 KiB 及 20 秒读取，过量回报截断；取消只结束本地等待，远端程序可能仍在运行。两分钟后快照标记为过期。

## 历史候选审核记录

- 候选 Git 为 detached HEAD `2aa0fbf04f4aba90172ab2a0d1dc5b24854f1e15`，完整历史。递归 11 个 pin 中 10 个已检出，`fl_build` 未初始化。保留 43 个原有未跟踪路径，增量修改其中 24 个，新加 3 个。原始上游受跟踪文件、索引、提交和远端未变。
- 在原 Kotlin 仓 `main` / `2a45fd5eddf2a5681bce4a7b6e873295073b7d95`，`cmp` 比对本轮前后 Git 快照相同。范围为 32 项已修改和 14 项未跟踪文件的字节哈希、模式、路径，及 Git 状态、差异、索引、引用和远端。两份快照 SHA-256 均为 `2eb59bc61f1d75da9401eceeb20fca650dc544d573072ae804e0f8ce0535b8ed`。
- `git diff --check`、`git diff --cached --check` 及 46 个未跟踪路径的 `git diff --no-index --check` 未报告空白错误。核对了候选 18 个 Dart 文件的导入及部件图、5 条 Flutter/Kotlin 方法通道和 33 个原生模板 ID。Kotlin PSI 检查 5 个 Kotlin 文件，0 个语法错误。4 个 XML、Pub YAML、11 份文档的相对链接及固定 Shell 语法检查通过。凭据扫描限候选文件中的常见密钥和令牌字面量。
- 依赖解析、Dart 分析、Dart 格式化、类型检查、Gradle、Flutter、Cargo 构建、设备、SSH/SFTP、发布和签名均为 **NOT_RUN**。测试与运行仍以[验收矩阵](acceptance-matrix.md)为准。

## 历史 Flutter Beta 静态复核

- 原 Kotlin 仓与既有保护快照的 SHA-256 对账一致。32 个已跟踪修改和 14 个未跟踪文件逐一核对字节与模式。分支、HEAD、暂存区、远端和两个完整差异摘要一致。
- 候选保留全部 11 个递归 gitlinks，其中 10 个已初始化。GitHub workflow YAML、固定 Action SHA、脚本语法、Python AST、Android XML、相对导入及文档链接均经源码核对。离线目录的 38 个模板 ID 与原生白名单一致。
- 该历史审核时 CI、依赖锁、证书、APK、Release、SBOM、模拟器、两跳 SSH 协议和 Android Keystore 尚无运行结果。后续运行证据见本文开头。公开源码阻塞及逐项复核见[远端流程](SOURCE_BUNDLE.md)、[许可状态](LICENSE_COMPLIANCE.md)和[验收矩阵](acceptance-matrix.md)。
