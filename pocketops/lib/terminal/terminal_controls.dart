part of 'terminal_page.dart';

/// Only the selected PTY has a close button. Keep all three numbers visible.
class _TerminalStrip extends StatelessWidget {
  const _TerminalStrip({
    required this.tabs,
    required this.selected,
    required this.opening,
    required this.onSelect,
    required this.onClose,
    required this.onOpen,
  });

  final List<_TerminalTab> tabs;
  final int selected;
  final bool opening;
  final ValueChanged<int> onSelect;
  final VoidCallback onClose;
  final VoidCallback? onOpen;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Theme.of(context).colorScheme.surfaceContainerLow,
      child: Row(
        children: [
          for (final (index, tab) in tabs.indexed)
            Flexible(
              key: ValueKey(tab.number),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 160),
                child: _tab(context, index, tab),
              ),
            ),
          IconButton(
            tooltip: '关闭终端 ${tabs[selected].number}',
            onPressed: onClose,
            icon: const WorkspaceIcon(WorkspaceGlyph.close, size: 20),
          ),
          IconButton(
            tooltip: opening
                ? '正在打开终端'
                : tabs.length >= _TerminalPageState._limit
                ? '最多同时打开三个终端'
                : '新建终端',
            onPressed: opening ? null : onOpen,
            icon: opening && !MediaQuery.disableAnimationsOf(context)
                ? const SizedBox.square(
                    dimension: 20,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      semanticsLabel: '正在打开终端',
                    ),
                  )
                : WorkspaceIcon(
                    opening ? WorkspaceGlyph.moreHoriz : WorkspaceGlyph.add,
                  ),
          ),
        ],
      ),
    );
  }

  Widget _tab(BuildContext context, int index, _TerminalTab tab) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final active = index == selected;
    final title = '终端 ${tab.number}';
    final label = tab.isClosed ? '$title，已关闭' : title;
    final fullWidth = MediaQuery.textScalerOf(context).scale(16) * 4.5;
    return Semantics(
      button: true,
      selected: active,
      label: label,
      child: InkWell(
        onTap: () => onSelect(index),
        child: AnimatedContainer(
          duration: WorkspaceMotion.duration(context, WorkspaceMotion.fast),
          curve: WorkspaceMotion.curve,
          constraints: const BoxConstraints(minHeight: 48),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            border: Border(
              bottom: BorderSide(
                width: 2,
                color: active ? colors.primary : colors.surfaceContainerLow,
              ),
            ),
          ),
          child: ExcludeSemantics(
            child: LayoutBuilder(
              builder: (context, box) => Text(
                box.maxWidth >= fullWidth ? title : '${tab.number}',
                textAlign: TextAlign.center,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelLarge?.copyWith(
                  color: active ? colors.primary : colors.onSurfaceVariant,
                  decoration: tab.isClosed ? TextDecoration.lineThrough : null,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _DraftEditor extends StatelessWidget {
  const _DraftEditor({required this.tab, required this.onHide});

  final _TerminalTab tab;
  final VoidCallback onHide;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(12, 4, 4, 4),
    child: LayoutBuilder(
      builder: (context, box) {
        final em = MediaQuery.textScalerOf(context).scale(16);
        final compact = box.maxWidth < 128 + em * 12;
        final remaining = box.maxWidth - 112 - em * (compact ? 2 : 4);
        return Wrap(
          spacing: WorkspaceSpace.sm,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            SizedBox(
              width: remaining < em * 6 ? box.maxWidth : remaining,
              child: Semantics(
                identifier: 'terminal-draft',
                child: TextField(
                  controller: tab.draft,
                  maxLength: 2048,
                  decoration: InputDecoration(
                    labelText: compact ? '草稿 · #${tab.number}' : '中文输入草稿',
                    counterText: '',
                  ),
                  autocorrect: false,
                  enableSuggestions: false,
                  enableIMEPersonalizedLearning: false,
                ),
              ),
            ),
            ValueListenableBuilder<TextEditingValue>(
              valueListenable: tab.draft,
              builder: (context, value, _) => Tooltip(
                message: '发送文本到终端 ${tab.number}，不附加回车',
                child: FilledButton.tonal(
                  onPressed: _draftSendable(value) ? tab.sendDraft : null,
                  child: Text(compact ? '发送' : '发送文本'),
                ),
              ),
            ),
            IconButton(
              tooltip: '收起草稿',
              onPressed: onHide,
              icon: const WorkspaceIcon(WorkspaceGlyph.close, size: 20),
            ),
          ],
        );
      },
    ),
  );
}

class _TerminalToolbar extends StatelessWidget {
  const _TerminalToolbar({
    required this.tab,
    required this.sessionMenu,
    required this.onToggleDraft,
    required this.onPaste,
    required this.onCopy,
  });

  final _TerminalTab tab;
  final Widget? sessionMenu;
  final VoidCallback onToggleDraft;
  final VoidCallback? onPaste;
  final VoidCallback onCopy;

  @override
  Widget build(BuildContext context) {
    final closed = tab.isClosed;
    return Material(
      color: Theme.of(context).colorScheme.surfaceContainerLow,
      child: Row(
        children: [
          if (sessionMenu case final menu?) menu,
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  if (!tab.showDraft || closed)
                    TextButton(
                      onPressed: closed ? null : onToggleDraft,
                      child: const Text('中文草稿'),
                    ),
                  IconButton(
                    onPressed: closed ? null : onPaste,
                    tooltip: onPaste == null ? '正在读取剪贴板' : '粘贴到草稿',
                    icon: const WorkspaceIcon(WorkspaceGlyph.paste, size: 20),
                  ),
                  ValueListenableBuilder(
                    valueListenable: tab.modifiers,
                    builder: (context, keys, _) => Row(
                      children: [
                        _modifier(
                          context,
                          'Ctrl',
                          keys.ctrl,
                          () => tab.modifiers.value = (
                            ctrl: !keys.ctrl,
                            alt: keys.alt,
                          ),
                        ),
                        _modifier(
                          context,
                          'Alt',
                          keys.alt,
                          () => tab.modifiers.value = (
                            ctrl: keys.ctrl,
                            alt: !keys.alt,
                          ),
                        ),
                      ],
                    ),
                  ),
                  for (final key in const [
                    (label: 'Esc', key: TerminalKey.escape),
                    (label: 'Tab', key: TerminalKey.tab),
                    (label: '上箭头', key: TerminalKey.arrowUp),
                    (label: '下箭头', key: TerminalKey.arrowDown),
                    (label: '左箭头', key: TerminalKey.arrowLeft),
                    (label: '右箭头', key: TerminalKey.arrowRight),
                    (label: '退格', key: TerminalKey.backspace),
                    (label: 'Delete', key: TerminalKey.delete),
                  ])
                    TextButton(
                      onPressed: closed ? null : () => tab.key(key.key),
                      child: Text(key.label, style: WorkspaceType.mono),
                    ),
                ],
              ),
            ),
          ),
          Semantics(
            identifier: 'terminal-clipboard-actions',
            child: PopupMenuButton<String>(
              icon: const WorkspaceIcon(WorkspaceGlyph.moreVert),
              tooltip: '终端剪贴板与滚动操作',
              onSelected: (action) {
                if (!tab.acceptsInput()) return;
                switch (action) {
                  case 'copy':
                    onCopy();
                  case 'end':
                    tab.scrollToEnd();
                  case 'clear':
                    tab.clearDisplay();
                }
              },
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'copy', child: Text('复制选中输出')),
                PopupMenuItem(value: 'end', child: Text('回到最新输出')),
                PopupMenuItem(value: 'clear', child: Text('清除本地显示与滚动记录')),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _modifier(
    BuildContext context,
    String label,
    bool active,
    VoidCallback onPressed,
  ) {
    final colors = Theme.of(context).colorScheme;
    return Semantics(
      toggled: active,
      child: TextButton(
        style: TextButton.styleFrom(
          backgroundColor: active ? colors.primaryContainer : null,
          foregroundColor: active ? colors.onPrimaryContainer : null,
        ),
        onPressed: tab.isClosed ? null : onPressed,
        child: Text(
          label,
          style: WorkspaceType.mono.copyWith(
            decoration: active ? TextDecoration.underline : null,
          ),
        ),
      ),
    );
  }
}
