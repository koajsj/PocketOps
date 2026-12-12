import 'dart:async';

import 'package:flutter/foundation.dart' as foundation show listEquals;
import 'package:material_ui/material_ui.dart';

import '../ssh/workspace.dart';
import '../ui/workspace_components.dart';
import '../ui/workspace_icon.dart';
import 'system_sample.dart';

part 'probe_results.dart';
part 'system_history.dart';

typedef _Resource = ({String id, ProbeResult result, DateTime at});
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
  final _scroll = ScrollController();
  ManagementProbe _selected = ManagementProbe.system;
  _Resource? _resource;
  Completer<void>? _request;
  Timer? _staleTimer;
  int _diskWarningPercent = 90;

  void _select(ManagementProbe probe) {
    if (_request != null) return;
    FocusManager.instance.primaryFocus?.unfocus();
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

  bool _stale(_Reading reading) =>
      _clock.elapsedMilliseconds - reading.ageStart >=
          _freshFor.inMilliseconds ||
      _latest[_selected] != reading.result.status;

  Future<void> _queryResource(_Reading source, String id) async {
    if (_request != null || _memory[_selected] != source) return;
    FocusManager.instance.primaryFocus?.unfocus();
    _scroll.jumpTo(0);
    if (_stale(source)) {
      setState(() {});
      return;
    }
    final request = Completer<void>();
    setState(() {
      _request = request;
      _resource = null;
    });
    final result = await widget.connection.queryResource(
      _selected,
      id,
      request.future,
    );
    if (!mounted) return;
    setState(() {
      _request = null;
      _resource = (
        id: id,
        at: DateTime.now(),
        result: request.isCompleted
            ? const ProbeResult(ProbeStatus.cancelled)
            : result,
      );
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
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final reading = _memory[_selected];
    final stale = reading != null && _stale(reading);
    final request = _request;
    final status = _latest[_selected];
    final system = _selected == ManagementProbe.system;
    final text = reading?.result.output ?? '';
    return CustomScrollView(
      controller: _scroll,
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      slivers: [
        SliverToBoxAdapter(
          child: Padding(
            padding: WorkspaceSpace.page,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _ProbePicker(
                  selected: _selected,
                  onChanged: request == null ? _select : null,
                ),
                const SizedBox(height: WorkspaceSpace.md),
                if (_selected.area == ManagementArea.processes)
                  const Padding(
                    padding: EdgeInsets.only(bottom: WorkspaceSpace.md),
                    child: Text('进程参数和日志可能包含敏感信息，仅在当前连接中显示。'),
                  ),
                if (request == null)
                  FilledButton.icon(
                    onPressed: _refresh,
                    icon: const WorkspaceIcon(WorkspaceGlyph.refresh),
                    label: Text(reading == null ? '读取快照' : '刷新快照'),
                  )
                else ...[
                  OutlinedButton.icon(
                    onPressed: request.isCompleted
                        ? null
                        : () => setState(_cancel),
                    icon: const WorkspaceIcon(WorkspaceGlyph.close),
                    label: Text(request.isCompleted ? '正在取消' : '取消查询'),
                  ),
                  const SizedBox(height: WorkspaceSpace.md),
                  WorkspaceProgress(
                    label: request.isCompleted
                        ? '正在结束本地等待'
                        : reading == null
                        ? '正在读取服务器数据'
                        : '正在查询，下方显示上次快照',
                  ),
                ],
                const SizedBox(height: WorkspaceSpace.lg),
                if (request == null && status == null)
                  const WorkspaceEmptyState(
                    icon: WorkspaceGlyph.monitorHeartOutlined,
                    title: '尚未读取快照',
                    description: '选择项目后手动读取，仅保留本次连接的数据。两分钟后标记为过期。',
                  ),
                if (status != null && (request == null || reading != null))
                  WorkspaceReveal(
                    key: ValueKey((_selected, status, stale, reading?.at)),
                    child: _SnapshotStatus(
                      status: request == null ? status : reading!.result.status,
                      stale: stale,
                      reading: reading,
                    ),
                  ),
                if (_resource case final detail?) ...[
                  const SizedBox(height: WorkspaceSpace.md),
                  _ResourceDetail(detail: detail, stale: stale),
                ],
                if (system && reading?.result.status == ProbeStatus.ready) ...[
                  const SizedBox(height: WorkspaceSpace.lg),
                  _SystemHistory(
                    samples: List.unmodifiable(_samples),
                    diskWarningPercent: _diskWarningPercent,
                  ),
                  Wrap(
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: WorkspaceSpace.md,
                    children: [
                      const Text('本次连接的根目录提醒阈值'),
                      DropdownButton<int>(
                        icon: const WorkspaceIcon(WorkspaceGlyph.arrowDropDown),
                        value: _diskWarningPercent,
                        onChanged: (value) {
                          if (value != null) {
                            setState(() => _diskWarningPercent = value);
                          }
                        },
                        items: [
                          for (final value in const [70, 80, 85, 90, 95])
                            DropdownMenuItem(
                              value: value,
                              child: Text('$value%'),
                            ),
                        ],
                      ),
                    ],
                  ),
                ],
                if (system && text.isNotEmpty)
                  _RawReadings(
                    text: text
                        .split('\n')
                        .where((line) => !line.startsWith('BOOT '))
                        .join('\n'),
                  ),
              ],
            ),
          ),
        ),
        if (!system && reading != null && text.isNotEmpty)
          _ProbeResults(
            key: ValueKey(_selected),
            probe: _selected,
            output: text,
            inspect: request == null && !stale
                ? (id) => _queryResource(reading, id)
                : null,
          ),
      ],
    );
  }
}

