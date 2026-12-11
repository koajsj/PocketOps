# Expat 对应源码与 APK 证据

Flutter 3.50.1 的 Android Release Maven 工件固定到引擎 `4d35714800b9266b6693a58e1225ecd7e9e45ed7`。引擎 `DEPS` 将 Expat 固定到 `8e49998f003d693213b538ef765814c7d21abada`，该版本头文件声明为 `2.7.1`。以该提交查询 OSV，2026-12-11 返回 38 个 CVE。命中范围包括不同构建配置及 `xmlwf` 工具。单条 CVE 是否适用于 Android 产品路径需要核对实际编译和调用证据。Flutter 3.50.3 与 3.51.0-0.3.pre 的引擎 `DEPS` 仍固定同一 Expat 提交。 [引擎 DEPS](https://github.com/flutter/flutter/blob/4d35714800b9266b6693a58e1225ecd7e9e45ed7/DEPS#L498) · [Expat 版本](https://github.com/libexpat/libexpat/blob/8e49998f003d693213b538ef765814c7d21abada/expat/lib/expat.h#L1069) · [OSV 提交查询](https://google.github.io/osv.dev/post-v1-query/) · [3.50.3 引擎 DEPS](https://github.com/flutter/flutter/blob/95122026668d749d712dbdb069255e7385e5029f/DEPS#L498) · [3.51.0-0.3.pre 引擎 DEPS](https://github.com/flutter/flutter/blob/e98d27d956eb75479e4677bcc651a3d8f0b7eb91/DEPS#L498)

Android Release 的上游 GN 参数启用 Expat。Flutter 的 Skia 下有 Android 字体 XML 和通用 XML 解析入口。已查到 Skia 对 Android 系统、厂商和产品字体 XML 的读取，以及 XMP 转入 Skia XML 解析器的源码路径。应用 SFTP 预览读取的是有界文本。实际 APK 是否存在其他可接收不受信任图像的路径，仍需独立核对每个 ABI 的链接与调用图。 [上游 GN 入口](https://github.com/flutter/flutter/blob/4d35714800b9266b6693a58e1225ecd7e9e45ed7/engine/src/flutter/tools/gn#L475) · [Flutter Skia 构建图](https://github.com/flutter/flutter/blob/4d35714800b9266b6693a58e1225ecd7e9e45ed7/engine/src/flutter/skia/BUILD.gn#L619) · [字体解析](https://github.com/google/skia/blob/0e5d8d1be81b22f5529a41cf4810dd89b63527ba/src/ports/SkFontMgr_android_parser.cpp#L728) · [XMP 解析](https://github.com/google/skia/blob/0e5d8d1be81b22f5529a41cf4810dd89b63527ba/src/codec/SkXmp.cpp#L639) · [XML 解析](https://github.com/google/skia/blob/0e5d8d1be81b22f5529a41cf4810dd89b63527ba/src/xml/SkXMLParser.cpp#L165)

`expat-evidence.py` 只读取本次 APK、APK 检查报告和已存在的构建输入。报告绑定提交、APK、载荷及证书摘要，逐个 ELF 核对字节。对于两种 ABI 的 `libflutter.so`，通过对应 Maven 工件和 AGP 裁剪前后记录确认来源。报告附动态库名称和 Expat 特征字符串，作为补充证据。裁剪、内联和静态链接均可能隐藏这些标记。现有 Flutter 通知台账已记录固定 Expat 源中的原始 COPYING 和文件级通知。有本次源码收据时，另登记 Expat 源树和 COPYING 摘要。 [Flutter 通知台账](flutter-notice-source-evidence.tsv#L222)

公开门槛使用 `--enforce`。当前先依据已知受影响源修订阻断，APK 字节或 ABI 工件来源对不齐时记录链接未证实。未知引擎固定值需要重新审查。解除阻断需要以两套 ABI 的实际 APK 确认已审查的引擎、Expat 修订、分析依据及对应源码。当前还没有本轮 APK，候选签名产物检查与应用输入可达性为 `NOT_RUN`。

## 证据层级

| 层级 | arm64-v8a 与 x86_64 的共同结论 | 后续核验 |
|---|---|---|
| 源码与编译入口 | **VERIFIED_STATICALLY**。固定源修订包含 Expat 2.7.1，许可为 MIT。COPYING 保留 Thai Open Source Software Center Ltd、Clark Cooper（1998–2000）及 Expat maintainers（2001–2025）声明。Android GN 将 Expat 接入 Skia。 | 使用引擎 DEPS 固定提交的源树。版本字符串相同的独立上游发布标签使用不同提交。 [固定 COPYING](https://github.com/libexpat/libexpat/blob/8e49998f003d693213b538ef765814c7d21abada/expat/COPYING) |
| 静态链接 | **NEEDS_REMOTE_VERIFICATION**。构建依赖及解析字符串能提供方向。 | 对同一 APK 的两个 ABI 获取实际链接对象或 map、未裁剪符号到裁剪后 ELF 的对应关系、引擎编译定义和摘要。 |
| 动态链接与 APK 纳入 | **NEEDS_REMOTE_VERIFICATION**。缺少单独的 `libexpat.so` 只说明该名称的条目未出现。 | 按两个 ABI 核对完整 APK 原生清单、每项 `DT_NEEDED`、引擎 JAR 的 `lib/<ABI>/libflutter.so` 与 AGP 裁剪记录。 [上游 JAR 装配](https://github.com/flutter/flutter/blob/4d35714800b9266b6693a58e1225ecd7e9e45ed7/engine/src/build/android/gyp/create_flutter_jar.py#L52) |
| 应用输入可达性 | **NEEDS_REMOTE_VERIFICATION**。SFTP 预览接受有界 UTF-8 文本。Skia 字体与图像元数据入口的实际路径仍待核对。 | 把 APK 内的解析器和启用配置与应用图像、系统字体和平台输入逐条对账。使用隔离环境、合成正常样本及同一签名 APK，逐条判断公告的适用构建范围。 |

归档取证将实际源树摘要与既有固定台账对账，并记录观察到的 COPYING 原始摘要。当前发布策略对已知受影响、ABI 来源未证实以及未复核的引擎均保持 **BLOCKED**。未来采用已复核引擎时，发布策略也需要更新为对应的固定证据。
