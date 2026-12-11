# PocketOps Flutter Android Beta

适用于 Android 9（API 28）或更高版本的 arm64 与 x86_64 设备。应用 ID 为 `dev.pocketops.candidate`，可与 Kotlin 版并存。

- SSH 逐跳核对公钥，最多四台跳板。密码和支持的 OpenSSH 私钥由 Android Keystore 保护。
- 同一连接可打开三路终端。中文命令助手提供离线模板、向导、草稿与一次性审批。
- SFTP 支持目录浏览、UTF-8 只读预览和单文件下载。较大目录会标明截断，下载上限 32 MiB。
- Linux、systemd、Docker 和 Podman 面板提供当前连接下的手动只读快照。远端权限与工具决定可用查询。
- 连接配置支持非秘密 JSON 合并与导出。导入后需要重新核对主机并录入凭据。

结构化 Bash 补全支持命令名及简单路径，包括单引号包裹的部分含空格路径。交互终端可使用远端 Shell 自己的 Tab。文件写入、服务及容器变更按钮、后台监控和自主执行保持关闭。物理设备上的中文 IME、Keystore 硬件行为以及不同设备的 16 KiB 安装情况需要另行验证。已执行的验证以该版本随附证据为准。

下载 `pocketops-release-signed.apk` 与 `SHA256SUMS`，核对 APK 的 SHA-256 后，通过 Android 安装界面确认。公开 Beta 使用正式发布证书，采用不可调试的 Release AOT 构建。Android 要求原地升级使用同一证书。已安装的临时签名体验版可能需要卸载。卸载前可导出非秘密配置，凭据及主机信任需重新建立。

对应源码、组件许可、许可证正文和清单均随本预发行版下载。项目采用 GNU AGPL v3，各第三方组件的许可及版权见随附通知。 [项目源码](https://github.com/koajsj/PocketOps) · [发布与许可证资产](https://github.com/koajsj/PocketOps/releases)

## 随包验证