class _ProbePicker extends StatelessWidget {
  const _ProbePicker({required this.selected, required this.onChanged});

  final ManagementProbe selected;
  final ValueChanged<ManagementProbe>? onChanged;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Wrap(
        spacing: WorkspaceSpace.sm,
        children: [
          for (final area in ManagementArea.values)
            ChoiceChip(
              label: Text(area.label),
              selected: selected.area == area,
              onSelected: onChanged == null
                  ? null
                  : (enabled) {
                      if (!enabled) return;
                      onChanged!(
                        ManagementProbe.values.firstWhere(
                          (probe) => probe.area == area,
                        ),
                      );
                    },
            ),
        ],
      ),
      const SizedBox(height: WorkspaceSpace.sm),
      InputDecorator(
        decoration: const InputDecoration(labelText: '只读查询项目'),
        child: DropdownButtonHideUnderline(
          child: DropdownButton<ManagementProbe>(
            icon: const WorkspaceIcon(WorkspaceGlyph.arrowDropDown),
            isExpanded: true,
            itemHeight: null,
            value: selected,
            onChanged: onChanged == null
                ? null
                : (value) {
                    if (value != null && value != selected) onChanged!(value);
                  },
            items: [
              for (final probe in ManagementProbe.values)
                if (probe.area == selected.area)
                  DropdownMenuItem(value: probe, child: Text(probe.label)),
            ],
          ),
        ),
      ),
    ],
  );
}

String _time(DateTime value) => value.toString().split('.').first;

String _probeMessage(ProbeStatus status) => switch (status) {
  ProbeStatus.ready => '已读取',
  ProbeStatus.empty => '查询成功，没有条目',
  ProbeStatus.busy => '命令通道正忙，请稍后重试。',
  ProbeStatus.permission => '当前 SSH 账号权限不足。',
  ProbeStatus.unavailable => '服务器工具或服务不可用。',
  ProbeStatus.timedOut => '查询超时，请手动重试。',
  ProbeStatus.tooLarge => '结果超过 32 KiB，仅显示已收到的完整行。',
  ProbeStatus.cancelled => '已取消本地等待，远端查询可能仍在运行。',
  ProbeStatus.expired => '连接已失效。',
  ProbeStatus.failed => '查询失败，请核对资源、服务器工具和系统版本。',
};

class _SnapshotStatus extends StatelessWidget {
  const _SnapshotStatus({
    required this.status,
    required this.stale,
    required this.reading,
  });

  final ProbeStatus status;
  final bool stale;
  final _Reading? reading;

  @override
  Widget build(BuildContext context) {
    final snapshot = reading;
    final partial = snapshot?.result.status == ProbeStatus.tooLarge;
    if (status == ProbeStatus.ready || status == ProbeStatus.empty) {
      return WorkspaceStatus(
        '${stale ? '快照已过期' : '手动快照'} · ${_time(snapshot!.at)}'
        '${status == ProbeStatus.empty ? ' · 无条目' : ''}',
        tone: stale ? WorkspaceTone.warning : WorkspaceTone.neutral,
        icon: WorkspaceGlyph.history,
      );
    }
    final warning =
        status == ProbeStatus.tooLarge || status == ProbeStatus.cancelled;
    return WorkspaceNotice(
      tone: warning ? WorkspaceTone.warning : WorkspaceTone.error,
      icon: warning
          ? WorkspaceGlyph.warningAmberRounded
          : WorkspaceGlyph.errorOutline,
      message: _probeMessage(status),
      description: snapshot == null
          ? null
          : '${stale ? '上次快照已过期' : '手动快照'}'
                '${partial ? ' · 已截断' : ''} · ${_time(snapshot.at)}',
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
    expansionAnimationStyle: MediaQuery.disableAnimationsOf(context)
        ? AnimationStyle.noAnimation
        : const AnimationStyle(
            duration: WorkspaceMotion.panel,
            curve: WorkspaceMotion.curve,
          ),
    onExpansionChanged: (expanded) => setState(() => _expanded = expanded),
    trailing: AnimatedRotation(
      turns: _expanded ? 0.5 : 0,
      duration: WorkspaceMotion.duration(context, WorkspaceMotion.control),
      curve: WorkspaceMotion.curve,
      child: const WorkspaceIcon(WorkspaceGlyph.expandMore),
    ),
    children: [SelectableText(widget.text, style: WorkspaceType.mono)],
  );
}
