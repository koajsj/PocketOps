import 'package:material_ui/material_ui.dart';

import 'workspace_icon.dart';

abstract final class WorkspaceSpace {
  static const xs = 4.0;
  static const sm = 8.0;
  static const md = 12.0;
  static const lg = 16.0;
  static const xl = 24.0;
  static const page = EdgeInsets.all(lg);
}

abstract final class WorkspaceShape {
  static const small = BorderRadius.all(Radius.circular(8));
  static const control = BorderRadius.all(Radius.circular(12));
  static const panel = BorderRadius.all(Radius.circular(16));
  static const dialog = BorderRadius.all(Radius.circular(20));
  static const sheet = BorderRadius.vertical(top: Radius.circular(24));
}

abstract final class WorkspaceMotion {
  static const fast = Duration(milliseconds: 120);
  static const control = Duration(milliseconds: 180);
  static const panel = Duration(milliseconds: 220);
  static const page = Duration(milliseconds: 260);
  static const curve = Cubic(0.22, 1, 0.36, 1);

  static Duration duration(BuildContext context, Duration normal) =>
      MediaQuery.disableAnimationsOf(context) ? Duration.zero : normal;

  static AnimationStyle dialog(BuildContext context) =>
      MediaQuery.disableAnimationsOf(context)
      ? AnimationStyle.noAnimation
      : const AnimationStyle(
          curve: curve,
          duration: control,
          reverseDuration: fast,
        );
}

abstract final class WorkspaceType {
  static const mono = TextStyle(fontFamily: 'monospace', letterSpacing: 0);

  static TextStyle _style(double size, double height, FontWeight weight) =>
      TextStyle(
        fontSize: size,
        height: height,
        fontWeight: weight,
        letterSpacing: 0,
      );

  static TextTheme get scale => TextTheme(
    displaySmall: _style(32, 1.2, FontWeight.w600),
    headlineMedium: _style(26, 1.25, FontWeight.w600),
    headlineSmall: _style(22, 1.3, FontWeight.w600),
    titleLarge: _style(20, 1.3, FontWeight.w600),
    titleMedium: _style(16, 1.4, FontWeight.w600),
    titleSmall: _style(14, 1.4, FontWeight.w600),
    bodyLarge: _style(16, 1.5, FontWeight.w400),
    bodyMedium: _style(14, 1.5, FontWeight.w400),
    bodySmall: _style(13, 1.45, FontWeight.w400),
    labelLarge: _style(15, 1.3, FontWeight.w600),
    labelMedium: _style(13, 1.4, FontWeight.w500),
    labelSmall: _style(12, 1.4, FontWeight.w500),
  );
}

enum WorkspaceTone {
  neutral,
  info,
  success,
  warning,
  error;

  WorkspaceGlyph get icon => switch (this) {
    success => WorkspaceGlyph.checkCircleOutline,
    warning => WorkspaceGlyph.warningAmberRounded,
    error => WorkspaceGlyph.errorOutline,
    _ => WorkspaceGlyph.infoOutline,
  };

  Color color(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final dark = colors.brightness == Brightness.dark;
    return switch (this) {
      neutral => colors.onSurfaceVariant,
      info => colors.primary,
      success => dark ? const Color(0xff72dfbe) : const Color(0xff00634e),
      warning => dark ? const Color(0xffffcc80) : const Color(0xff814400),
      error => colors.error,
    };
  }
}

