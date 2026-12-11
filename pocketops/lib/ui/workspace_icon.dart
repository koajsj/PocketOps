import 'package:flutter/material.dart';

import 'workspace_icon_paths.dart';

export 'workspace_icon_paths.dart' show WorkspaceGlyph;

class WorkspaceIcon extends StatelessWidget {
  const WorkspaceIcon(this.glyph, {super.key, this.size, this.color});

  final WorkspaceGlyph glyph;
  final double? size;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final theme = IconTheme.of(context);
    final iconSize = size ?? theme.size ?? 24.0;
    final applyTextScaling = theme.applyTextScaling ?? false;
    final scaledSize = applyTextScaling
        ? MediaQuery.textScalerOf(context).scale(iconSize)
        : iconSize;
    final baseColor = color ?? theme.color!;
    final opacity = theme.opacity ?? 1.0;
    return ExcludeSemantics(
      child: CustomPaint(
        size: Size.square(scaledSize),
        painter: _GlyphPainter(
          glyph,
          baseColor.withValues(alpha: baseColor.a * opacity),
          Directionality.of(context) == TextDirection.rtl,
        ),
      ),
    );
  }
}

class _GlyphPainter extends CustomPainter {
  const _GlyphPainter(this.glyph, this.color, this.rtl);

  final WorkspaceGlyph glyph;
  final Color color;
  final bool rtl;

  @override
  void paint(Canvas canvas, Size size) {
    final scale = size.shortestSide / 24;
    final mirror = rtl && glyph == WorkspaceGlyph.arrowBack;
    canvas.save();
    canvas.translate(
      (size.width - 24 * scale) / 2 + (mirror ? 24 * scale : 0),
      (size.height - 24 * scale) / 2,
    );
    canvas.scale(mirror ? -scale : scale, scale);
    final paint = Paint()..color = color;
    for (final path in workspaceIconPaths[glyph]!) {
      canvas.drawPath(path, paint);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_GlyphPainter old) =>
      old.glyph != glyph || old.color != color || old.rtl != rtl;
}
