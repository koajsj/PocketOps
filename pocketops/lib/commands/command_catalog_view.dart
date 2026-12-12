part of 'command_assistant_page.dart';

enum _Collection {
  all('全部'),
  tasks('常见任务'),
  favorites('收藏'),
  history('最近使用');

  const _Collection(this.label);
  final String label;
}

class _TemplateCatalog extends StatefulWidget {
  const _TemplateCatalog({
    required this.library,
    required this.loading,
    required this.choose,
    required this.guide,
  });

  final CommandLibrary library;
  final bool loading;
  final ValueChanged<CommandTemplate> choose;
  final ValueChanged<CommandTemplate> guide;

  @override
  State<_TemplateCatalog> createState() => _TemplateCatalogState();
}

class _TemplateCatalogState extends State<_TemplateCatalog> {
  static const _guidedTasks = [
    'disk',
    'large-dirs',
    'memory',
    'cpu',
    'listening',
    'route-diagnosis',
    'containers',
    'failed',
    'journal',
    'certificate-dates',
    'apt-updates',
  ];
  static final _categories = {
    for (final template in commandTemplates) template.category,
  };
  static final _index = {
    for (final template in commandTemplates)
      template.id: [
        template.title,
        template.category,
        template.command,
        template.explanation,
      ].join(' ').toLowerCase(),
  };
  final _search = TextEditingController();
  _Collection _collection = _Collection.all;
  String? _category;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Widget _categoryMenu() => PopupMenuButton<String>(
    tooltip: '按用途筛选模板',
    initialValue: _category ?? '',
    onSelected: (value) => setState(() {
      _category = value.isEmpty ? null : value;
    }),
    itemBuilder: (_) => [
      const PopupMenuItem(value: '', child: Text('所有分类')),
      for (final name in _categories)
        PopupMenuItem(value: name, child: Text(name)),
    ],
    child: ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 48),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(child: Text(_category ?? '所有分类')),
          const WorkspaceIcon(WorkspaceGlyph.arrowDropDown),
        ],
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final query = _search.text.trim().toLowerCase();
    final library = widget.library;
    final history = _collection == _Collection.history;
    final templates = switch (_collection) {
      _Collection.all => commandTemplates,
      _Collection.tasks => _guidedTasks.map((id) => templatesById[id]!),
      _Collection.favorites => commandTemplates.where(
        (item) => library.favorites.contains(item.id),
      ),
      _Collection.history => library.history.map(
        (item) => templatesById[item.id]!,
      ),
    };
    final visible = templates.indexed.where((entry) {
      final template = entry.$2;
      return (_category == null || _category == template.category) &&
          _index[template.id]!.contains(query);
    }).toList();
    final hint = switch (_collection) {
      _Collection.tasks => '选择任务，先了解用途与权限',
      _Collection.history => '仅记录内置模板和时间，不保留参数',
      _ => '选择后准备草稿，提交前需要审阅',
    };
    return SliverPadding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
      sliver: SliverMainAxisGroup(
        slivers: [
          SliverToBoxAdapter(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                WorkspaceHeading('命令模板', action: _categoryMenu()),
                const SizedBox(height: WorkspaceSpace.sm),
                WorkspaceSearch(
                  controller: _search,
                  label: '搜索命令或用途',
                  onChanged: (_) => setState(() {}),
                ),
                const SizedBox(height: WorkspaceSpace.sm),
                Wrap(
                  spacing: WorkspaceSpace.sm,
                  children: [
                    for (final choice in _Collection.values)
                      ChoiceChip(
                        label: Text(choice.label),
                        selected: choice == _collection,
                        showCheckmark: true,
                        onSelected: (_) => setState(() => _collection = choice),
                      ),
                  ],
                ),
                const SizedBox(height: WorkspaceSpace.sm),
                if (widget.loading)
                  const WorkspaceProgress(label: '正在读取收藏和使用历史')
                else if (!library.persistent)
                  const WorkspaceNotice(
                    icon: WorkspaceGlyph.warningAmberRounded,
                    tone: WorkspaceTone.warning,
                    message: '无法写入本地存储，收藏和历史仅在当前页面有效。',
                  ),
                WorkspaceReveal(
                  key: ValueKey((_collection, _category)),
                  child: Text(
                    '${visible.length} 条 · $hint',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
                if (visible.isEmpty && !widget.loading)
                  WorkspaceEmptyState(
                    icon: WorkspaceGlyph.search,
                    title: query.isNotEmpty || _category != null
                        ? '没有匹配的模板'
                        : history
                        ? '还没有使用记录'
                        : '尚未收藏模板',
                    action: TextButton(
                      onPressed: () => setState(() {
                        _search.clear();
                        _collection = _Collection.all;
                        _category = null;
                      }),
                      child: const Text('显示全部模板'),
                    ),
                  ),
              ],
            ),
          ),
          SliverList.builder(
            itemCount: visible.length,
            itemBuilder: (context, index) {
              final (source, template) = visible[index];
              final entry = history ? library.history[source] : null;
              final favorite = library.favorites.contains(template.id);
              return _TemplateRow(
                key: ValueKey((template.id, history ? source : -1)),
                template: template,
                timestamp: entry?.timestamp,
                favorite: favorite,
                choose: _collection == _Collection.tasks
                    ? widget.guide
                    : widget.choose,
                toggleFavorite: widget.loading
                    ? null
                    : () => setState(() => library.toggle(template.id)),
              );
            },
          ),
        ],
      ),
    );
  }
}

class _TemplateRow extends StatelessWidget {
  const _TemplateRow({
    super.key,
    required this.template,
    required this.favorite,
    required this.choose,
    required this.toggleFavorite,
    required this.timestamp,
  });

  final CommandTemplate template;
  final bool favorite;
  final ValueChanged<CommandTemplate> choose;
  final VoidCallback? toggleFavorite;
  final int? timestamp;

  String _localTime(int time) =>
      DateTime.fromMillisecondsSinceEpoch(time).toString().split('.').first;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final caption = theme.textTheme.bodySmall;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Divider(),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: InkWell(
                onTap: () => choose(template),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (timestamp case final time?)
                        Text(_localTime(time), style: caption),
                      Text(template.title, style: theme.textTheme.titleMedium),
                      const SizedBox(height: WorkspaceSpace.xs),
                      Text(template.command, style: WorkspaceType.mono),
                      const SizedBox(height: WorkspaceSpace.sm),
                      Text(template.explanation),
                      Text(
                        '${template.category} · ${template.privileges}',
                        style: caption,
                      ),
                    ],
                  ),
                ),
              ),
            ),
            IconButton(
              tooltip: '${favorite ? '取消收藏' : '收藏'} ${template.title}',
              onPressed: toggleFavorite,
              isSelected: favorite,
              icon: WorkspaceIcon(
                favorite ? WorkspaceGlyph.star : WorkspaceGlyph.starBorder,
                color: favorite ? theme.colorScheme.primary : null,
              ),
            ),
          ],
        ),
      ],
    );
  }
}
