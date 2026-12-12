part of 'management_page.dart';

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
    final warning =
        last.diskUsage != null && last.diskUsage! * 100 >= diskWarningPercent;
    final memory = last.memoryKiB;
    final swap = last.swapKiB;
    final available = freeSwap == null ? '未知' : '${freeSwap ~/ 1024} MiB';
    String rate(int bytes) =>
        '${(bytes * 1000 / elapsed / 1024).toStringAsFixed(1)} KiB/s';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        WorkspaceHeading(
          last.distribution ?? last.system,
          detail: last.distribution == null ? null : last.system,
        ),
        if (last.uptime case final duration?)
          Text('已运行 ${duration.inDays} 天 ${duration.inHours % 24} 小时'),
        if (last.load case final load?) Text('1 / 5 / 15 分钟负载 · $load'),
        const SizedBox(height: WorkspaceSpace.md),
        WorkspacePanel(
          child: Padding(
            padding: WorkspaceSpace.page,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  '本次连接 · 最近 ${samples.length} 份手动快照',
                  style: Theme.of(context).textTheme.titleSmall,
                ),
                _HistoryRow(
                  label: 'CPU 使用率',
                  points: cpu,
                  color: colors.primary,
                  absent: '需要两次可比较的读取',
                ),
                _HistoryRow(
                  label: '内存使用率',
                  points: samples.map((sample) => sample.memoryUsage).toList(),
                  color: colors.primary,
                ),
                if (memory != null)
                  Text('物理内存 ${(memory / 1024).toStringAsFixed(1)} MiB'),
                if (swap != null)
                  Text(
                    '交换空间 ${(swap / 1024).toStringAsFixed(1)} MiB'
                    ' · 可用 $available',
                  ),
                _HistoryRow(
                  label: '根目录使用率',
                  points: samples.map((sample) => sample.diskUsage).toList(),
                  color: warning
                      ? WorkspaceTone.warning.color(context)
                      : colors.primary,
                ),
                if (warning)
                  WorkspaceStatus(
                    '根目录已用空间达到 $diskWarningPercent% 提醒阈值',
                    tone: WorkspaceTone.warning,
                    icon: WorkspaceGlyph.warningAmberRounded,
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(height: WorkspaceSpace.lg),
        const WorkspaceHeading('网络流量', detail: '全部接口，包含本地回环'),
        if (last.receivedBytes != null && last.sentBytes != null)
          Text('累计接收 ${last.receivedBytes} B · 发送 ${last.sentBytes} B')
        else
          const Text('接口计数不可用'),
        if (elapsed > 0 &&
            receivedDelta != null &&
            receivedDelta >= 0 &&
            sentDelta != null &&
            sentDelta >= 0)
          Text('两次快照间平均接收 ${rate(receivedDelta)} · 发送 ${rate(sentDelta)}')
        else
          const Text('平均速率需要同一次开机的两份可比较快照。'),
        const Divider(height: WorkspaceSpace.xl),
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
    final labelText = value == null
        ? absent
        : '${(value * 100).toStringAsFixed(1)}%';
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: WorkspaceSpace.sm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: WorkspaceSpace.sm,
            children: [
              Text(label, style: theme.textTheme.titleSmall),
              Text(
                labelText,
                style: value == null
                    ? theme.textTheme.bodySmall
                    : theme.textTheme.titleLarge?.merge(WorkspaceType.mono),
              ),
            ],
          ),
          if (points.whereType<double>().length > 1)
            Semantics(
              label: '按读取顺序，最近的记录在右侧',
              value: points
                  .map(
                    (point) => point == null
                        ? '不可用'
                        : '${(point * 100).toStringAsFixed(1)}%',
                  )
                  .join('，'),
              child: SizedBox(
                height: 32,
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
    final width = size.width / 24;
    if (width < 2) return;
    for (final (index, value) in points.indexed) {
      if (value == null) continue;
      final height = size.height * value.clamp(0.0, 1.0);
      final left = size.width - (points.length - index) * width;
      canvas.drawRect(
        Rect.fromLTWH(left, size.height - height, width - 1, height),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _SamplesPainter oldDelegate) =>
      color != oldDelegate.color ||
      !foundation.listEquals(points, oldDelegate.points);
}
