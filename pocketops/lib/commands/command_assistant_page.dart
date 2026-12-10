import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../ui/workspace_components.dart';
import '../ssh/workspace.dart';
import 'command_catalog.dart';
import 'command_library.dart';

/// An offline draft editor. Remote execution goes through the connection's
/// one-time approval gateway and never through the terminal input stream.
class CommandAssistantPage extends StatefulWidget {
  const CommandAssistantPage({super.key, this.connection});

  final VerifiedConnection? connection;

  @override
  State<CommandAssistantPage> createState() => _CommandAssistantPageState();
}

class _CommandAssistantPageState extends State<CommandAssistantPage> {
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
  final _draft = TextEditingController();
  final _search = TextEditingController();
  late final _library = CommandLibrary(
    onSaveFailure: () {
      if (mounted) setState(() {});
    },
  );
  bool _loading = true;
  bool _running = false;
  bool _favoritesOnly = false;
  String? _result;
  static const _interruptedResult = '连接已失效。若命令已经提交，请在服务器核对结果。';
  int _version = 0;
  CommandIntent? _approved;
  bool _impactConfirmed = false;
  Timer? _approvalTicker;
  bool _completing = false;
  String? _completionStatus;
  List<String> _candidates = const [];
  TextEditingValue? _completionDraft;
  ({int start, int end, bool quoted})? _completionRange;
  Completer<void>? _completionRequest;

  static final _plainPrefix = RegExp(r'^[ ]*(?:[a-zA-Z0-9_.+/-]+[ ]+)*$');
  static final _quotedPath = RegExp(
    r"(?:^| )('(?:/|\./|\.\./)[a-zA-Z0-9_.+/ -]*')(?= |$)",
  );
  static final _word = RegExp(r'^[a-zA-Z0-9_][a-zA-Z0-9_.+-]*$');
  static final _path = RegExp(r'^(?:/|\./|\.\./)[a-zA-Z0-9_.+/-]*$');

  @override
  void initState() {
    super.initState();
    _draft.addListener(_draftChanged);
    _search.addListener(_searchChanged);
    _load();
    _watchConnection(widget.connection);
  }

  Future<void> _load() async {
    await _library.load();
    if (mounted) setState(() => _loading = false);
  }

  void _searchChanged() => setState(() {});

  void _draftChanged() {
    _version++;
    _cancelCompletion();
    _candidates = const [];
    _completionDraft = null;
    _completionStatus = null;
    _clearApproval();
    if (mounted) setState(() {});
  }

  void _watchConnection(VerifiedConnection? connection) {
    if (connection == null) return;
    connection.closed.then((_) {
      if (!mounted || widget.connection != connection) return;
      _clearApproval();
      _cancelCompletion();
      setState(() {
        _version++;
        _candidates = const [];
        _completionDraft = null;
        _completionStatus = '补全请求已过期。';
        _result = _interruptedResult;
      });
    });
  }

