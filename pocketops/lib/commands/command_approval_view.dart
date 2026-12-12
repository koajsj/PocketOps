part of 'command_assistant_page.dart';

typedef _ReviewDecision = ({bool impactConfirmed});

ButtonStyle? _approvalStyle(BuildContext context, CommandIntent intent) {
  return intent.highRisk ? destructiveStyle(context) : null;
}

class _ReviewDialog extends StatefulWidget {
  const _ReviewDialog({
    required this.intent,
    required this.route,
    required this.stillCurrent,
  });

  final CommandIntent intent;
  final List<String> route;
  final bool Function() stillCurrent;

  @override
  State<_ReviewDialog> createState() => _ReviewDialogState();
}

class _ReviewDialogState extends State<_ReviewDialog> {
  late final Timer _ticker;
  late final ValueNotifier<int> _seconds;
  bool _confirmed = false;

  @override
  void initState() {
    super.initState();
    _seconds = ValueNotifier(widget.intent.remainingSeconds);
    _ticker = Timer.periodic(const Duration(seconds: 1), (timer) {
      _seconds.value = widget.intent.remainingSeconds;
      if (!widget.stillCurrent() || _seconds.value == 0) {
        timer.cancel();
        setState(() {});
      }
    });
  }

  @override
  void dispose() {
    _ticker.cancel();
    _seconds.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final intent = widget.intent;
    final seconds = intent.remainingSeconds;
    final valid = widget.stillCurrent() && seconds > 0;
    final label = Theme.of(context).textTheme.labelLarge;
    return AlertDialog(
      scrollable: true,
      title: const Text('审阅本次命令'),
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          WorkspaceNotice(
            tone: switch (intent.risk) {
              CommandRisk.readOnly => WorkspaceTone.info,
              CommandRisk.modifying => WorkspaceTone.warning,
              _ => WorkspaceTone.error,
            },
            icon: intent.risk == CommandRisk.readOnly
                ? WorkspaceGlyph.infoOutline
                : WorkspaceGlyph.warningAmberRounded,
            message: switch (intent.risk) {
              CommandRisk.readOnly => '常见只读命令',
              CommandRisk.modifying => '可能修改文件系统',
              CommandRisk.high => '高风险 · 影响未确定',
              CommandRisk.destructive => '高风险 · 可能永久破坏数据',
            },
            description: switch (intent.risk) {
              CommandRisk.readOnly => '预期只查询信息，仍需核对环境和输出范围。',
              CommandRisk.modifying => '可能创建目录、文件或修改文件时间。',
              CommandRisk.high => '请逐项检查参数、权限和服务器环境。',
              CommandRisk.destructive => '请核对操作范围与备份，删除后可能无法恢复。',
            },
          ),
          const SizedBox(height: WorkspaceSpace.lg),
          Text('服务器', style: label),
          SelectableText(
            endpointLabel(intent.endpoint),
            style: WorkspaceType.mono,
          ),
          const SizedBox(height: WorkspaceSpace.sm),
          Text('账号', style: label),
          SelectableText(intent.username, style: WorkspaceType.mono),
          if (widget.route.length > 1) ...[
            const SizedBox(height: WorkspaceSpace.sm),
            Text('逐跳路径', style: label),
            Text(widget.route.join(' → '), style: WorkspaceType.mono),
          ],
          const SizedBox(height: WorkspaceSpace.lg),
          Text('完整命令', style: label),
          SelectableText(intent.command, style: WorkspaceType.mono),
          const SizedBox(height: WorkspaceSpace.md),
          if (intent.highRisk)
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              value: _confirmed,
              onChanged: valid
                  ? (value) => setState(() => _confirmed = value ?? false)
                  : null,
              title: const Text('我已核对目标、权限及可能产生的影响'),
              controlAffinity: ListTileControlAffinity.leading,
            ),
          if (valid)
            ValueListenableBuilder<int>(
              valueListenable: _seconds,
              builder: (context, remaining, _) =>
                  Text('剩余 $remaining 秒。批准后仍需单独提交。'),
            )
          else
            const Text('审阅已失效，请返回草稿重新审阅。'),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('返回草稿'),
        ),
        FilledButton(
          style: _approvalStyle(context, intent),
          onPressed: valid && (!intent.highRisk || _confirmed)
              ? () => Navigator.pop(context, (impactConfirmed: _confirmed))
              : null,
          child: Text(intent.highRisk ? '批准高风险命令' : '批准本次命令'),
        ),
      ],
    );
  }
}
