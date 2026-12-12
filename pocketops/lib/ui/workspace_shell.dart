import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'workspace_components.dart';
import 'workspace_icon.dart';

const _destinations = [
  (
    label: '服务器',
    title: 'PocketOps',
    icon: WorkspaceGlyph.dnsOutlined,
    selected: WorkspaceGlyph.dns,
  ),
  (
    label: '终端',
    title: '远程终端',
    icon: WorkspaceGlyph.terminalOutlined,
    selected: WorkspaceGlyph.terminal,
  ),
  (
    label: '文件',
    title: '只读文件',
    icon: WorkspaceGlyph.folderOutlined,
    selected: WorkspaceGlyph.folder,
  ),
  (
    label: '助手',
    title: '命令助手',
    icon: WorkspaceGlyph.code,
    selected: WorkspaceGlyph.code,
  ),
  (
    label: '管理',
    title: '系统与容器',
    icon: WorkspaceGlyph.monitorHeartOutlined,
    selected: WorkspaceGlyph.monitorHeart,
  ),
];

class WorkspaceShell extends StatelessWidget {
  const WorkspaceShell({
    super.key,
    required this.selected,
    required this.onSelect,
    required this.endpoint,
    required this.dialing,
    required this.disconnect,
    required this.diagnose,
    required this.pages,
  });

  final int selected;
  final ValueChanged<int> onSelect;
  final String? endpoint;
  final bool dialing;
  final VoidCallback disconnect;
  final VoidCallback diagnose;
  final List<Widget> pages;

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final ime = MediaQuery.viewInsetsOf(context).bottom;
    final rail = size.width >= 760 && ime == 0;
    final compact = size.height - ime < 420;
    final scaler = MediaQuery.textScalerOf(context);
    final colors = Theme.of(context).colorScheme;
    final identity = endpoint;
    final title = _destinations[selected].title;
    final duration = WorkspaceMotion.duration(context, WorkspaceMotion.panel);
    return Scaffold(
      appBar: AppBar(
        toolbarHeight: compact
            ? math.max(48.0, scaler.scale(identity == null ? 26 : 20))
            : identity == null
            ? scaler.scale(28) + 28
            : scaler.scale(48) + 12,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (!compact || identity == null)
              Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.titleLarge,
              ),
            if (identity != null)
              Tooltip(
                message: identity,
                excludeFromSemantics: true,
                child: Text(
                  identity,
                  semanticsLabel: '已连接 $identity',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.labelMedium?.merge(
                    WorkspaceType.mono.copyWith(color: colors.onSurfaceVariant),
                  ),
                ),
              ),
          ],
        ),
        actions: [
          if (endpoint != null || dialing)
            IconButton(
              onPressed: disconnect,
              tooltip: endpoint == null ? '取消连接' : '断开连接',
              icon: const WorkspaceIcon(WorkspaceGlyph.linkOff),
            ),
          PopupMenuButton<String>(
            tooltip: '工作区选项',
            icon: const WorkspaceIcon(WorkspaceGlyph.moreVert),
            onSelected: (item) {
              if (item == 'diagnose') {
                diagnose();
              } else {
                showAboutDialog(
                  context: context,
                  applicationName: 'PocketOps',
                  applicationLegalese:
                      'PocketOps 依据 GNU AGPL-3.0 发布，不提供担保。'
                      '基于 ServerBox 的迁移评估，保留 lollipopkit 及贡献者归属。',
                  children: const [
                    SizedBox(height: WorkspaceSpace.md),
                    Text('项目与对应源码'),
                    SelectableText('https://github.com/koajsj/PocketOps'),
                  ],
                );
              }
            },
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'diagnose', child: Text('脱敏诊断')),
              PopupMenuItem(value: 'about', child: Text('关于与许可证')),
            ],
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: Row(
          children: [
            if (rail)
              NavigationRail(
                selectedIndex: selected,
                onDestinationSelected: onSelect,
                labelType: NavigationRailLabelType.all,
                scrollable: true,
                destinations: [
                  for (final destination in _destinations)
                    NavigationRailDestination(
                      icon: WorkspaceIcon(destination.icon),
                      selectedIcon: WorkspaceIcon(destination.selected),
                      label: Text(destination.label),
                    ),
                ],
              )
            else
              const SizedBox.shrink(),
            Expanded(
              child: Padding(
                padding: rail
                    ? const EdgeInsets.only(right: 8, bottom: 8)
                    : EdgeInsets.zero,
                child: Material(
                  color: colors.surface,
                  // Keep Material on the same shape-rendering path when the
                  // keyboard or window size changes. Preserve the PTY subtree.
                  shape: RoundedRectangleBorder(
                    side: rail
                        ? BorderSide(color: colors.outlineVariant)
                        : BorderSide.none,
                    borderRadius: rail
                        ? WorkspaceShape.panel
                        : BorderRadius.zero,
                  ),
                  animationDuration: duration,
                  clipBehavior: rail ? Clip.antiAlias : Clip.none,
                  child: _WorkspaceDeck(selected: selected, pages: pages),
                ),
              ),
            ),
          ],
        ),
      ),
      bottomNavigationBar: rail || ime > 0
          ? null
          : NavigationBar(
              height: compact ? 64 : 72,
              animationDuration: duration,
              selectedIndex: selected,
              onDestinationSelected: onSelect,
              destinations: [
                for (final destination in _destinations)
                  NavigationDestination(
                    icon: WorkspaceIcon(destination.icon),
                    selectedIcon: WorkspaceIcon(destination.selected),
                    label: destination.label,
                  ),
              ],
            ),
    );
  }
}

/// Keep visited pages at stable indices. Only move the incoming view, without
/// retaining a snapshot of an invalidated session or delaying focus changes.
class _WorkspaceDeck extends StatefulWidget {
  const _WorkspaceDeck({required this.selected, required this.pages});

  final int selected;
  final List<Widget> pages;

  @override
  State<_WorkspaceDeck> createState() => _WorkspaceDeckState();
}

class _WorkspaceDeckState extends State<_WorkspaceDeck>
    with SingleTickerProviderStateMixin {
  late final _entrance = AnimationController(
    vsync: this,
    value: 1,
    duration: WorkspaceMotion.page,
  );
  double _direction = 1;
  bool _reduced = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduced = MediaQuery.disableAnimationsOf(context);
    if (_reduced && _entrance.isAnimating) _entrance.value = 1;
  }

  @override
  void didUpdateWidget(_WorkspaceDeck oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.selected == oldWidget.selected) return;
    if (_reduced || widget.selected == 1) {
      _entrance.value = 1;
      return;
    }
    _direction = widget.selected > oldWidget.selected ? 1 : -1;
    _entrance.forward(from: 0);
  }

  @override
  void dispose() {
    _entrance.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _entrance,
    builder: (context, child) => Transform.translate(
      offset: Offset(
        _direction * 8 * (1 - WorkspaceMotion.curve.transform(_entrance.value)),
        0,
      ),
      child: child,
    ),
    child: IndexedStack(
      index: widget.selected,
      children: [
        for (final (index, page) in widget.pages.indexed)
          TickerMode(
            enabled: index == widget.selected,
            child: ExcludeFocus(
              excluding: index != widget.selected,
              child: page,
            ),
          ),
      ],
    ),
  );
}