  @override
  void didUpdateWidget(covariant CommandAssistantPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.connection != widget.connection) {
      oldWidget.connection?.revokeApproval();
      _clearApproval();
      _cancelCompletion();
      _version++;
      _candidates = const [];
      _completionDraft = null;
      _completionStatus = null;
      _result = _running ? _interruptedResult : null;
      _watchConnection(widget.connection);
    }
  }

  @override
  void dispose() {
    _cancelCompletion();
    _clearApproval();
    _draft.removeListener(_draftChanged);
    _search.removeListener(_searchChanged);
    _draft.dispose();
    _search.dispose();
    super.dispose();
  }

  void _useTemplate(CommandTemplate template, [String? command]) {
    final text = command ?? template.command;
    _draft.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
  }

  Future<void> _chooseTemplate(CommandTemplate template) async {
    if (!template.unitFilter) {
      _useTemplate(template);
      return;
    }
    final unit = TextEditingController();
    final choice = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(template.title),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(template.explanation),
            const SizedBox(height: 12),
            TextField(
              controller: unit,
              maxLength: 128,
              decoration: const InputDecoration(
                labelText: '服务单元（可选）',
                helperText: '只允许英文字母、数字和 . _ @ : -',
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () {
              final value = unit.text.trim();
              if (value.isEmpty) {
                Navigator.pop(context, template.command);
              } else {
                final command = template.withUnit(value);
                if (command != null) {
                  Navigator.pop(context, command);
                } else {
                  ScaffoldMessenger.of(context)
                      .showSnackBar(const SnackBar(content: Text('服务单元名称无效。')));
                }
              }
            },
            child: const Text('放入草稿'),
          ),
        ],
      ),
    );
    unit.dispose();
    if (choice != null && mounted) _useTemplate(template, choice);
  }

  Future<void> _complete() async {
    final connection = widget.connection;
    final value = _draft.value;
    final text = value.text;
    final cursor = value.selection.baseOffset;
    if (connection == null || !connection.isActive || _completing) return;
    if (cursor <= 0 ||
        cursor > text.length ||
        !value.selection.isCollapsed ||
        (value.isComposingRangeValid && !value.composing.isCollapsed)) {
      return;
    }
    var start = cursor;
    var end = cursor;
    var quoted = false;
    for (final match in _quotedPath.allMatches(text)) {
      final tokenStart =
          match.start + (text.codeUnitAt(match.start) == 32 ? 1 : 0);
      if (cursor > tokenStart + 1 && cursor < match.end) {
        start = tokenStart;
        end = match.end;
        quoted = true;
        break;
      }
    }
    if (!quoted) {
      while (start > 0 && text.codeUnitAt(start - 1) != 32) {
        start--;
      }
      while (end < text.length && text.codeUnitAt(end) != 32) {
        end++;
      }
    }
    final token = text.substring(start, end);
    final path = quoted || _path.hasMatch(token);
    final previous = text.substring(0, start);
    final prefix = text.substring(start + (quoted ? 1 : 0), cursor);
    if (prefix.isEmpty ||
        !_plainPrefix.hasMatch(previous) ||
        (path
            ? prefix.length > 128
            : !_word.hasMatch(token) ||
                  previous.trim().isNotEmpty ||
                  prefix.length > 64)) {
      setState(
        () => _completionStatus =
            '可补全首个命令名和以 /、./、../ 开头的路径。路径有空格时可加单引号，光标放在引号内。',
      );
      return;
    }

    final version = _version;
    final request = Completer<void>();
    setState(() {
      _completing = true;
      _completionRequest = request;
      _candidates = const [];
      _completionDraft = null;
      _completionStatus = '正在请求 Bash 候选…';
    });
    final result = await connection.completeBash(
      prefix,
      path: path,
      cancel: request.future,
    );
    if (!mounted) return;
    setState(() {
      _completing = false;
      _completionRequest = null;
      if (widget.connection != connection ||
          !connection.isActive ||
          version != _version ||
          _draft.value != value) {
        _completionStatus = '补全请求已过期。';
        return;
      }
      if (request.isCompleted) {
        _completionStatus = '已取消补全。';
        return;
      }
      _completionStatus = switch (result.status) {
        CompletionStatus.candidates => null,
        CompletionStatus.empty => '没有匹配的${path ? '简单路径' : '命令名'}。',
        CompletionStatus.unsupported => '服务器不支持此 Bash 补全方式，可在终端使用真实 Tab。',
        CompletionStatus.permissionDenied => '服务器拒绝打开补全通道。',
        CompletionStatus.timeout => '补全超时。',
        CompletionStatus.expired => '补全请求已过期。',
        CompletionStatus.failed => '补全响应不可用。',
      };
      _candidates = result.candidates;
      _completionDraft = value;
      _completionRange = (start: start, end: end, quoted: quoted);
    });
  }

  void _cancelCompletion() {
    final request = _completionRequest;
    if (request != null && !request.isCompleted) request.complete();
  }

  void _applyCandidate(String candidate) {
    final value = _draft.value;
    final range = _completionRange;
    if (range == null ||
        _completionDraft != value ||
        widget.connection?.isActive != true)
      return;
    final (start: start, end: end, quoted: quoted) = range;
    final replacement = quoted || candidate.contains(' ')
        ? "'$candidate'"
        : candidate;
    _draft.value = TextEditingValue(
      text: value.text.replaceRange(start, end, replacement),
      selection: TextSelection.collapsed(offset: start + replacement.length),
    );
  }

  void _clearApproval() {
    _approvalTicker?.cancel();
    _approvalTicker = null;
    _approved = null;
    _impactConfirmed = false;
    widget.connection?.revokeApproval();
  }

  Future<void> _review() async {
    final connection = widget.connection;
    final text = _draft.text;
    if (_loading ||
        connection == null ||
        !connection.isActive ||
        _running ||
        text.trim().isEmpty ||
        text.length > 4096 ||
        (_draft.value.isComposingRangeValid &&
            !_draft.value.composing.isCollapsed)) {
      return;
    }
    final source = commandTemplates.any((template) => template.command == text)
        ? CommandSource.template
        : CommandSource.draft;
    final int version = _version;
    _clearApproval();
    CommandIntent intent;
    try {
      intent = connection.createIntent(text, source: source);
    } catch (_) {
      setState(() => _result = '草稿无法审阅，请检查命令和连接状态。');
      return;
    }
    bool impactConfirmed = false;
    Timer? expiryTimer;
    final approved = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, updateDialog) {
          expiryTimer ??= Timer.periodic(const Duration(seconds: 1), (_) {
            if (!dialogContext.mounted) return;
            updateDialog(() {});
          });
          final valid =
              connection.isActive &&
              _version == version &&
              intent.remainingSeconds > 0;
          return AlertDialog(
            title: const Text('确认执行命令'),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('目标：${intent.targetLabel}'),
                  if (connection.routeLabels.length > 1)
                    Text('路径：${connection.routeLabels.join(" → ")}'),
                  Text(switch (intent.risk) {
                    CommandRisk.readOnly => '风险提示：常见只读命令',
                    CommandRisk.modifying => '风险提示：可能创建文件或目录',
                    CommandRisk.high => '风险提示：影响取决于命令、远端环境和权限',
                    CommandRisk.destructive => '风险提示：可能永久删除或破坏数据',
                  }),
                  const SizedBox(height: 12),
                  const Text('完整命令'),
                  SelectableText(intent.command),
                  const SizedBox(height: 12),
                  Text(
                    valid
                        ? '确认有效期：${intent.remainingSeconds} 秒'
                        : '确认已失效，请重新审阅。',
                  ),
                  if (intent.highRisk)
                    CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      value: impactConfirmed,
                      onChanged: valid
                          ? (value) => updateDialog(
                              () => impactConfirmed = value ?? false,
                            )
                          : null,
                      title: const Text('我已核对目标、权限及可能产生的影响'),
                      controlAffinity: ListTileControlAffinity.leading,
                    ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext, false),
                child: const Text('取消'),
              ),
              FilledButton(
                onPressed: valid && (!intent.highRisk || impactConfirmed)
                    ? () => Navigator.pop(dialogContext, true)
                    : null,
                child: const Text('批准本次命令'),
              ),
            ],
          );
        },
      ),
    );
    expiryTimer?.cancel();
    if (!mounted) {
      connection.revokeApproval();
      return;
    }
    if (approved != true ||
        widget.connection != connection ||
        !connection.isActive ||
        _version != version ||
        _draft.text != intent.command) {
      connection.revokeApproval();
      return;
    }
    setState(() {
      _approved = intent;
      _impactConfirmed = impactConfirmed;
      _result = null;
    });
    _approvalTicker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      setState(() {
        if (intent.remainingSeconds == 0 || !connection.isActive) {
          _clearApproval();
          _result = '审批已过期，请重新审阅。';
        }
      });
    });
  }

  Future<void> _submit() async {
    final connection = widget.connection;
    final intent = _approved;
    final impactConfirmed = _impactConfirmed;
    if (connection == null || intent == null || _running) return;
    if (!connection.isActive ||
        intent.remainingSeconds <= 0 ||
        _draft.text != intent.command) {
      setState(() {
        _clearApproval();
        _result = '审批已过期，请重新审阅。';
      });
      return;
    }
    _approvalTicker?.cancel();
    _approvalTicker = null;
    setState(() {
      _approved = null;
      _impactConfirmed = false;
      _running = true;
      _result = null;
    });
    try {
      final result = await connection.executeApproved(
        intent,
        impactConfirmed: impactConfirmed,
      );
      if (!mounted || widget.connection != connection || !connection.isActive)
        return;
      if (result.outcome == CommandOutcome.succeeded ||
          result.outcome == CommandOutcome.failed) {
        for (final template in commandTemplates) {
          if (template.command == intent.command) {
            _library.record(template.id);
            break;
          }
        }
      }
      final status = switch (result.outcome) {
        CommandOutcome.notSubmitted => '命令未提交。',
        CommandOutcome.submittedUnknown => '结果未知，远端命令可能仍在执行，请在服务器核对。',
        CommandOutcome.succeeded => '执行成功（退出码 ${result.exitCode}）。',
        CommandOutcome.failed => '执行失败（退出码 ${result.exitCode ?? '未知'}）。',
      };
      final resultLabel = _draft.text == intent.command
          ? status
          : '上次提交：$status';
      setState(
        () => _result = result.output.isEmpty
            ? resultLabel
            : '$resultLabel\n${_visibleOutput(result.output)}',
      );
    } catch (_) {
      if (mounted && widget.connection == connection) {
        setState(() => _result = '结果未知，远端命令可能仍在执行，请在服务器核对。');
      }
    } finally {
      if (mounted) setState(() => _running = false);
    }
  }

  String _visibleOutput(String output) {
    final bounded = output.length > 32768 ? output.substring(0, 32768) : output;
    return bounded.replaceAll(
      RegExp(
        r'[\x00-\x08\x0B\x0C\x0E-\x1F\x7F-\x9F\u061C\u200E\u200F\u202A-\u202E\u2066-\u2069]',
      ),
      '�',
    );
  }

  @override
  Widget build(BuildContext context) {
    final query = _search.text.trim().toLowerCase();
    final visible = commandTemplates.where((template) {
      final matches =
          query.isEmpty ||
          '${template.title} ${template.category} ${template.command} ${template.explanation}'
              .toLowerCase()
              .contains(query);
      return matches &&
          (!_favoritesOnly || _library.favorites.contains(template.id));
    }).toList();
    final connected = widget.connection?.isActive == true;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        if (!connected) ...[
          const WorkspaceNotice(
            icon: Icons.link_off,
            message: '未连接服务器',
            description: '可以浏览离线模板并准备草稿。连接后可请求补全，命令需审阅后提交。',
          ),
          const SizedBox(height: 16),
        ],
        Semantics(
          identifier: 'command-draft',
          child: TextField(
            controller: _draft,
            minLines: 2,
            maxLines: 6,
            maxLength: 4096,
            decoration: const InputDecoration(
              labelText: '命令草稿',
              border: OutlineInputBorder(),
              helperText: '按需查询 Bash 命令名或简单路径。相对路径取自 SSH 默认工作目录。',
            ),
          ),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            OutlinedButton.icon(
              onPressed: connected && !_completing && !_running
                  ? _complete
                  : null,
              icon: const Icon(Icons.more_horiz),
              label: const Text('Bash 补全'),
            ),
            if (_completing)
              TextButton(
                onPressed: _cancelCompletion,
                child: const Text('取消补全'),
              ),
            FilledButton.icon(
              onPressed:
                  connected &&
                      !_loading &&
                      !_running &&
                      _approved == null &&
                      _draft.text.trim().isNotEmpty &&
                      (!_draft.value.isComposingRangeValid ||
                          _draft.value.composing.isCollapsed)
                  ? _review
                  : null,
              icon: const Icon(Icons.fact_check_outlined),
              label: Text(_running ? '正在等待结果' : '审阅命令'),
            ),
          ],
        ),
        if (_completionStatus case final status?)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: WorkspaceNotice(icon: Icons.code, message: status),
          ),
        if (_candidates.isNotEmpty)
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              for (final candidate in _candidates)
                ActionChip(
                  label: Text(candidate),
                  onPressed: () => _applyCandidate(candidate),
                ),
            ],
          ),
        if (_approved case final approval?) ...[
          const SizedBox(height: 8),
          Text('本次审批还可使用 ${approval.remainingSeconds} 秒。'),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              FilledButton(
                onPressed: connected ? _submit : null,
                child: const Text('提交已批准命令'),
              ),
              TextButton(
                onPressed: () => setState(_clearApproval),
                child: const Text('撤销审批'),
              ),
            ],
          ),
        ],
        if (_result != null) ...[
          const SizedBox(height: 12),
          WorkspacePanel(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Semantics(header: true, child: const Text('执行结果')),
                  const SizedBox(height: 8),
                  SelectableText(
                    _result!,
                    style: const TextStyle(fontFamily: 'monospace'),
                  ),
                ],
              ),
            ),
          ),
        ],
        const SizedBox(height: 24),
        Text('常见任务', style: Theme.of(context).textTheme.titleLarge),
        const Text('选择任务查看说明并准备可编辑的命令。'),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            for (final id in _guidedTasks)
              ActionChip(
                label: Text(templatesById[id]!.title),
                onPressed: () => _showGuidedTask(templatesById[id]!),
              ),
          ],
        ),
        const SizedBox(height: 24),
        Text('命令模板', style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 8),
        TextField(
          controller: _search,
          decoration: const InputDecoration(
            labelText: '搜索命令或用途',
            prefixIcon: Icon(Icons.search),
            border: OutlineInputBorder(),
          ),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('只看收藏'),
          value: _favoritesOnly,
          onChanged: _loading
              ? null
              : (value) => setState(() => _favoritesOnly = value),
        ),
        if (_loading) const LinearProgressIndicator(),
        if (!_loading && !_library.persistent)
          const Text('本次收藏和历史仅保存在当前页面，无法写入本地存储。'),
        if (visible.isEmpty && !_loading)
          WorkspaceEmptyState(
            icon: _favoritesOnly ? Icons.star_border : Icons.search,
            title: _favoritesOnly && query.isEmpty ? '尚未收藏模板' : '没有匹配的模板',
          ),
        for (final template in visible)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: WorkspacePanel(
              child: ListTile(
                title: Text(template.title),
                subtitle: Text(
                  '${template.category} · ${template.explanation}\n${template.privileges}\n命令：${template.command}',
                ),
                isThreeLine: true,
                onTap: () => _chooseTemplate(template),
                trailing: IconButton(
                  tooltip: _library.favorites.contains(template.id)
                      ? '取消收藏'
                      : '收藏',
                  onPressed: _loading
                      ? null
                      : () => setState(() => _library.toggle(template.id)),
                  icon: Icon(
                    _library.favorites.contains(template.id)
                        ? Icons.star
                        : Icons.star_border,
                  ),
                ),
              ),
            ),
          ),
        if (!_loading && _library.history.isNotEmpty) ...[
          const SizedBox(height: 20),
          Text('最近使用', style: Theme.of(context).textTheme.titleLarge),
          const Text('仅保存内置模板标识和时间。'),
          for (final item in _library.history.take(10))
            ListTile(
              title: Text(templatesById[item.id]!.title),
              subtitle: Text(
                DateTime.fromMillisecondsSinceEpoch(item.timestamp)
                    .toLocal()
                    .toString(),
              ),
              onTap: () => _chooseTemplate(templatesById[item.id]!),
            ),
        ],
      ],
    );
  }

  Future<void> _showGuidedTask(CommandTemplate template) async {
    final selected = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(template.title),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(template.explanation),
              const SizedBox(height: 8),
              Text(template.privileges),
              const SizedBox(height: 12),
              const Text('命令草稿'),
              SelectableText(template.command),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('准备草稿'),
          ),
        ],
      ),
    );
    if (selected == true && mounted) await _chooseTemplate(template);
  }
}
