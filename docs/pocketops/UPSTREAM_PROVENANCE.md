# 上游源码与独立历史

| 对象 | 固定标识 |
|---|---|
| ServerBox 仓库 | [LollipopKit/flutter_server_box](https://github.com/LollipopKit/flutter_server_box) |
| 批准迁移基线 | [2aa0fbf04f4aba90172ab2a0d1dc5b24854f1e15](https://github.com/LollipopKit/flutter_server_box/tree/2aa0fbf04f4aba90172ab2a0d1dc5b24854f1e15) |
| 稳定版对照 | [v1.0.2072](https://github.com/LollipopKit/flutter_server_box/tree/v1.0.2072) · `e73642655e872853cd9b8afeae50963ecc5c5850` |
| PocketOps 候选 | `flutter-candidate` · `a58ca5ebc73605df48c36c0fa12ab03628563e98`，另含 PocketOps 迭代 `a49c2f14b127c24f345ea0b9b1f7f8d2ded8ae2e` |
| 独立发布线 | 本仓库 `main`。该历史最初发布于 `flutter-release`，仅有一个无父提交，与 Kotlin 和 ServerBox 分属独立历史 |
| 历史归属 | ServerBox 原 README 的许可署名为 lollipopkit 和所有贡献者。保持原 [AGPL v3 许可文本](../../LICENSE)，SHA-1 Git blob 为 `bae94e189e62df1b8d5bd11435d954b25bee9d7b` |

## 复制范围和修改说明

2026-12-10 按批准候选提交导出 `pocketops/`、产品技术文档及单一 Android workflow。候选目录和文档为 PocketOps 新增路径，原 ServerBox 产品入口、根 Flutter/Rust 工程、桌面/网页、Monitor、App Agent、AI/MCP、CI、发版脚本、CLA 和其他平台素材均排除。保留上游历史供本地审计的两个项目继续独立保存。

上游根文件仅原样保留 `LICENSE`，无上游应用源码文件在此处改写。候选应用的终端使用 ServerBox 同一版本的 xterm_plus，系统摘要使用同类 procfs 字段。保留候选 Kotlin 迁移所得原生平台集成及离线命令目录，未复制旧 Kotlin 工作树和未提交修改。使用 PocketOps 图标及名称，ServerBox 名称只作来源归属。

发布快照从候选导出后更新了 README、文档、GitHub 工作流、`pocketops/ci/` 中的历史/源码/制品核验及归档流程。应用层变更限 Android/PocketOps 显示名称、中文关于入口、AGPL 与 bcrypt 通知注册。上述差异对应独立根提交。后续发布冲刺的 SSH 变更记录于 [SSH 信任与凭据](ssh-trust.md)。嵌入依赖的本地修改见下节。 [许可和通知](LICENSE_COMPLIANCE.md)。

## Gitlink 迁移

候选的全部 11 个固定引用和去向见 [子模块清单](submodule-manifest.tsv)。唯一导入的是 [dartssh2 固定提交](https://github.com/LollipopKit/dartssh2/tree/57603cc503dcaf28b9bcf9b1dd8ea8c4803b400d) 的 `lib/`、`pubspec.yaml`、`LICENSE`，导出为 91 个普通源文件。该提交没有递归 Gitlink。PocketOps 于 2026-12-10 对其中五个文件应用本地 MIT 许可修改，严格绑定 RSA/ECDSA 协商验签、在发送 exec 前复核审批、接收早到退出状态、丢弃断线后返回的密码回调、等待通道关闭确认，并让 SFTP 在读目录提前结束和通道终止时回收句柄、结束握手及等待请求。2026-12-11 补充私钥一致性验证、SSH 重协商发送限额及 SFTP 单包限额。本轮安全审查补充认证和重协商状态、接收窗口、待处理输出和 SFTP 回复限制。交叉复核补充 DH 输入、RSA 主机密钥、重协商分向密钥切换、通道发送进度和 SFTP DATA 长度边界。累计 11 个文件有本地修改，其余 80 个文件维持纳入时的字节。 [逐文件 SHA-256](dartssh2-source.sha256) 和 [第三方通知](../../THIRD-PARTY-NOTICES.txt) 随项目交付。排除其媒体、RFC、测试夹具、示例、开发与 CI 配置。发布树无 Git 子模块初始化步骤。

未初始化的 `fl_build`、其余 9 个 Gitlink 对应源、两枚 [PRoot ELF](BINARY_PROVENANCE.md) 和历史 Git 对象均排除。依赖来源与声明见 [Android 闭包](ANDROID_DEPENDENCY_CLOSURE.md)，固定工具链与验证状态见 [源归档](SOURCE_BUNDLE.md)。
