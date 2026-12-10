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
  });
  runApp(const PocketOpsCandidate());
}

class PocketOpsCandidate extends StatelessWidget {
  const PocketOpsCandidate({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'PocketOps',
    locale: const Locale('zh', 'CN'),
    supportedLocales: const [Locale('zh', 'CN')],
    localizationsDelegates: GlobalMaterialLocalizations.delegates,
    theme: workspaceTheme(Brightness.light),
    darkTheme: workspaceTheme(Brightness.dark),
    home: const CandidateHome(),
  );
}
