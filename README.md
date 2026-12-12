# PocketOps

[![PocketOps Android CI](https://github.com/koajsj/PocketOps/actions/workflows/pocketops-android.yml/badge.svg?branch=main)](https://github.com/koajsj/PocketOps/actions/workflows/pocketops-android.yml)

PocketOps 是面向 Android 的 SSH 工作台，用手机连接 VPS 或 Linux 主机，使用终端、下载文件和查看系统状态。界面默认使用简体中文。本仓库维护 Flutter 版源码。

## 下载与发布状态

**源码已公开，安装包尚未发布。** 完成正式签名核验、隔离安全验收、第三方许可与对应源码审查及独立审批后，GitHub Releases 将提供独立的 `app-release.apk`。在手机上下载并打开这一份文件即可进入 Android 安装界面。需要校验下载时，可查看同一发行版附带的 `SHA256SUMS`。 [Releases](https://github.com/koajsj/PocketOps/releases) · [发布状态](docs/pocketops/PUBLICATION_STATUS.md)

应用要求 Android 9（API 28）及以上，构建目标为 `arm64-v8a` 和 `x86_64`。应用 ID 为 `dev.pocketops.candidate`，可与原 Kotlin 版分别安装。原生 Keystore、中文输入和各设备的兼容性仍需实机验收。 [设备验收矩阵](docs/pocketops/acceptance-matrix.md)

## 功能

| 功能 | 当前范围 |
| --- | --- |
| SSH 与跳板 | 支持用户名加密码、用户名加私钥文件，以及最多四台跳板。每跳先核对主机公钥，再请求该跳的凭据。新私钥在轮换前先本地核验，凭据由 Android Keystore 加密保存。 |
| 多会话终端 | 同一连接最多打开三个终端，每个终端有独立会话、滚动缓冲和输入草稿。支持真实 Tab 和常用终端按键。 |
| 只读 SFTP | 浏览、排序和预览 UTF-8 文本。单文件下载上限 32 MiB，保存到用户选择的本机目录，并回读校验。目录超过 1,000 项会标记截断。 |
| 离线命令助手 | 内置 38 个中文模板，支持收藏、草稿及按需 Bash 补全。执行前审阅目标、账号和命令，使用一次性审批提交。 |
| Linux 与容器 | 手动查看 CPU、内存、磁盘、进程、systemd、Docker 和 Podman 的只读快照，可从当前列表查看单个进程或容器的有限详情。 |
| 配置与诊断 | 预览并合并或导出连接配置。凭据和主机信任需在新设备上重建。脱敏诊断可以先预览，再由用户复制。 |

SFTP 上传与编辑、服务和容器变更、后台监控、自动重连和命令重放均未启用。 [安全边界](docs/pocketops/security-model.md) · [实施状态](docs/pocketops/implementation-status.md)

## 第一次连接

1. 设置 Android 系统屏幕锁。在 PocketOps 中选择 **添加服务器**，填写主机、端口和 SSH 用户名，选择 **密码** 或 **SSH 私钥**。
   - 密码认证直接录入服务器账号的 SSH 密码。
   - 私钥认证点 **选择私钥文件**。支持 OpenSSH Ed25519、RSA、ECDSA，以及未加密的 RSA PKCS#1 和 EC SEC1 PEM。文件可以是 `.pem`、`.key` 或无扩展名。加密 OpenSSH 私钥需输入口令，配套 `.pub` 可选。请预先在对应服务器账号上授权该用户公钥。
2. 可按名称、分组、地址或账号搜索服务器。选定目标后，在列表上方查看 SSH 路径并点 **连接**。需要跳板时，先把各跳添加为独立的服务器配置，再按实际顺序选择 **追加跳板**。
3. 首次连接或主机公钥变化时，当前连接会停止。通过服务器控制台或管理员等独立渠道取得对应主机的公钥（`.pub`），在应用中核对。核对成功后重新点 **连接**。
4. 连接成功后，按需进入终端、文件、命令助手或管理页。如果助手显示 **结果未知**，先在服务器上核对实际状态，再决定是否重试。

[主机公钥核对](docs/pocketops/ssh-trust.md) · [凭据格式和设备授权](docs/pocketops/credential-vault.md) · [SFTP 下载与取消](docs/pocketops/sftp.md)

## 界面与操作

窄屏从底部切换工作区，宽屏从侧边切换。软键盘打开时导航会收起。服务器行的“已选”只表示当前目标，连接状态见列表上方。右上角工作区选项提供脱敏诊断、关于与许可证。

连接后可从服务器页打开终端。**粘贴到草稿** 会先暂存单行文本，检查后点 **发送文本**（窄屏为 **发送**），不会附加回车。文件页区分选择保存位置、传输、回读校验和取消。Android 返回键会先退出文件预览，再从工作区返回服务器页。[界面清单与交互说明](docs/pocketops/frontend.md)

## 开发与验证

- [`pocketops/`](pocketops/) 保存 Flutter 应用、Android Kotlin 平台代码及依赖锁。
- [`packages/dartssh2/`](packages/dartssh2/) 保存固定版本的 SSH 库源码及其许可。
- [`docs/pocketops/`](docs/pocketops/) 收录架构、安全、验收及发布文档。
- [`PocketOps Android Release`](.github/workflows/pocketops-android.yml) 在 GitHub 托管 runner 上处理 `main`。匹配路径的推送只触发静态检查和未签名 Release 构建。签名需单独手动触发并满足交接条件。README 和常规文档变更跳过构建。验收、独立审批及公开 APK 的交接见 [构建与对应源码](docs/pocketops/SOURCE_BUNDLE.md)。

提交问题时可提供版本、Android 版本、复现步骤、预期与实际结果。构建问题附上 Actions 运行链接和失败步骤。请先遮盖地址、账号、指纹、凭据及远端输出中的敏感信息。 [GitHub Issues](https://github.com/koajsj/PocketOps/issues)

## 许可证与致谢

PocketOps 按 GNU AGPL-3.0 分发。Flutter 发布线基于 ServerBox 候选迁移，保留 LollipopKit 和上游贡献者的归属。嵌入的 dartssh2 及其他第三方组件遵循各自许可证。 [项目许可证](LICENSE) · [第三方通知](THIRD-PARTY-NOTICES.txt) · [上游来源](docs/pocketops/UPSTREAM_PROVENANCE.md) · [许可与对应源码](docs/pocketops/LICENSE_COMPLIANCE.md)
