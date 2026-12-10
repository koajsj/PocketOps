# 公开发布状态

**BLOCKED · 2026-12-10。独立源码与本地根历史可供审核，APK 分发须关闭下列门槛。**

| 门槛 | 状态 | 实际证据及缺口 |
|---|---|---|
| 单一发布路线 | CLEARED | 仅新工作区的 `flutter-release`。独立根的文件来自批准源范围，原两仓库不迁移、不改写。详见 [上游归属](UPSTREAM_PROVENANCE.md) |
| 历史 ELF Git 排除 | CLEARED / EXCLUDED | 以 Git blob ID、SHA-256 和源码清单对账。准确的二进制对应源仍待取证，真实 APK 路径和 ELF 待远端核验。详见 [ELF 报告](BINARY_PROVENANCE.md) |
| 历史 48 项 | EXCLUDED | 48 条逐项排除。未知的上游权利记录仍为 NEEDS_EVIDENCE。详见 [许可矩阵](legacy-license-dispositions.csv) |
| Android 声明范围 | PARTIAL | 原有安全和主要产品调用链的源码保留。当前是 Flutter + Dart SSH + Kotlin 平台桥。依赖锁、Maven/AAR、引擎、字体和原生实际闭包未认证。详见 [Android 闭包](ANDROID_DEPENDENCY_CLOSURE.md) |
| Flutter + Rust | BLOCKED | 批准候选没有生产 Rust/FRB 通路。需选定一个实际集成组件，完成其精确 Cargo 源码、锁、许可证和 ABI 后再并入此发布线，或明确调整该发布门槛 |
| 第三方许可与对应源码 | PARTIAL / BLOCKED | 本地固定许可、原文和归属已提供，dartssh2 已逐文件嵌入。缺实际解析的完整第三方来源、审核通知、SBOM 与对应源码记录。详见 [许可](LICENSE_COMPLIANCE.md) |
| 远端工作流 | PARTIAL / NOT_VERIFIED | 配置已移植到独立历史。APK、签名、ABI、16 KiB、复现、归档和运行安全均无执行结果。详见 [远端流程](SOURCE_BUNDLE.md) |

## 原项目保护

- Kotlin `main` / `2a45fd5eddf2a5681bce4a7b6e873295073b7d95`。远端 `origin=https://github.com/koajsj/PocketOps.git`。32 个已跟踪未暂存修改、14 个未跟踪文件，暂存为空。
- Flutter `flutter-candidate` / `a58ca5ebc73605df48c36c0fa12ab03628563e98`。远端 `upstream=https://github.com/LollipopKit/flutter_server_box.git`。主工作树干净，递归 11 个引用、10 个初始化且工作树干净，`fl_build` 保持未初始化。
- 前后保护快照比对覆盖路径、权限模式、改动文件的内容摘要、状态、索引、staged/unstaged 差异、分支、HEAD、远端与子模块状态。历史固定源通过只读 Git 导出。
- 本轮保护快照的前后 SHA-256 均为 `0600ee275e24001383803349fe0b083d69e18da54ac5ebbd14b050e2fde9019c`。

## 静态核对

- 对照固定 dartssh2 Git blob 核对了 91 个文件的字节和清单。5 个原生 Kotlin 文件和 16 个 Dart 文件与候选一致。两个 Dart 入口及 Android Manifest 的差异限应用名称和法律声明。
- `git diff --check`、`git diff --cached --check` 和源码扫描覆盖独立发布树。dartssh2 的原始行尾按 Git 对象保留。对 3 份 YAML、4 份 XML、4 个 Python 文件做静态解析，核对 4 个 Shell 脚本与 23 个 workflow run 模块的 Bash 语法。核对 48 条旧记录、42 条源码许可清单、11 个原 Gitlink 去向。
- Dart 分析、依赖解析、应用构建、Rust、Gradle、GitHub Actions、归档生成、APK、签名、测试和设备验证均为 **NOT_RUN**。

## 待授权的首验

先决定并闭合 Rust 架构门槛，再授权同一独立分支的首次 GitHub-hosted 依赖解析与 Debug 构建。使用真实图、许可证和 APK 内实际 native/asset 清单完成审查，并以 [中文验收矩阵](acceptance-matrix.md) 走隔离 SSH、SAF、Keystore 和终端验收。仅当实际依赖、归属、对应源和运行证据齐备时才考虑标签或 Release。
