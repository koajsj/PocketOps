# Android 凭据保管

[CredentialVault.kt](../../pocketops/android/app/src/main/kotlin/dev/pocketops/candidate/CredentialVault.kt) 负责 Android 原生授权和加密。上游 FlutterSecureStorage 与 SQLite 整库加密可作为后续存储参考，当前候选使用每条凭据独立 Android Keystore 密钥。账号配置与公钥身份作为非秘密元数据。密码或私钥正文以密文保存，独立于配置。

| 项 | 当前边界 |
|---|---|
| 格式和 AAD | 版本 1 JSON 加密记录，`AES/GCM/NoPadding`，256 位密钥，Android 提供随机 96 位 nonce，128 位标签。AAD 绑定版本、档案 ID、主机、端口、账号、认证方式、别名和独立公钥。 |
| 密钥更新与删除 | 签名无关的安装专属命名空间 `pocketops.candidate.ssh.v1.<id>.<revision>`。先新建 alias，加密并原子切换密文，再清理同 ID 的历史 alias。清理失败可重试，卸载删除应用 UID 的别名。崩溃后尚未清理的别名不再关联可用密文。 |
| 设备授权 | 保存与读取均要求显式系统锁屏凭据。API 30+ 配置设备凭据 30 秒密钥授权，API 28/29 使用旧版 Keystore 超时参数。平台回调过期、锁屏、密钥永久失效、验证标签失败均阻止凭据发出，需修复设备锁或重新录入。 |
| 秘密驻留 | 首次录入经过 Flutter 输入桥与原生平台通道。拨号时只有通过逐跳信任才能申请读取。Dart 凭据桥为 Flutter 只读回包创建独立可写字节，SSH 认证完成读取或收到已作废回包时清零该字节缓冲。密码字符串、平台消息和私钥库对象的回收受运行时管理。 |
| 已启用格式 | 密码及 OpenSSH Ed25519、RSA、ECDSA 用户私钥，后者须另外录入对应 `.pub`。可选私钥口令和 PEM 使用同一 Keystore 密文记录，既有纯 PEM 记录保持可读。RSA 签名仅使用 SHA-2，RSA 密钥最少 2048 位。加密 OpenSSH 密钥仅接受 bcrypt 且轮数为 1–64，过高轮数会拒绝，避免无界解密计算。PKCS#1/SEC1、PKCS#8、生物识别与硬件保护级别证明仍未启用。各私钥格式的设备覆盖见手工验收矩阵。 |

凭据切换在 `AtomicFile.finishWrite` 返回后保留新 Keystore alias。回读失败会提示结果未知。新密文经回读确认后才清理旧 alias。清理失败时保留已保存的新凭据，并在下次更换或移除时重试。中断和设备实现的持久性仍需设备验收。

移除档案先将档案从本地连接列表撤掉，并在同一笔配置写入登记待清理 ID。随后删除该 ID 的私有密文和 Keystore alias。清理未完成的 ID 持久保留，下次读取配置或手动重试时继续。已完成清理后才从登记中移除该 ID。主机信任记录及便携导出格式按原契约保留。

禁用备份，围绕凭据、配置和临时文件使用私有沙箱，终端与诊断不上报。独立安装与旧 Room、旧 Keystore alias 和旧应用数据分开。录入 PEM 需明确点击读取剪贴板，保留换行，页面只显示读取状态。原始剪贴板及键盘受 Android 和输入法控制，需要设备验收。

## 托管模拟器验收

GitHub Actions 使用候选 APK、API 36 的 16 KiB 模拟器和绑定在 runner 回环地址的临时 OpenSSH 服务。设备操作通过应用界面、Android 锁屏确认页和合成账号完成。验收报告按 APK 哈希记录配置和凭据保存、主机信任顺序、取消授权、进程重启、凭据轮换、设备锁移除并重新设置后旧凭据无法认证，以及凭据删除。界面错误无法独立区分密钥永久失效和其他读取错误，失效原因仍未验证。可检查模拟器私有数据时，报告另记两次保存观察到的随机 nonce、凭据密文的 UID 归属及 GCM 认证标签破坏后的阻断。可用只读 Keystore2 查询时，报告确认应用 UID 的别名归属、轮换及删除后的别名状态。无法读取私有密文或 Keystore2 时，这些项目显示 NOT_RUN 或 PARTIAL。运行过程结束只表示已执行检查通过，整体覆盖保持 PARTIAL。`hostedMandatory=VERIFIED` 要求 Debug 包上的设备检查、私有密文检查、Keystore2 别名检查及解密调用观察均通过。Release 包或设备缺少这些观察时标记 `REQUIRES_SAME_COMMIT_DEBUG`，必须核对同一提交的 Debug 托管验收报告，缺失则阻断发布。[Keystore2 数据库定义](https://android.googlesource.com/platform/system/security/+/refs/heads/master/keystore2/src/database.rs)

Debug APK 的原生解密入口记录无数据的固定事件，验收按应用 PID 统计调用次数；非 Debug APK 仍通过真实 SSH 认证和系统授权检查，但没有该调用计数。验收还检查主导航、系统软键盘、终端光标编辑、粘贴审阅、ASCII 字节和 PTY 调整尺寸。中文组合输入与非 ASCII UTF-8、实体键盘、硬件保护级别证明、OEM 生命周期和实际系统备份或迁移需单独设备验收。