ThemeData workspaceTheme(Brightness brightness) {
  final dark = brightness == Brightness.dark;
  Color pair(int light, int night) => Color(dark ? night : light);
  final colors =
      ColorScheme.fromSeed(
        seedColor: const Color(0xff185db7),
        brightness: brightness,
      ).copyWith(
        primary: pair(0xff125cb0, 0xff9acaff),
        onPrimary: pair(0xffffffff, 0xff002f59),
        secondary: pair(0xff415772, 0xffb7c9e0),
        onSecondary: pair(0xffffffff, 0xff132e48),
        secondaryContainer: pair(0xffe3edf8, 0xff273a50),
        onSecondaryContainer: pair(0xff143b61, 0xffdbeaff),
        surface: pair(0xfff3f6f9, 0xff101214),
        surfaceContainerLowest: pair(0xffffffff, 0xff0a0c0e),
        surfaceContainerLow: pair(0xffffffff, 0xff191c20),
        surfaceContainer: pair(0xffeaf0f5, 0xff202429),
        surfaceContainerHigh: pair(0xffe3eaf1, 0xff282d33),
        surfaceContainerHighest: pair(0xffdce4ec, 0xff32383f),
        onSurface: pair(0xff142336, 0xfff0f3f7),
        onSurfaceVariant: pair(0xff485b6e, 0xffb7c3d1),
        outline: pair(0xff728294, 0xff8d9caa),
        outlineVariant: pair(0xffd4dfe9, 0xff353e48),
        error: pair(0xffaa2233, 0xffffb4b6),
        onError: pair(0xffffffff, 0xff610018),
      );
  const control = RoundedRectangleBorder(borderRadius: WorkspaceShape.control);
  const input = OutlineInputBorder(borderRadius: WorkspaceShape.control);
  final disabled = pair(0xff58687a, 0xffa1abb9);
  final buttons = ButtonStyle(
    shape: const WidgetStatePropertyAll(control),
    minimumSize: const WidgetStatePropertyAll(Size(48, 48)),
    animationDuration: WorkspaceMotion.fast,
    foregroundColor: WidgetStateProperty.resolveWith<Color?>(
      (states) => states.contains(WidgetState.disabled) ? disabled : null,
    ),
  );
  return ThemeData(
    colorScheme: colors,
    useMaterial3: true,
    textTheme: WorkspaceType.scale,
    disabledColor: disabled,
    materialTapTargetSize: MaterialTapTargetSize.padded,
    dividerTheme: DividerThemeData(
      color: colors.outlineVariant,
      space: 1,
      thickness: 1,
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: buttons.copyWith(
        foregroundBuilder: (context, states, child) {
          final pressed = states.contains(WidgetState.pressed);
          final reduced = MediaQuery.disableAnimationsOf(context);
          return AnimatedScale(
            scale: pressed && !reduced ? 0.98 : 1,
            duration: reduced ? Duration.zero : WorkspaceMotion.fast,
            curve: WorkspaceMotion.curve,
            child: child,
          );
        },
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(style: buttons),
    textButtonTheme: TextButtonThemeData(style: buttons),
    popupMenuTheme: const PopupMenuThemeData(
      shape: RoundedRectangleBorder(borderRadius: WorkspaceShape.small),
      elevation: 3,
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: colors.surfaceContainerLow,
      elevation: 2,
      shape: const RoundedRectangleBorder(borderRadius: WorkspaceShape.dialog),
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: colors.surfaceContainerLow,
      shape: const RoundedRectangleBorder(borderRadius: WorkspaceShape.sheet),
    ),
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
      centerTitle: false,
      titleSpacing: WorkspaceSpace.lg,
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: colors.surfaceContainerLow,
      indicatorColor: colors.secondaryContainer,
      labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
      elevation: 0,
    ),
    navigationRailTheme: NavigationRailThemeData(
      backgroundColor: colors.surface,
      indicatorColor: colors.secondaryContainer,
      useIndicator: true,
    ),
    inputDecorationTheme: InputDecorationThemeData(
      filled: true,
      fillColor: colors.surfaceContainerLow,
      contentPadding: const EdgeInsets.all(WorkspaceSpace.md),
      border: input,
      enabledBorder: input.copyWith(
        borderSide: BorderSide(color: colors.outline),
      ),
      focusedBorder: input.copyWith(
        borderSide: BorderSide(color: colors.primary, width: 2),
      ),
    ),
  );
}
