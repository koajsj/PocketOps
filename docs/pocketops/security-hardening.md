# Android 候选版安全审查与修复

审查基线为发布工作树 `main` 的 `3acdc07ed0977cc19b585c7113fd5a2c6030e6eb`。本轮结论来自源码和配置，`FIXED / VERIFIED_STATICALLY` 表示修复已在当前工作树的调用链中核对。设备、构建、真实连接与发布验证均为 `NOT_RUN`。威胁主体和资产生命周期见 [安全模型](security-model.md)。

## 确认发现

| ID | 级别和 CWE | 根因、前提与用户影响 | 修复、静态证据与边界 |
|---|---|---|---|
| SSH-01 | P1 · CWE-287 | SSH 客户端曾直接消费认证结果。可信服务端可以造成未绑定请求的进度推进，设备提示期间的异步回包缺少协议状态约束。源码未证明独立指纹可被绕过。 | **FIXED**。认证在双向 NEWKEYS 后开启，每个认证结果对应一个已发请求，PocketOps 拒绝无凭据的成功。常规无凭据服务端的兼容性有所收紧。 [传输](../../packages/dartssh2/lib/src/ssh_transport.dart) · [认证](../../packages/dartssh2/lib/src/ssh_client.dart) |
| SSH-02 | P1 · CWE-400 | 未认证服务端提供的 DH 组参数缺少边界，异步运算期间也没有待解析网络数据总量限制。已连接服务端可让重协商长时间阻塞工作区。 | **FIXED**。应用限定 X25519、NIST ECDH 和固定 SHA-2 DH，库校验 DH 输入范围、每轮 KEX 顺序，限制待解析字节为 1 MiB，重协商 30 秒到期关闭。仅开放群交换算法的服务端会提示协议不兼容。 [算法配置](../../pocketops/lib/ssh/workspace.dart) · [传输](../../packages/dartssh2/lib/src/ssh_transport.dart) · [RFC 8268](https://www.rfc-editor.org/rfc/rfc8268.html) |
| SSH-03 | P1 · CWE-770、CWE-841 | 已连接服务端可以使通道接收超出本地窗口，未登记的答复曾进入待消费队列。PTY 或 exec 上层还可能在订阅前积存输出。 | **FIXED**。入队前验证通道窗口、报文及队列数量，拒绝无等待项的答复，订阅前由受限通道持有数据。单侧流无人监听时另有限额。协议违规报告传输失败，普通通道关闭保留其他租约。 [通道](../../packages/dartssh2/lib/src/ssh_channel.dart) · [会话](../../packages/dartssh2/lib/src/ssh_session.dart) · [RFC 4254](https://www.rfc-editor.org/rfc/rfc4254.html) |
| AND-01 | P1 · CWE-926、CWE-362 | 对外 Launcher 使用 `singleTop`，不同任务可创建各自的 Flutter 工作区，竞争同一配置和下载目录。入站启动参数也会到达 Flutter 引擎。 | **FIXED**。Launcher 使用 `singleTask` 和 `documentLaunchMode=never`，关闭 Flutter 深链接，在首次及后续启动清理 Intent。OEM 任务栈和系统授权返回需真机核验。 [Manifest](../../pocketops/android/app/src/main/AndroidManifest.xml) · [MainActivity](../../pocketops/android/app/src/main/kotlin/dev/pocketops/candidate/MainActivity.kt) · [Android 任务栈](https://developer.android.com/guide/components/activities/tasks-and-back-stack) |
| AND-02 | P1 · CWE-400 | 用户选中的文档提供方可让配置读取无限等待，长期占用共享文档 worker。 | **FIXED**。配置和私钥共用系统本地普通文件、有限大小、30 秒回包时限及原生请求归属检查。失效或后台的读取丢弃回包，阻塞中的系统 I/O 仍占用一条 worker 直到返回。 [LocalProfiles](../../pocketops/android/app/src/main/kotlin/dev/pocketops/candidate/LocalProfiles.kt) |
| CI-01 | P1 · CWE-269 | 外部 Gradle、SDK 或依赖的代码能在构建进程所在 runner 持久化状态，并触及后续同 runner 的签名步骤。 | **FIXED 源码 / NEEDS_RUNTIME_VERIFICATION**。构建不绑定签名环境，通过带 SHA-256 的 CMS 密文交接到干净 runner。签名 runner 不执行构建工具链。若构建已被接管，仍可能生成需独立审查的异常 APK。 [工作流](../../.github/workflows/pocketops-android.yml) · [交接](../../pocketops/ci/signing-handoff.py) |
| CMD-01 | P2 · CWE-841 | 创建待审核对象后，提交接口曾接受同一个尚未经批准的对象。旧界面有单独确认按钮，当前调用代码没有直接绕过该界面的证据。 | **FIXED**。连接必须登记本次用户批准，提交时只消费一次。在真正发 exec 前复核同一代际、修订和 30 秒有效期。 [命令网关](../../pocketops/lib/ssh/command_approval.dart) · [界面](../../pocketops/lib/commands/command_assistant_page.dart) |
| CFG-01 | P2 · CWE-20 | JSON 对象解码会折叠重复键。大小限制没有表达配置的合法层级。 | **FIXED**。应用入口拒绝重复键、超出三个容器层级和超限文件，再交给 Dart 做白名单 schema、账号与端点验证。合并仍需确认并使用原子写入。 [原生入口](../../pocketops/android/app/src/main/kotlin/dev/pocketops/candidate/LocalProfiles.kt) · [配置模型](../../pocketops/lib/profiles/profile_store.dart) |
| SFTP-01 | P2 · CWE-20 | 可信服务器的超长 DATA 可在尾部被裁剪，READDIR 空 NAME 可占用请求预算，REALPATH 多结果曾取首项。 | **FIXED**。协议层按请求验证长度、条数及 EOF，保留合法短读。SFTP v3 属性校验和本机 SHA-256 分别覆盖源文件变化迹象和本机副本完整性。 [SFTP 客户端](../../packages/dartssh2/lib/src/sftp/sftp_client.dart) |
| KEY-01 | P2 · CWE-400 | OpenSSH RSA 缺少与传统 PEM 一致的上限，拨号时在界面 isolate 做同步解码。 | **FIXED**。合并 RSA 2048–8192 位、指数和私钥结构校验，签名在 worker isolate 完成，旧代的签名丢弃。超限的既存 OpenSSH RSA 需要换为支持范围内的密钥。 [密钥解析与签名](../../pocketops/lib/ssh/private_key_credential.dart) · [逐跳回调](../../pocketops/lib/ssh/workspace.dart) |
| PRIV-01 | P2 · CWE-200 | 用户主动复制的终端输出可能成为 Android 13+ 系统剪贴板明文预览。 | **FIXED**。只在显式复制时写入，选区受限并标记敏感预览。系统剪贴板和输入法的读取权限由 Android 决定。 [原生入口](../../pocketops/android/app/src/main/kotlin/dev/pocketops/candidate/LocalProfiles.kt) · [Android 剪贴板](https://developer.android.com/privacy-and-security/risks/secure-clipboard-handling) |
| CI-02 | P2 · CWE-354 | 草稿资产摘要在发布前比对，发布后的匿名下载只核对 ZIP 开头。 | **FIXED 源码 / NEEDS_RUNTIME_VERIFICATION**。匿名直链验证实际字节数及完整 SHA-256，摘要失败明确报告发布后校验未通过。仓库不可变 Release 设置需要维护者核对。 [发布脚本](../../pocketops/ci/publish-beta.py) |

确认发现共 12 项，P0 为 0、P1 为 6、P2 为 6、P3 为 0。另有两项预防性加固。Keystore 轮换先用新密钥验证 GCM 再替换密文，回读确认后才清理旧别名。备份规则明确排除 file、database 及对应 device-protected 域。 [保管库](../../pocketops/android/app/src/main/kotlin/dev/pocketops/candidate/CredentialVault.kt) · [数据抽取规则](../../pocketops/android/app/src/main/res/xml/data_extraction_rules.xml)

## 2026-12-11 交叉复核

以同一 `main` 工作树实际调用链重新复核了 12 项。SSH、SFTP 和发布的新修正均为源码状态，真实设备、连接及 runner 行为为 **NOT_RUN**。

| ID | 静态结果和残余风险 |
|---|---|
| SSH-01 | **VERIFIED_STATICALLY**。双向 NEWKEYS 后启动认证，回包由当次请求持有。每一跳在指纹接受和连接代际复核后才打开该跳凭据。认证交互、断线时序和换跳待设备验收。 [认证](../../packages/dartssh2/lib/src/ssh_client.dart) · [逐跳与代际](../../pocketops/lib/ssh/workspace.dart) |
| SSH-02 | **FIXED**。保留限额、期限及固定组策略。新增 DH 公共值在转大整数前的字段上限，以及 RSA 主机密钥的模数和指数上限。正在协商的算法和两个方向当前生效的算法分别保存，各自在 NEWKEYS 后启用。重协商切换密码套件的互操作性待验收。 [报文读取](../../packages/dartssh2/lib/src/message/msg_kex_dh.dart) · [传输](../../packages/dartssh2/lib/src/ssh_transport.dart) |
| SSH-03 | **FIXED**。窗口、队列和待答复约束保持生效。创建通道控制器前拒绝零最大分包长度。队列饱和时的资源回收待验收。 [通道分配](../../packages/dartssh2/lib/src/ssh_client.dart) · [收发窗口](../../packages/dartssh2/lib/src/ssh_channel.dart) |
| AND-01 | **VERIFIED_STATICALLY**。单任务 Launcher、初次和后续 Intent 清理及 Flutter 深链接禁用已接入。OEM 任务栈和系统授权返回待验收。 [Manifest](../../pocketops/android/app/src/main/AndroidManifest.xml) · [MainActivity](../../pocketops/android/app/src/main/kotlin/dev/pocketops/candidate/MainActivity.kt) |
| AND-02 | **VERIFIED_STATICALLY**。共享 SAF 入口校验文件提供方、普通文件、大小、期限及回包归属。异常的系统调用返回前仍可能占用文档 worker。 [LocalProfiles](../../pocketops/android/app/src/main/kotlin/dev/pocketops/candidate/LocalProfiles.kt) |
| CI-01 | **FIXED**。独立签名 runner 校验固定工作流、提交、运行与尝试次数，证书按独立指纹核对，签名输出逐项对账构建载荷。签名 runner 使用 Android SDK、JDK 与 OpenSSL，工具链实际字节、环境保护和审批仍需 GitHub 证据。 [交接](../../pocketops/ci/signing-handoff.py) · [签名 APK 核验](../../pocketops/ci/verify-apk.py) |
| CMD-01 | **VERIFIED_STATICALLY**。确认操作登记批准，提交一次性消费，真正发送前核对代际、原文和有效期。关闭连接后远端进程结果仍可能未知。 [审批状态](../../pocketops/lib/ssh/command_approval.dart) · [提交入口](../../pocketops/lib/ssh/workspace.dart) |
| CFG-01 | **VERIFIED_STATICALLY**。原生入口拒绝重复键和深层对象，Dart 再约束配置 schema、账号和端点。系统文档与配置写入的时序待验收。 [原生入口](../../pocketops/android/app/src/main/kotlin/dev/pocketops/candidate/LocalProfiles.kt) · [配置模型](../../pocketops/lib/profiles/profile_store.dart) |
| SFTP-01 | **FIXED**。保留长度、条数和 EOF 核验，v3 DATA 解析必须消费完整报文。真实短读和不同服务端实现待验收。 [DATA 解码](../../packages/dartssh2/lib/src/sftp/sftp_packet.dart) · [SFTP 客户端](../../packages/dartssh2/lib/src/sftp/sftp_client.dart) |
| KEY-01 | **VERIFIED_STATICALLY**。密钥尺寸、格式、RSA 一致性与签名隔离均已定位，凭据回包受代际和逐跳绑定约束。各格式及设备密钥回收待验收。 [解析与签名](../../pocketops/lib/ssh/private_key_credential.dart) · [会话](../../pocketops/lib/ssh/workspace.dart) |
| PRIV-01 | **VERIFIED_STATICALLY**。应用自有的显式复制路径只写入受限选区，并标记系统敏感预览。终端库 OSC、系统剪贴板和输入法行为持续作为设备验收项。 [终端](../../pocketops/lib/terminal/terminal_page.dart) · [Android 桥](../../pocketops/android/app/src/main/kotlin/dev/pocketops/candidate/LocalProfiles.kt) |
| CI-02 | **VERIFIED_STATICALLY**。同一草稿的 APK 和发布后匿名响应均核对完整摘要及大小。真实草稿、审批、不可变 Release 配置和匿名下载均待核验。 [发布检查](../../pocketops/ci/publish-beta.py) |

Keystore 另复核了 AAD、替换前 GCM 回读、原子替换后的密文回读和最后清理旧别名。回读不能确认时保留可恢复的别名。断电、设备锁行为仍需真机证据。 [保管库](../../pocketops/android/app/src/main/kotlin/dev/pocketops/candidate/CredentialVault.kt)

## 供应链与剩余门槛

- **PARTIAL**。29 个 Pub 直接或传递 hosted 锁项、48 个 Maven runtime 锁项、8 个框架/库/Action 固定提交在 OSV 批量查询中未命中。另按历史引擎源码收据查 14 个原生依赖提交，其中 Expat `8e49998f003d693213b538ef765814c7d21abada` 命中 38 个 CVE 编号。命中表示上游版本处在公告范围，候选 APK 的相关链接与可达路径还需核对。公告范围不覆盖未解析构建插件、全部原生工具与厂商组件。五个 GitHub Action SHA 与官方提交及发布标签比对相符。 [OSV 查询规范](https://google.github.io/osv.dev/post-v1-querybatch/) · [Expat 公告例一](https://osv.dev/vulnerability/CVE-2025-59375) · [例二](https://osv.dev/vulnerability/CVE-2026-24515)
- **PARTIAL / BLOCKED**。公开发布已接入 Gradle 严格元数据与字节校验，签名侧核对解析证据与摘要收据。经独立审阅的 Maven 摘要基线尚缺，严格解析、构建与密钥交接均为 `NOT_RUN`。SBOM、第三方许可、对应源码及设备证据仍须通过发布门槛。`libproot.so`、`libproot-loader.so` 和 `fl_build` 按原有规则排除。 [Gradle 依赖校验](https://docs.gradle.org/current/userguide/dependency_verification.html) · [源码与许可门槛](SOURCE_BUNDLE.md)
- **PARTIAL / BLOCKED**。当前 Expat 固定版本为 2.7.1。候选取证逐 ABI 对账 APK 中的 `libflutter.so`、Maven 来源与 AGP 裁剪记录，并在正式对应源码生成前阻断受影响或未复核的引擎。APK 原生验证和产品可达性检查均为 `NOT_RUN`。 [Expat 证据](expat-evidence.md)
- **NEEDS_RUNTIME_VERIFICATION**。已通过主机信任的服务端控制终端与 SFTP 内容。应用未接入远端触发剪贴板或本地动作的回调，固定版本终端解析器的 OSC 分段、系统 IME 与分享行为仍需专项复核。当前传输没有 strict KEX，已知受影响的 ChaCha20 和 CBC-EtM 未进入应用协商列表。 [SSH 边界](ssh-trust.md) · [手工验收](acceptance-matrix.md)
- **NEEDS_RUNTIME_VERIFICATION**。系统 Keyguard 回调、授权窗口、密文持久性、硬件保护等级、任务栈、系统 SAF 提供方、真实签名交接与发布审批仍需隔离设备或授权的托管流程。root、已解锁的前台会话、用户主动分享及拥有相同目的目录权限的主体仍在边界内。
