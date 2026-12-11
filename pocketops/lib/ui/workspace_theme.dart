import 'package:material_ui/material_ui.dart';

import 'workspace_icon.dart';

ThemeData workspaceTheme(Brightness brightness) {
  final colors = ColorScheme.fromSeed(
    seedColor: const Color(0xff185db7),
    brightness: brightness,
  );
  return ThemeData(
    colorScheme: colors,
    useMaterial3: true,
    materialTapTargetSize: MaterialTapTargetSize.padded,
    actionIconTheme: ActionIconThemeData(
      backButtonIconBuilder: (_) =>
          const WorkspaceIcon(WorkspaceGlyph.arrowBack),
      closeButtonIconBuilder: (_) => const WorkspaceIcon(WorkspaceGlyph.close),
      drawerButtonIconBuilder: (_) => const WorkspaceIcon(WorkspaceGlyph.menu),
      endDrawerButtonIconBuilder: (_) =>
          const WorkspaceIcon(WorkspaceGlyph.menu),
    ),
    appBarTheme: AppBarThemeData(
      backgroundColor: colors.surface,
      foregroundColor: colors.onSurface,
      scrolledUnderElevation: 0,
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: colors.surfaceContainer,
      indicatorColor: colors.secondaryContainer,
      labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
    ),
    navigationRailTheme: NavigationRailThemeData(
      backgroundColor: colors.surfaceContainerLow,
      indicatorColor: colors.secondaryContainer,
      useIndicator: true,
    ),
    inputDecorationTheme: InputDecorationThemeData(
      filled: true,
      fillColor: colors.surfaceContainerLow,
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
    ),
  );
}
