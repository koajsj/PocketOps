import 'package:material_ui/material_ui.dart';

import 'workspace_icon.dart';
import 'workspace_theme.dart';

export 'workspace_theme.dart';

ButtonStyle destructiveStyle(BuildContext context) {
  final colors = Theme.of(context).colorScheme;
  return FilledButton.styleFrom(
    backgroundColor: colors.error,
    foregroundColor: colors.onError,
  );
}

class WorkspacePanel extends StatelessWidget {
  const WorkspacePanel({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => Material(
    animationDuration: WorkspaceMotion.duration(context, WorkspaceMotion.fast),
    color: Theme.of(context).colorScheme.surfaceContainerLow,
    borderRadius: WorkspaceShape.panel,
    clipBehavior: Clip.antiAlias,
    child: child,
  );
}

/// Entrance only. Never keep the previous account, approval or response alive.
class WorkspaceReveal extends StatelessWidget {
  const WorkspaceReveal({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final reduced = MediaQuery.disableAnimationsOf(context);
    return TweenAnimationBuilder<double>(
      duration: reduced ? Duration.zero : WorkspaceMotion.control,
      curve: WorkspaceMotion.curve,
      tween: Tween(begin: reduced ? 1.0 : 0.0, end: 1.0),
      builder: (context, value, content) => Transform.translate(
        offset: Offset(0, reduced ? 0 : 4 * (1 - value)),
        child: Opacity(
          opacity: reduced ? 1 : 0.65 + 0.35 * value,
          child: content,
        ),
      ),
      child: child,
    );
  }
}

class WorkspaceHeading extends StatelessWidget {
  const WorkspaceHeading(this.title, {super.key, this.detail, this.action});

  final String title;
  final String? detail;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final text = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Semantics(
          header: true,
          child: Text(title, style: theme.textTheme.titleLarge),
        ),
        if (detail case final caption?) ...[
          const SizedBox(height: WorkspaceSpace.xs),
          Text(
            caption,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ],
    );
    if (action == null) return text;
    return Wrap(
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: WorkspaceSpace.sm,
      runSpacing: WorkspaceSpace.xs,
      children: [text, action!],
    );
  }
}

class WorkspaceSearch extends StatelessWidget {
  const WorkspaceSearch({
    super.key,
    required this.controller,
    required this.label,
    required this.onChanged,
  });

  final TextEditingController controller;
  final String label;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) => TextField(
    controller: controller,
    textInputAction: TextInputAction.search,
    autocorrect: false,
    enableSuggestions: false,
    enableIMEPersonalizedLearning: false,
    onChanged: onChanged,
    decoration: InputDecoration(
      labelText: label,
      prefixIcon: const WorkspaceIcon(WorkspaceGlyph.search),
      suffixIcon: ValueListenableBuilder<TextEditingValue>(
        valueListenable: controller,
        builder: (context, value, _) => value.text.isEmpty
            ? const SizedBox.shrink()
            : IconButton(
                tooltip: '清除搜索',
                onPressed: () {
                  controller.clear();
                  onChanged('');
                },
                icon: const WorkspaceIcon(WorkspaceGlyph.clear),
              ),
      ),
    ),
  );
}

class WorkspaceStatus extends StatelessWidget {
  const WorkspaceStatus(
    this.label, {
    super.key,
    required this.tone,
    required this.icon,
  });

  final String label;
  final WorkspaceTone tone;
  final WorkspaceGlyph icon;

  @override
  Widget build(BuildContext context) {
    final ink = tone.color(context);
    return Semantics(
      liveRegion: true,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          WorkspaceReveal(
            key: ValueKey(icon),
            child: WorkspaceIcon(icon, color: ink, size: 20),
          ),
          const SizedBox(width: WorkspaceSpace.sm),
          Flexible(
            child: Text(
              label,
              style: Theme.of(context).textTheme.titleSmall?.copyWith(
                color: ink,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class WorkspaceProgress extends StatelessWidget {
  const WorkspaceProgress({super.key, required this.label, this.value});

  final String label;
  final double? value;

  @override
  Widget build(BuildContext context) {
    final reduced = MediaQuery.disableAnimationsOf(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(label, style: Theme.of(context).textTheme.labelMedium),
        const SizedBox(height: WorkspaceSpace.sm),
        if (value case final fraction?)
          TweenAnimationBuilder<double>(
            tween: Tween(end: fraction),
            duration: WorkspaceMotion.duration(context, WorkspaceMotion.fast),
            builder: (context, progress, _) => LinearProgressIndicator(
              value: reduced ? fraction : progress,
              semanticsLabel: label,
              semanticsValue: '${(fraction * 100).floor()}%',
            ),
          )
        else if (reduced)
          Divider(color: Theme.of(context).colorScheme.primary)
        else
          LinearProgressIndicator(semanticsLabel: label),
      ],
    );
  }
}

class WorkspaceNotice extends StatelessWidget {
  const WorkspaceNotice({
    super.key,
    required this.icon,
    required this.message,
    this.description,
    this.action,
    this.attention = false,
    this.tone = WorkspaceTone.info,
  });

  final WorkspaceGlyph icon;
  final String message;
  final String? description;
  final Widget? action;
  final bool attention;
  final WorkspaceTone tone;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final ink = (attention ? WorkspaceTone.error : tone).color(context);
    return Material(
      animationDuration: WorkspaceMotion.duration(
        context,
        WorkspaceMotion.fast,
      ),
      color: Color.alphaBlend(
        ink.withValues(alpha: 0.07),
        theme.colorScheme.surfaceContainerLow,
      ),
      borderRadius: WorkspaceShape.control,
      child: Padding(
        padding: const EdgeInsets.all(WorkspaceSpace.md),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Semantics(
              liveRegion: true,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      WorkspaceReveal(
                        key: ValueKey(icon),
                        child: WorkspaceIcon(icon, color: ink, size: 20),
                      ),
                      const SizedBox(width: WorkspaceSpace.sm),
                      Expanded(
                        child: Text(
                          message,
                          style: theme.textTheme.titleSmall?.copyWith(
                            color: ink,
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (description case final detail?) ...[
                    const SizedBox(height: WorkspaceSpace.sm),
                    Text(detail, style: theme.textTheme.bodyMedium),
                  ],
                ],
              ),
            ),
            if (action case final control?) ...[
              const SizedBox(height: WorkspaceSpace.sm),
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: control,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class WorkspaceEmptyState extends StatelessWidget {
  const WorkspaceEmptyState({
    super.key,
    required this.icon,
    required this.title,
    this.description,
    this.action,
  });

  final WorkspaceGlyph icon;
  final String title;
  final String? description;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          WorkspaceIcon(icon, size: 32, color: theme.colorScheme.primary),
          const SizedBox(height: WorkspaceSpace.md),
          Semantics(
            header: true,
            child: Text(
              title,
              textAlign: TextAlign.center,
              style: theme.textTheme.titleMedium,
            ),
          ),
          if (description case final detail?) ...[
            const SizedBox(height: WorkspaceSpace.xs),
            Text(
              detail,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
          if (action case final control?) ...[
            const SizedBox(height: WorkspaceSpace.lg),
            control,
          ],
        ],
      ),
    );
  }
}
