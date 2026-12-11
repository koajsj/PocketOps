import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../ssh/workspace.dart';
import '../ui/workspace_components.dart';
import '../ui/workspace_icon.dart';
import 'system_sample.dart';

typedef _Reading = ({ProbeResult result, DateTime at, int ageStart});

class ManagementPage extends StatefulWidget {
  const ManagementPage({super.key, required this.connection});
  final VerifiedConnection connection;

  @override
  State<ManagementPage> createState() => _ManagementPageState();
}

class _ManagementPageState extends State<ManagementPage> {
  static const _freshFor = Duration(minutes: 2);
  final _clock = Stopwatch()..start();
  final _memory = <ManagementProbe, _Reading>{};
  final _latest = <ManagementProbe, ProbeStatus>{};
  final _samples = <SystemSample>[];
  final _search = TextEditingController();
  ManagementProbe _selected = ManagementProbe.system;
  ({String id, ProbeResult result})? _resource;
  Completer<void>? _request;
  Timer? _staleTimer;
  int _diskWarningPercent = 90;

  void _select(ManagementProbe probe) {
    _search.clear();
    setState(() {
      _selected = probe;
      _resource = null;
    });
    _updateStaleTimer();
  }

  void _updateStaleTimer() {
    _staleTimer?.cancel();
    final reading = _memory[_selected];
    if (reading == null) return;
    final remaining =
        _freshFor.inMilliseconds -
        (_clock.elapsedMilliseconds - reading.ageStart);
    if (remaining > 0)
      _staleTimer = Timer(
        Duration(milliseconds: remaining),
        () => setState(() {}),
      );
  }

  Future<void> _refresh() async {
    if (_request != null) return;
    final request = Completer<void>();
    final probe = _selected;
    setState(() {
      _request = request;
      _resource = null;
    });
    final result = await widget.connection.query(probe, request.future);
    if (!mounted) return;
    setState(() {
      _request = null;
      _latest[probe] = request.isCompleted
          ? ProbeStatus.cancelled
          : result.status;
      if (!request.isCompleted &&
          const {
            ProbeStatus.ready,
            ProbeStatus.empty,
            ProbeStatus.tooLarge,
          }.contains(result.status)) {
        final now = DateTime.now();
        _memory[probe] = (
          result: result,
          at: now,
          ageStart: _clock.elapsedMilliseconds,
        );
        if (probe == ManagementProbe.system &&
            result.status == ProbeStatus.ready) {
          _samples.add(SystemSample.parse(result.output));
          if (_samples.length > 24) _samples.removeAt(0);
        }
      }
    });
    _updateStaleTimer();
  }

