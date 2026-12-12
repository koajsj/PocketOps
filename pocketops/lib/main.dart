import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import 'ui/candidate_home.dart';
import 'ui/workspace_theme.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  LicenseRegistry.addLicense(() async* {
    yield LicenseEntryWithLineBreaks(const [
      'PocketOps',
    ], await rootBundle.loadString('assets/legal/AGPL-3.0.txt'));
    yield LicenseEntryWithLineBreaks(const [
      'dartssh2 · bcrypt',
    ], await rootBundle.loadString('assets/legal/dartssh2-bcrypt-NOTICES.txt'));
    final materialIconsLicense = await rootBundle.loadString(
      'assets/legal/material-icons-svg.APACHE-2.0.txt',
    );
    yield LicenseEntryWithLineBreaks(
      const ['Google Material Icons SVG'],
      'Google Material Icons SVG · Apache-2.0\n'
      'https://github.com/google/material-design-icons/\n\n'
      'PocketOps 保留上游矢量源文件，由 SVG 转换为 Dart 绘制路径。\n\n'
      '$materialIconsLicense',
    );
  });
  runApp(const PocketOpsCandidate());
}

class PocketOpsCandidate extends StatelessWidget {
  const PocketOpsCandidate({super.key});

  static final _light = workspaceTheme(Brightness.light);
  static final _dark = workspaceTheme(Brightness.dark);

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'PocketOps',
    locale: const Locale('zh', 'CN'),
    supportedLocales: const [Locale('zh', 'CN')],
    localizationsDelegates: GlobalMaterialLocalizations.delegates,
    themeAnimationDuration: WorkspaceMotion.duration(
      context,
      WorkspaceMotion.panel,
    ),
    themeAnimationCurve: WorkspaceMotion.curve,
    theme: _light,
    darkTheme: _dark,
    home: const CandidateHome(),
  );
}
