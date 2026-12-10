# PRoot ELF 溯源

## 已锁定的 Git 对象

审查范围是本地候选仓库可见的 ServerBox 引用和批准基线 `2aa0fbf04f4aba90172ab2a0d1dc5b24854f1e15`。在该范围内，下表路径各有一个 blob 和一次添加，无后续替换、删除或同 blob 的第二个路径。两者均由 [49a736220ba5ca6e551cbeb2a28e11b2e82e3762](https://github.com/LollipopKit/flutter_server_box/commit/49a736220ba5ca6e551cbeb2a28e11b2e82e3762) 在 2026-11-02 引入。

| Git 路径 | blob SHA-1 | 字节 | SHA-256 |
|---|---|---:|---|
| `android/app/src/main/jniLibs/arm64-v8a/libproot.so` | `b18ea920e62e4a34792c0c4df14672cc7522f6e7` | 321784 | `f56f70226f098b4896e406e152ad77706359fd9f6008e2315ce0da08438d51b1` |
| `android/app/src/main/jniLibs/arm64-v8a/libproot-loader.so` | `27f9fb00ccab1d6d06c94388cf915cfacb43707f` | 18296 | `2749e35fd01554387119b02194438d83d679bc781a89b5376ad76fb718411877` |

`git log --all --full-history --find-object=<OID> --name-status` 确认变更，`git cat-file -s` 与 `git cat-file blob` 配合 `shasum -a 256`、`file`、`strings` 核对对象。主程序为动态链接的 AArch64 PIE 可执行文件，解释器为 `/system/bin/linker64`。loader 是静态链接的 AArch64 可执行文件。两者的编译器字符串均指向 Android Clang 19.0.1（LLVM `97a699bf4812a18fb657c2779f5296a4ab2694d2`）。

## 源码线索和证据缺口

- 引入提交的 `packages/fl_tty` gitlink 为 `51be436a2ae527051e0dd883529c5c9a1a8605e3`，批准基线对应 `3258e023d49cadcda116c7bf4fb6de7305524201`。引入提交的 F-Droid 构建先以 NDK `28.2.13676358` 运行 fl_tty 脚本，再由 native-assets hook 使用构建结果。发布工作流也查验 APK 内含这两个入口。 [F-Droid 构建脚本](https://github.com/LollipopKit/flutter_server_box/blob/49a736220ba5ca6e551cbeb2a28e11b2e82e3762/scripts/release/build-fdroid.sh#L89-L101)、[上游工作流](https://github.com/LollipopKit/flutter_server_box/blob/49a736220ba5ca6e551cbeb2a28e11b2e82e3762/.github/workflows/build.yml#L644-L655)。
- 引入时 fl_tty 脚本固定 Termux PRoot `v5.1.107.90`、提交 `894e5789cd982e53d644bb3a13332f1d35e907ac`、Samba talloc `2.4.2` 及后者归档摘要 `85ecf9e465e20f98f9950a52e9a411e14320bc555fa257d87697b7e7a9b1d8a6`。脚本给 `src/extension/ashmem_memfd/ashmem_memfd.c` 加 `<string.h>`，生成 Android talloc 垫片并链接静态库。输出分别来自 PRoot 可执行文件和 `src/loader/loader`。主程序可见 `v5.1.107.90-dirty` 与 talloc-2.4.2 路径，支持这个来源方向。 [当时的 fl_tty 构建脚本](https://github.com/LollipopKit/fl_tty/blob/51be436a2ae527051e0dd883529c5c9a1a8605e3/scripts/build-proot-android.sh)。
- 所查 PRoot 树的 COPYING 列出 STMicroelectronics 及原作者 Cédric Vincent，主程序入口文件标明 GPL-2.0-or-later。talloc C 实现标明适用 LGPL-3.0-or-later，包含 Andrew Tridgell 与 Stefan Metzmacher 的声明。最终需按实际对应文件、补丁、静态链接输入及分发方式审核各自的版权通知、许可证和对应源码义务。 [PRoot COPYING](https://github.com/termux/proot/blob/894e5789cd982e53d644bb3a13332f1d35e907ac/COPYING)、[PRoot 源码头](https://github.com/termux/proot/blob/894e5789cd982e53d644bb3a13332f1d35e907ac/src/cli/proot.c)、[Samba talloc 源码](https://github.com/samba-team/samba/blob/samba-4.22.0/lib/talloc/talloc.c)。
- 对两个已跟踪 ELF 的准确构建输入、完整补丁集、版权持有人集合和适用许可证仍为 **NEEDS_EVIDENCE**。`-dirty` 与工具链字符串无法独立锁定源码状态或可重复对应关系。本轮仅检索证据，历史二进制的分发许可未获清除。

## Android 影响和排除

ServerBox 通过 fl_tty 的 `android_rootfs.dart` 查找两个可执行文件，设置 `PROOT_LOADER` 并进入设备上的本地 rootfs。Flutter 初始化、PocketOps 远端 PTY、SSH、SFTP、Kotlin Keystore 与 SAF 分别沿 [Android 依赖闭包](ANDROID_DEPENDENCY_CLOSURE.md) 中的独立路径。发布快照的 Pub/Gradle、Flutter assets、JNI 与应用源码均未声明 fl_tty、PRoot 或本地 rootfs。未接入会调用这些文件的 Rust FFI。排除使本地 Linux shell 不进入这次发布范围，远端终端和只读管理源文件仍保留。

两枚 ELF、其原仓库历史、fl_tty、对应补丁及本地 shell 构建配置均 **EXCLUDED**。检查独立 Git 对象库和可达对象，拒绝两枚 Git OID、两个 SHA-256、任何受跟踪 ELF 或 JNI 预编译路径。在后续 CI 中对 APK ZIP 路径及 `lib/<abi>/*.so` 的哈希再查，实际 APK 和原生依赖为 **NOT_VERIFIED**。