  Future<void> _queryResource(Map<String, String> choices) async {
    final probe = _selected;
    final id = await showDialog<String>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('选择要查看的资源'),
        children: [
          for (final entry in choices.entries)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(context, entry.key),
              child: Text(
                entry.value,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ),
        ],
      ),
    );
    if (!mounted || id == null || _request != null || _selected != probe)
      return;
    final request = Completer<void>();
    setState(() {
      _request = request;
      _resource = null;
    });
    final result = await widget.connection.queryResource(
      probe,
      id,
      request.future,
    );
    if (!mounted) return;
    setState(() {
      _request = null;
      if (_selected == probe) {
        _resource = (
          id: id,
          result: request.isCompleted
              ? const ProbeResult(ProbeStatus.cancelled)
              : result,
        );
      }
    });
  }

  void _cancel() {
    final request = _request;
    if (request == null || request.isCompleted) return;
    request.complete();
  }

  @override
  void dispose() {
    _cancel();
    _staleTimer?.cancel();
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final reading = _memory[_selected];
    final status = _latest[_selected];
    final stale =
        reading != null &&
        (_clock.elapsedMilliseconds - reading.ageStart >=
                _freshFor.inMilliseconds ||
            status != reading.result.status);
    final text = reading?.result.output ?? '';
    final search = _search.text.trim().toLowerCase();
    final visible = search.isEmpty
        ? text
        : text
              .split('\n')
              .where((line) => line.toLowerCase().contains(search))
              .join('\n');
    final choices = <String, String>{};
    if (!stale) {
      for (final line in visible.split('\n')) {
        final entry = line.trimLeft();
        final id = entry.split(RegExp(r'\s+')).first;
        if (_selected.acceptsResourceId(id))
          choices.putIfAbsent(id, () => entry);
        if (choices.length == 50) break;
      }
    }
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        WorkspacePanel(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Semantics(
                  header: true,
                  child: Text(
                    widget.connection.targetLabel,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                const SizedBox(height: 8),
                InputDecorator(
                  decoration: const InputDecoration(labelText: '分类'),
                  child: DropdownButtonHideUnderline(
                    child: DropdownButton<ManagementArea>(
                      icon: const WorkspaceIcon(WorkspaceGlyph.arrowDropDown),
                      isExpanded: true,
                      value: _selected.area,
                      onChanged: _request != null
                          ? null
                          : (area) {
                              if (area != null && area != _selected.area) {
                                _select(
                                  ManagementProbe.values.firstWhere(
                                    (probe) => probe.area == area,
                                  ),
                                );
                              }
                            },
                      items: [
                        for (final area in ManagementArea.values)
                          DropdownMenuItem(
                            value: area,
                            child: Text(area.label),
                          ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                InputDecorator(
                  decoration: const InputDecoration(labelText: '查询项目'),
                  child: DropdownButtonHideUnderline(
                    child: DropdownButton<ManagementProbe>(
                      icon: const WorkspaceIcon(WorkspaceGlyph.arrowDropDown),
                      isExpanded: true,
                      value: _selected,
                      onChanged: _request != null
                          ? null
                          : (value) {
                              if (value != null) _select(value);
                            },
                      items: [
                        for (final probe in ManagementProbe.values)
                          if (probe.area == _selected.area)
                            DropdownMenuItem(
                              value: probe,
                              child: Text(
                                probe.label,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                if (_request == null)
                  FilledButton.icon(
                    onPressed: _refresh,
                    icon: const WorkspaceIcon(WorkspaceGlyph.refresh),
                    label: const Text('查询当前项目'),
                  )
                else
                  OutlinedButton.icon(
                    onPressed: _request!.isCompleted
                        ? null
                        : () => setState(_cancel),
                    icon: const WorkspaceIcon(WorkspaceGlyph.close),
                    label: Text(_request!.isCompleted ? '正在取消' : '取消查询'),
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        if (_request != null) ...[
          LinearProgressIndicator(
            semanticsLabel: _request!.isCompleted ? '正在取消' : '正在查询',
          ),
          const SizedBox(height: 8),
        ],
        WorkspaceNotice(
          icon: stale ? WorkspaceGlyph.history : WorkspaceGlyph.infoOutline,
          message: _request != null
              ? _request!.isCompleted
                    ? '正在结束本地等待。'
                    : reading == null
                    ? '正在读取服务器数据。'
                    : '正在读取服务器数据，以下为上次快照。'
              : switch (status) {
                  null => '选择项目后，点查询读取。',
                  ProbeStatus.ready => stale ? '已过期 · 以下为上次读取的数据。' : '当前快照',
                  ProbeStatus.empty => stale ? '已过期 · 上次查询没有条目。' : '查询成功，没有条目。',
                  ProbeStatus.busy => '命令通道正忙，请稍后重试。',
                  ProbeStatus.permission => '当前 SSH 账号权限不足。',
                  ProbeStatus.unavailable => '服务器工具或服务不可用。',
                  ProbeStatus.timedOut => '查询超时。',
                  ProbeStatus.tooLarge =>
                    stale
                        ? '结果已过期，且超过 32 KiB。仅显示上次收到的完整行。'
                        : '结果超过 32 KiB，仅显示已收到的完整行。',
                  ProbeStatus.cancelled => '已取消等待查询结果。',
                  ProbeStatus.expired => '连接已失效。',
                  ProbeStatus.failed => '查询失败，请检查服务器工具与系统版本。',
                },
          description: reading == null
              ? null
              : '${stale ? '以下为上次快照，读取于' : '查询时间'} '
                    '${reading.at.toString().split('.').first}',
        ),
        const SizedBox(height: 8),
        if (const {
          ManagementProbe.processes,
          ManagementProbe.processesByMemory,
          ManagementProbe.processesByPid,
          ManagementProbe.systemLogs,
        }.contains(_selected))
          const Text('进程参数或日志可能包含敏感信息，仅在当前连接中显示。'),
        if (_selected == ManagementProbe.system && _samples.isNotEmpty) ...[
          const SizedBox(height: 16),
          _SystemHistory(
            samples: List.unmodifiable(_samples),
            diskWarningPercent: _diskWarningPercent,
          ),
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              const Text('本次连接的根目录提醒阈值'),
              const SizedBox(width: 12),
              DropdownButton<int>(
                icon: const WorkspaceIcon(WorkspaceGlyph.arrowDropDown),
                value: _diskWarningPercent,
                onChanged: (value) {
                  if (value != null)
                    setState(() => _diskWarningPercent = value);
                },
                items: [
                  for (final value in const [70, 80, 85, 90, 95])
                    DropdownMenuItem(value: value, child: Text('$value%')),
                ],
              ),
            ],
          ),
        ],
        if (text.isNotEmpty && _selected != ManagementProbe.system) ...[
          const SizedBox(height: 8),
          TextField(
            controller: _search,
            onChanged: (_) => setState(() {}),
            autocorrect: false,
            enableSuggestions: false,
            enableIMEPersonalizedLearning: false,
            decoration: InputDecoration(
              prefixIcon: const WorkspaceIcon(WorkspaceGlyph.search),
              labelText: '筛选当前结果',
              suffixIcon: _search.text.isEmpty
                  ? null
                  : IconButton(
                      onPressed: () => setState(_search.clear),
                      icon: const WorkspaceIcon(WorkspaceGlyph.clear),
                      tooltip: '清除筛选',
                    ),
            ),
          ),
        ],
        if (choices.isNotEmpty)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              onPressed: _request == null
                  ? () => _queryResource(choices)
                  : null,
              child: const Text('查看当前列表中的资源'),
            ),
          ),
        if (_resource case final detail?)
          WorkspaceNotice(
            icon: WorkspaceGlyph.infoOutline,
            message: '资源详情 · ${detail.id}',
            description: switch (detail.result.status) {
              ProbeStatus.ready || ProbeStatus.tooLarge => detail.result.output,
              ProbeStatus.cancelled => '已取消等待详情。',
              ProbeStatus.permission => '当前 SSH 账号没有读取权限。',
              ProbeStatus.timedOut => '读取详情超时。',
              ProbeStatus.expired => '连接已失效。',
              ProbeStatus.busy => '命令通道正忙，请稍后重试。',
              _ => '资源已退出、不可用或无法读取，请刷新列表。',
            },
          ),
        if (text.isNotEmpty) ...[
          const SizedBox(height: 12),
          if (visible.isEmpty)
            const Text('当前结果中没有匹配的行。')
          else if (_selected == ManagementProbe.system)
            _RawReadings(
              text: visible
                  .split('\n')
                  .where((line) => !line.startsWith('BOOT '))
                  .join('\n'),
            )
          else
            SelectableText(visible),
        ],
      ],
    );
  }
}

class _RawReadings extends StatefulWidget {
  const _RawReadings({required this.text});

  final String text;

  @override
  State<_RawReadings> createState() => _RawReadingsState();
}

class _RawReadingsState extends State<_RawReadings> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) => ExpansionTile(
    title: const Text('原始读数'),
    onExpansionChanged: (expanded) => setState(() => _expanded = expanded),
    trailing: AnimatedRotation(
      turns: _expanded ? 0.5 : 0,
      duration: const Duration(milliseconds: 200),
      curve: Curves.easeIn,
      child: const WorkspaceIcon(WorkspaceGlyph.expandMore),
    ),
    children: [SelectableText(widget.text)],
  );
}

class _SystemHistory extends StatelessWidget {
  const _SystemHistory({
    required this.samples,
    required this.diskWarningPercent,
  });
  final List<SystemSample> samples;
  final int diskWarningPercent;

  @override
  Widget build(BuildContext context) {
    final last = samples.last;
    final colors = Theme.of(context).colorScheme;
    final freeSwap = last.freeSwapKiB;
    final cpu = <double?>[
      null,
      for (var i = 1; i < samples.length; i++)
        samples[i].cpuSince(samples[i - 1]),
    ];
    final previous = samples.length > 1 ? samples[samples.length - 2] : null;
    final priorUptime = previous?.uptime;
    final uptime = last.uptime;
    final elapsed =
        previous != null &&
            last.sameBootAs(previous) &&
            priorUptime != null &&
            uptime != null
        ? (uptime - priorUptime).inMilliseconds
        : 0;
    final received = previous?.receivedBytes;
    final sent = previous?.sentBytes;
    final receivedDelta = received == null || last.receivedBytes == null
        ? null
        : last.receivedBytes! - received;
    final sentDelta = sent == null || last.sentBytes == null
        ? null
        : last.sentBytes! - sent;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (last.distribution case final name?)
          Text(name, style: Theme.of(context).textTheme.titleMedium),
        Text(last.system),
        if (last.uptime case final duration?)
          Text('已运行 ${duration.inDays} 天 ${duration.inHours % 24} 小时'),
        if (last.load case final load?) Text('1 / 5 / 15 分钟负载 · $load'),
        if (last.memoryKiB case final total?)
          Text('物理内存 ${(total / 1024).toStringAsFixed(1)} MiB'),
        if (last.swapKiB case final total?)
          Text(
            '交换空间 ${(total / 1024).toStringAsFixed(1)} MiB · 可用 ${freeSwap == null ? '未知' : '${freeSwap ~/ 1024} MiB'}',
          ),
        const SizedBox(height: 12),
        Text(
          '本次连接的手动快照 · ${samples.length}/24',
          style: Theme.of(context).textTheme.titleSmall,
        ),
        _HistoryRow(
          label: 'CPU',
          points: cpu,
          color: colors.primary,
          absent: '需要两次可比较的读取',
        ),
        _HistoryRow(
          label: '内存',
          points: samples.map((sample) => sample.memoryUsage).toList(),
          color: colors.secondary,
        ),
        _HistoryRow(
          label: '根目录使用率',
          points: samples.map((sample) => sample.diskUsage).toList(),
          color: colors.tertiary,
        ),
        if (last.diskUsage case final usage?
            when usage * 100 >= diskWarningPercent)
          Text('根目录已用空间达到 $diskWarningPercent%。'),
        if (last.receivedBytes != null && last.sentBytes != null)
          Text('网络接口累计 · 接收 ${last.receivedBytes} B / 发送 ${last.sentBytes} B'),
        if (elapsed > 0 &&
            receivedDelta != null &&
            receivedDelta >= 0 &&
            sentDelta != null &&
            sentDelta >= 0)
          Text(
            '两次手动快照之间平均 · 接收 ${(receivedDelta * 1000 / elapsed / 1024).toStringAsFixed(1)} KiB/s'
            ' / 发送 ${(sentDelta * 1000 / elapsed / 1024).toStringAsFixed(1)} KiB/s',
          ),
      ],
    );
  }
}

class _HistoryRow extends StatelessWidget {
  const _HistoryRow({
    required this.label,
    required this.points,
    required this.color,
    this.absent = '不可用',
  });
  final String label;
  final List<double?> points;
  final Color color;
  final String absent;

  @override
  Widget build(BuildContext context) {
    final value = points.last;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '$label · ${value == null ? absent : '${(value * 100).toStringAsFixed(1)}%'}',
          ),
          if (points.any((point) => point != null))
            ExcludeSemantics(
              child: SizedBox(
                height: 28,
                width: double.infinity,
                child: CustomPaint(painter: _SamplesPainter(points, color)),
              ),
            ),
        ],
      ),
    );
  }
}

class _SamplesPainter extends CustomPainter {
  const _SamplesPainter(this.points, this.color);
  final List<double?> points;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = color;
    final width = (size.width / 24).floorToDouble();
    if (width < 2) return;
    for (final (index, value) in points.indexed) {
      if (value == null) continue;
      final height = 2.0 + (size.height - 2.0) * value.clamp(0.0, 1.0);
      canvas.drawRect(
        Rect.fromLTWH(index * width, size.height - height, width - 1, height),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _SamplesPainter oldDelegate) =>
      points != oldDelegate.points || color != oldDelegate.color;
}
