part of 'management_page.dart';

class _ProbeResults extends StatefulWidget {
  const _ProbeResults({
    super.key,
    required this.probe,
    required this.output,
    required this.inspect,
  });

  final ManagementProbe probe;
  final String output;
  final ValueChanged<String>? inspect;

  @override
  State<_ProbeResults> createState() => _ProbeResultsState();
}

class _ProbeResultsState extends State<_ProbeResults> {
  final _search = TextEditingController();
  late List<String> _lines;
  late List<String> _visible;
  final _targets = <int, String>{};

  @override
  void initState() {
    super.initState();
    _reset();
  }

  @override
  void didUpdateWidget(_ProbeResults oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.output != oldWidget.output) _reset();
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _reset() {
    _lines = widget.output.split('\n');
    _filter();
  }

  void _filter() {
    final query = _search.text.trim().toLowerCase();
    _visible = query.isEmpty
        ? _lines
        : _lines.where((line) => line.toLowerCase().contains(query)).toList();
    _targets.clear();
    if (!_hasDetails) return;
    final seen = <String>{};
    for (final (index, line) in _visible.indexed) {
      final id = line.trimLeft().split(_separator).first;
      if (widget.probe.acceptsResourceId(id) && seen.add(id)) {
        _targets[index] = id;
        if (_targets.length == 50) break;
      }
    }
  }

  bool get _hasDetails => const {
    ManagementProbe.processes,
    ManagementProbe.processesByMemory,
    ManagementProbe.processesByPid,
    ManagementProbe.dockerContainers,
    ManagementProbe.podmanContainers,
  }.contains(widget.probe);

  @override
  Widget build(BuildContext context) {
    final inspect = widget.inspect;
    return SliverPadding(
      padding: const EdgeInsets.symmetric(horizontal: WorkspaceSpace.lg),
      sliver: SliverMainAxisGroup(
        slivers: [
          SliverToBoxAdapter(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                WorkspaceSearch(
                  controller: _search,
                  label: '筛选本次快照',
                  onChanged: (_) => setState(_filter),
                ),
                const SizedBox(height: WorkspaceSpace.sm),
                Text(
                  [
                    '显示 ${_visible.length} / ${_lines.length} 行',
                    if (_targets.isNotEmpty && inspect != null)
                      '可查询 ${_targets.length} 个资源的详情（最多 50 个）',
                  ].join(' · '),
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                if (_visible.isEmpty)
                  const WorkspaceEmptyState(
                    icon: WorkspaceGlyph.search,
                    title: '快照中没有匹配的行',
                    description: '更换筛选词或清除搜索。',
                  ),
              ],
            ),
          ),
          SliverList.builder(
            key: ObjectKey(_visible),
            itemCount: _visible.length,
            itemBuilder: (context, index) {
              final id = _targets[index];
              return _ResultLine(
                line: _visible[index],
                probe: widget.probe,
                inspect: id == null || inspect == null
                    ? null
                    : () => inspect(id),
              );
            },
          ),
          if (_visible.isNotEmpty)
            SliverToBoxAdapter(
              child: _RawReadings(
                text: _visible == _lines ? widget.output : _visible.join('\n'),
              ),
            ),
        ],
      ),
    );
  }
}

final _separator = RegExp(r'\s+');
final _columnBreak = RegExp(r'\s{2,}');

class _ResultLine extends StatelessWidget {
  const _ResultLine({
    required this.line,
    required this.probe,
    required this.inspect,
  });

  final String line;
  final ManagementProbe probe;
  final VoidCallback? inspect;

  // Present only fields with a known layout. Keep unknown output verbatim.
  (String, String)? _summary() {
    final columns = line.trim().split(_separator);
    final id = columns.first;
    if (probe.acceptsResourceId(id)) {
      if (probe.area == ManagementArea.processes &&
          columns.length >= 5 &&
          double.tryParse(columns[2])?.isFinite == true &&
          double.tryParse(columns[3])?.isFinite == true) {
        return (
          'PID $id · ${columns[1]}',
          'CPU ${columns[2]}% · 内存 ${columns[3]}%\n'
          '${columns.skip(4).join(' ')}',
        );
      }
      if (probe == ManagementProbe.dockerContainers && columns.length >= 4) {
        return (
          '${columns[1]} · ${columns[2]}',
          '${columns.skip(3).join(' ')}\n$id',
        );
      }
      if (probe == ManagementProbe.podmanContainers && columns.length > 1) {
        return (columns.skip(1).join(' '), id);
      }
    }
    if (columns.length < 2) return null;
    if (probe == ManagementProbe.disks &&
        columns.length >= 6 &&
        columns[4].endsWith('%') &&
        columns.skip(1).take(3).every((n) => int.tryParse(n) != null)) {
      return (
        '${columns.skip(5).join(' ')} · ${columns[4]}',
        '$id\n已用 ${columns[2]} KiB · 可用 ${columns[3]} KiB'
        ' · 共 ${columns[1]} KiB',
      );
    }
    if (probe.area == ManagementArea.docker ||
        probe.area == ManagementArea.podman) {
      final cells = line.trim().split(_columnBreak);
      if (cells.length > 1) return (cells.first, cells.skip(1).join(' · '));
    }
    if (probe == ManagementProbe.interfaces ||
        probe == ManagementProbe.routes ||
        probe == ManagementProbe.dns ||
        probe == ManagementProbe.services ||
        probe == ManagementProbe.serviceFailures ||
        probe == ManagementProbe.aptPackages ||
        probe == ManagementProbe.systemLogs) {
      return (id, line.trimLeft().substring(id.length).trimLeft());
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final summary = _summary();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Divider(height: WorkspaceSpace.lg),
        if (summary case (final title, final data)) ...[
          SelectableText(title, style: theme.textTheme.titleSmall),
          const SizedBox(height: WorkspaceSpace.xs),
          SelectableText(data, style: WorkspaceType.mono),
        ] else
          SelectableText(line, style: WorkspaceType.mono),
        if (inspect != null)
          TextButton(
            onPressed: inspect,
            child: Text(
              probe.area == ManagementArea.processes ? '查询进程详情' : '查询容器详情',
            ),
          ),
      ],
    );
  }
}

class _ResourceDetail extends StatelessWidget {
  const _ResourceDetail({required this.detail, required this.stale});

  final _Resource detail;
  final bool stale;

  @override
  Widget build(BuildContext context) {
    final result = detail.result;
    final lines = result.output.split('\n');
    return WorkspacePanel(
      child: Padding(
        padding: WorkspaceSpace.page,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            WorkspaceHeading(
              '资源详情',
              detail: '${_time(detail.at)}${stale ? ' · 来源快照已过期' : ''}',
            ),
            SelectableText(detail.id, style: WorkspaceType.mono),
            if (result.status != ProbeStatus.ready)
              WorkspaceNotice(
                tone: WorkspaceTone.warning,
                icon: WorkspaceGlyph.warningAmberRounded,
                message: _probeMessage(result.status),
              ),
            if (result.status == ProbeStatus.ready &&
                lines.length == 4 &&
                lines.first == detail.id) ...[
              Text('容器名称 · ${lines[1]}'),
              Text('运行状态 · ${lines[2]}'),
              Text('启动时间 · ${lines[3]}'),
            ] else if (result.output.isNotEmpty)
              SelectableText(result.output, style: WorkspaceType.mono),
          ],
        ),
      ),
    );
  }
}
