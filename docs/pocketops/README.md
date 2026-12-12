# PocketOps Flutter Android

面向个人 Android VPS 和 Linux 管理的独立候选。界面默认简体中文，Android 应用 ID 为 `dev.pocketops.candidate`，与 Kotlin 版 `dev.pocketops` 及 ServerBox `tech.lolli.toolbox` 分开。候选工作目录是 [pocketops/](../../pocketops/)。独立发布线保留批准候选的 Android 源码和上游归属。

- [实施状态与已关闭能力](implementation-status.md)
- [9a901e6 工作树逐文件清单](audit-coverage-9a901e6.tsv) · [本轮问题及修复台账](audit-findings.tsv)
- [历史逐文件清单](audit-coverage.tsv)与两份历史审查报告保留原文。当前状态按本轮清单和源码判断。
- [架构、依赖边界和生命周期](architecture.md)
- [Flutter 界面清单、动效与静态审查范围](frontend.md)
- [安全边界](security-model.md)
- [安全审查与修复台账](security-hardening.md)
- [Expat 源码与 APK 取证](expat-evidence.md)
- [逐跳主机信任](ssh-trust.md)
- [Android 凭据保管](credential-vault.md)
- [命令助手与审批](command-assistant.md)
- [SFTP 只读文件](sftp.md)
- [Linux 与容器管理](linux-docker.md)
- [发布状态](PUBLICATION_STATUS.md)
- [GitHub Actions 与对应源码](SOURCE_BUNDLE.md)
- [Release 构建审查与文件清单](release-build-audit.md)
- [许可及版权](LICENSE_COMPLIANCE.md)
- [上游归属](UPSTREAM_PROVENANCE.md)
- [Android 依赖闭包](ANDROID_DEPENDENCY_CLOSURE.md)
- [Android 工具链与后续验证](toolchain.md)
- [中文手工验收矩阵](acceptance-matrix.md)
- [本地静态审查与修复记录](local-static-audit.md)
- [迁移决策](migration-decisions.md)

添加服务器或预览合并 v1 配置后，单独录入各跳凭据，选择目标和跳板顺序，带外核对每个待核对公钥，再显式重拨。连接成功后可以打开终端、只读文件、命令助手和手动管理查询。配置可按预览导出到本机文档。首次连接步骤见 [项目 README](../../README.md)，托管构建记录与制品分发门槛见 [发布状态](PUBLICATION_STATUS.md)。
