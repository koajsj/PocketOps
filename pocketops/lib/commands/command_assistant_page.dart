import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../profiles/profile_store.dart' show endpointLabel;
import '../ssh/workspace.dart';
import '../ui/workspace_components.dart';
import '../ui/workspace_icon.dart';
import 'command_catalog.dart';
import 'command_library.dart';

part 'command_approval_view.dart';
part 'command_catalog_view.dart';

typedef _CommandFeedback = ({String message, WorkspaceTone tone});

/// An offline draft editor. Remote execution goes through the connection's
/// one-time approval gateway and never through the terminal input stream.
class CommandAssistantPage extends StatefulWidget {
  const CommandAssistantPage({super.key, this.connection});

  final VerifiedConnection? connection;

  @override
  State<CommandAssistantPage> createState() => _CommandAssistantPageState();
}

class _CommandAssistantPageState extends State<CommandAssistantPage> {
  var _draft = TextEditingController();
  VerifiedConnection? _connection;
  Route<dynamic>? _draftDialog;
  final _scroll = ScrollController();
  CommandTemplate? _selectedTemplate;
  String? _templateText;
  late final _library = CommandLibrary(
    onSaveFailure: () {
      if (mounted) setState(() {});
    },
  );
  bool _loading = true;
  bool _running = false;
  _CommandFeedback? _result;
  String _output = '';
  static const _interruptedResult = (
    message: '上一次连接已中断，执行结果未知。请在原服务器核对。',
    tone: WorkspaceTone.warning,
  );
  static const _expired = (
    message: '审批已过期，请重新审阅。',
    tone: WorkspaceTone.warning,
  );
  static const _unknown = (
    message: '结果未知，远端命令可能仍在执行，请在服务器核对。',
    tone: WorkspaceTone.warning,
  );
  int _version = 0;
  CommandIntent? _approved;
  Timer? _approvalTicker;
  final _remaining = ValueNotifier<int>(0);
  bool get _completing => _completionRequest != null;
  String? _completionStatus;
  List<String> _candidates = const [];
  TextEditingValue? _completionDraft;
  bool _localCandidates = false;
  ({int start, int end, bool quoted})? _completionRange;
  Completer<void>? _completionRequest;

  static final _plainPrefix = RegExp(r'^[ ]*(?:[a-zA-Z0-9_.+/-]+[ ]+)*$');
  static final _quotedPath = RegExp(
    r"(?:^| )('(?:/|\./|\.\./)[^'\r\n]*')(?= |$)",
  );
  static final _word = RegExp(r'^[a-zA-Z0-9_][a-zA-Z0-9_.+-]*$');

  @override
  void initState() {
    super.initState();
    _draft.addListener(_draftChanged);
    _load();
    _bindConnection(widget.connection);
  }

  Future<void> _load() async {
    await _library.load();
    if (mounted) setState(() => _loading = false);
  }

  void _draftChanged() {
    // TextField and the action row listen to edits directly. Only rebuild the
    // rest of the page if a visible template, suggestion or approval changed.
    final reset =
        _approved != null ||
        _completionStatus != null ||
        _candidates.isNotEmpty ||
        (_selectedTemplate != null && _templateText != _draft.text);
    if (_templateText != _draft.text) {
      _selectedTemplate = null;
      _templateText = null;
    }
    _version++;
    _retireCompletion();
    _completionStatus = null;
    _clearApproval();
    if (reset && mounted) setState(() {});
  }

  void _bindConnection(VerifiedConnection? connection) {
    if (identical(_connection, connection)) return;
    // Each verified connection owns exactly one immutable SSH attempt.
    // Preserve drafts prepared offline, but retire the old editor and its undo
    // history as soon as its session ends, even before the parent rebuilds.
    if (_connection != null) {
      final previous = _draft..removeListener(_draftChanged);
      _draft = TextEditingController()..addListener(_draftChanged);
      final dialog = _draftDialog;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        previous.clear();
        previous.dispose();
        if (dialog != null && dialog.isActive) {
          dialog.navigator?.removeRoute(dialog);
        }
      });
      _selectedTemplate = null;
      _templateText = null;
      _clearApproval();
      _retireCompletion();
      _version++;
      _completionStatus = null;
      _output = '';
      _result = _running || _result == _unknown || _result == _interruptedResult
          ? _interruptedResult
          : null;
      _running = false;
    }
    _connection = connection;
    if (connection == null) return;
    // Keep a warning about the prior server until the next review. Never
    // carry the command or its output into this connection.
    connection.closed.then((_) {
      if (!mounted || !identical(_connection, connection)) return;
      setState(() => _bindConnection(null));
    });
  }

  @override
  void didUpdateWidget(covariant CommandAssistantPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.connection, widget.connection)) {
      _bindConnection(widget.connection);
    }
  }

  Future<T?> _showDraftDialog<T>({
    required WidgetBuilder builder,
    bool barrierDismissible = true,
  }) async {
    if (_draftDialog != null) return null;
    final owner = _draft;
    final dialog = DialogRoute<T>(
      context: context,
      animationStyle: WorkspaceMotion.dialog(context),
      builder: builder,
      barrierDismissible: barrierDismissible,
    );
    _draftDialog = dialog;
    final navigator = Navigator.of(context, rootNavigator: true);
    final choice = await navigator.push(dialog);
    if (identical(_draftDialog, dialog)) _draftDialog = null;
    return mounted && identical(owner, _draft) ? choice : null;
  }

  @override
  void dispose() {
    _retireCompletion();
    _clearApproval();
    _draft.removeListener(_draftChanged);
    _draft.dispose();
    _remaining.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _useTemplate(CommandTemplate template, [String? command]) {
    FocusManager.instance.primaryFocus?.unfocus();
    final text = command ?? template.command;
    setState(() {
      _selectedTemplate = template;
      _templateText = text;
    });
    final value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
    if (_draft.value == value) {
      // Selecting another template with the same text still changes provenance.
      _draftChanged();
    } else {
      _draft.value = value;
    }
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  Future<void> _chooseTemplate(CommandTemplate template) async {
    if (!template.unitFilter) {
      _useTemplate(template);
      return;
    }
    final form = GlobalKey<FormState>();
    var unit = '';
    final choice = await _showDraftDialog<String>(
      builder: (context) => AlertDialog(
        scrollable: true,
        title: Text(template.title),
        content: Form(
          key: form,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(template.explanation),
              Text(template.privileges),
              const SizedBox(height: WorkspaceSpace.sm),
              SelectableText(template.command, style: WorkspaceType.mono),
              const SizedBox(height: WorkspaceSpace.md),
              TextFormField(
                maxLength: 128,
                onChanged: (text) => unit = text.trim(),
                validator: (_) =>
                    unit.isEmpty || template.withUnit(unit) != null
                    ? null
                    : '请输入以字母或数字开头的服务单元名称。',
                autovalidateMode: AutovalidateMode.onUserInteraction,
                autocorrect: false,
                enableSuggestions: false,
                enableIMEPersonalizedLearning: false,
                decoration: const InputDecoration(
                  labelText: '服务单元（可选）',
                  helperText: '只允许英文字母、数字和 . _ @ : -',
                  helperMaxLines: 3,
                  errorMaxLines: 3,
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () {
              if (form.currentState!.validate()) {
                Navigator.pop(
                  context,
                  unit.isEmpty ? template.command : template.withUnit(unit)!,
                );
              }
            },
            child: const Text('放入草稿'),
          ),
        ],
      ),
    );
    if (choice != null && mounted) _useTemplate(template, choice);
  }

  Future<void> _complete() async {
    final connection = _connection;
    final value = _draft.value;
    final text = value.text;
    final cursor = value.selection.baseOffset;
    if (connection == null || !connection.isActive || _completing) return;
    if (cursor <= 0 ||
        cursor > text.length ||
        !value.selection.isCollapsed ||
        (value.isComposingRangeValid && !value.composing.isCollapsed)) {
      setState(() {
        _candidates = const [];
        _completionStatus = '请先结束选字，将光标放在要补全的命令名或路径中。';
      });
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
    final path = quoted
        ? isBashLiteralPath(
            token.substring(1, token.length - 1),
            allowSpaces: true,
          )
        : isBashLiteralPath(token);
    final previous = text.substring(0, start);
    final prefix = text.substring(start + (quoted ? 1 : 0), cursor);
    if (prefix.isEmpty ||
        !_plainPrefix.hasMatch(previous) ||
        (path
            ? prefix.length > 128
            : !_word.hasMatch(token) ||
                  previous.trim().isNotEmpty ||
                  prefix.length > 64)) {
      setState(() {
        _candidates = const [];
        _completionStatus = '可补全首个命令名和以 /、./、../ 开头的路径。路径有空格时可加单引号，光标放在引号内。';
      });
      return;
    }

    final version = _version;
    final request = Completer<void>();
    setState(() {
      _completionRequest = request;
      _localCandidates = false;
      _candidates = const [];
      _completionDraft = null;
      _completionStatus = '正在请求 Bash 候选…';
    });
    final result = await connection.completeBash(
      prefix,
      path: path,
      cancel: request.future,
    );
    if (!mounted || !identical(_completionRequest, request)) return;
    setState(() {
      _completionRequest = null;
      if (_connection != connection ||
          !connection.isActive ||
          version != _version ||
          _draft.value != value) {
        _completionStatus = '补全请求已过期。';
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

  void _retireCompletion() {
    _completionRequest?.complete();
    _completionRequest = null;
    _candidates = const [];
    _localCandidates = false;
    _completionRange = null;
    _completionDraft = null;
  }

  void _cancelCompletion() {
    setState(() {
      _retireCompletion();
      _completionStatus = '已取消补全。';
    });
  }

  void _suggestFromCatalog() {
    final value = _draft.value;
    final cursor = value.selection.extentOffset;
    if (!value.selection.isValid ||
        !value.selection.isCollapsed ||
        cursor > value.text.length ||
        (value.isComposingRangeValid && !value.composing.isCollapsed)) {
      setState(() {
        _candidates = const [];
        _completionStatus = '请先结束选字，将光标放在需要补词的位置。';
      });
      return;
    }
    final text = value.text;
    final start = cursor == 0 ? 0 : text.lastIndexOf(' ', cursor - 1) + 1;
    final space = text.indexOf(' ', cursor);
    final end = space == -1 ? text.length : space;
    final prefix = text.substring(0, start).trim().split(RegExp(' +'));
    if (prefix.length == 1 && prefix.first.isEmpty) prefix.clear();
    final words = catalogCompletions(
      prefix,
      text.substring(start, cursor),
      text.substring(start, end),
    );
    setState(() {
      _localCandidates = true;
      _completionDraft = value;
      _completionRange = (start: start, end: end, quoted: false);
      _candidates = words;
      _completionStatus = words.isEmpty ? '离线目录中没有匹配词。' : '离线目录建议 · 选择后替换当前词';
    });
  }

  void _applyCandidate(String candidate, List<String> source) {
    final value = _draft.value;
    final range = _completionRange;
    if (range == null ||
        !identical(source, _candidates) ||
        _completionDraft != value ||
        (!_localCandidates && _connection?.isActive != true))
      return;
    final (start: start, end: end, quoted: quoted) = range;
    final replacement = quoted || candidate.contains(' ')
        ? "'$candidate'"
        : candidate;
    final updated = value.text.replaceRange(start, end, replacement);
    if (updated.length > 4096) {
      setState(() => _completionStatus = '替换后超过 4096 个 UTF-16 单元，请缩短草稿。');
      return;
    }
    _draft.value = TextEditingValue(
      text: updated,
      selection: TextSelection.collapsed(offset: start + replacement.length),
    );
  }

  void _clearApproval() {
    _approvalTicker?.cancel();
    _approvalTicker = null;
    _approved = null;
    _connection?.revokeApproval();
  }

  Future<void> _review() async {
    final connection = _connection;
    final text = _draft.text;
    if (_loading ||
        _completing ||
        _draftDialog != null ||
        connection == null ||
        !connection.isActive ||
        _running ||
        text.trim().isEmpty ||
        text.length > 4096 ||
        (_draft.value.isComposingRangeValid &&
            !_draft.value.composing.isCollapsed)) {
      return;
    }
    final source = _selectedTemplate != null
        ? CommandSource.template
        : CommandSource.draft;
    final int version = _version;
    _clearApproval();
    CommandIntent intent;
    try {
      intent = connection.createIntent(text, source: source);
    } on FormatException {
      setState(() {
        _result = (
          message: '无法审阅。请确认只有一行命令，且没有控制字符。',
          tone: WorkspaceTone.error,
        );
        _output = '';
      });
      return;
    }
    final decision = await _showDraftDialog<_ReviewDecision>(
      barrierDismissible: false,
      builder: (_) => _ReviewDialog(
        intent: intent,
        route: connection.routeLabels,
        stillCurrent: () =>
            mounted &&
            connection.isActive &&
            identical(_connection, connection) &&
            _version == version,
      ),
    );
    if (!mounted) {
      connection.revokeApproval();
      return;
    }
    if (decision == null ||
        _connection != connection ||
        !connection.isActive ||
        _version != version ||
        _draft.text != intent.command) {
      connection.revokeApproval();
      return;
    }
    if (!connection.approveIntent(
      intent,
      impactConfirmed: decision.impactConfirmed,
    )) {
      connection.revokeApproval();
      setState(() {
        _result = _expired;
        _output = '';
      });
      return;
    }
    setState(() {
      _approved = intent;
      _retireCompletion();
      _completionStatus = null;
      _remaining.value = intent.remainingSeconds;
      _result = null;
      _output = '';
    });
    _approvalTicker = Timer.periodic(const Duration(seconds: 1), (_) {
      final seconds = intent.remainingSeconds;
      if (seconds > 0 && connection.isActive) {
        _remaining.value = seconds;
        return;
      }
      setState(() {
        _clearApproval();
        _result = _expired;
      });
    });
  }

  Future<void> _submit() async {
    final connection = _connection;
    final intent = _approved;
    final template = _selectedTemplate;
    if (connection == null || intent == null || _running) return;
    if (!connection.isActive ||
        intent.remainingSeconds <= 0 ||
        _draft.text != intent.command) {
      setState(() {
        _clearApproval();
        _result = _expired;
      });
      return;
    }
    _approvalTicker?.cancel();
    _approvalTicker = null;
    setState(() {
      _approved = null;
      _running = true;
      _result = null;
      _output = '';
    });
    try {
      final result = await connection.executeApproved(intent);
      if (!mounted || !identical(_connection, connection)) return;
      if (result.outcome == CommandOutcome.succeeded ||
          result.outcome == CommandOutcome.failed) {
        if (template != null && intent.source == CommandSource.template) {
          _library.record(template.id);
        }
      }
      final status = switch (result.outcome) {
        CommandOutcome.notSubmitted => (
          message: '命令未提交，请检查连接与审批状态。',
          tone: WorkspaceTone.warning,
        ),
        CommandOutcome.submittedUnknown => _unknown,
        CommandOutcome.succeeded => (
          message: '执行成功（退出码 ${result.exitCode}）',
          tone: WorkspaceTone.success,
        ),
        CommandOutcome.failed
            when result.exitCode == 100 &&
                intent.source == CommandSource.template &&
                template?.id == 'dnf-updates' &&
                intent.command == template?.command =>
          (message: '已查询到可用更新（DNF 退出码 100）', tone: WorkspaceTone.info),
        CommandOutcome.failed => (
          message: '执行失败（退出码 ${result.exitCode ?? '未知'}）',
          tone: WorkspaceTone.error,
        ),
      };
      setState(() {
        _result = status;
        _output = connection.isActive ? _visibleOutput(result.output) : '';
      });
    } catch (_) {
      if (mounted && identical(_connection, connection)) {
        setState(() => _result = _unknown);
      }
    } finally {
      if (mounted && identical(_connection, connection)) {
        setState(() => _running = false);
      }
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
  Widget build(BuildContext context) => CustomScrollView(
    controller: _scroll,
    keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
    slivers: [
      SliverToBoxAdapter(
        child: Padding(padding: WorkspaceSpace.page, child: _editor()),
      ),
      _TemplateCatalog(
        library: _library,
        loading: _loading,
        choose: _chooseTemplate,
        guide: _showGuidedTask,
      ),
    ],
  );

  Widget _editor() {
    final connected = _connection?.isActive == true;
    final candidates = _candidates;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!connected) ...[
          const WorkspaceNotice(
            icon: WorkspaceGlyph.linkOff,
            message: '离线编辑',
            description: '可以使用模板和离线补词。连接服务器后才能审阅和提交。',
          ),
          const SizedBox(height: WorkspaceSpace.lg),
        ],
        if (_selectedTemplate case final template?) ...[
          WorkspaceHeading(template.title, detail: template.explanation),
          const SizedBox(height: WorkspaceSpace.md),
        ],
        Semantics(
          key: ObjectKey(_draft),
          identifier: 'command-draft',
          child: TextField(
            controller: _draft,
            style: WorkspaceType.mono,
            autocorrect: false,
            enableSuggestions: false,
            enableIMEPersonalizedLearning: false,
            minLines: 2,
            maxLines: 6,
            maxLength: 4096,
            decoration: const InputDecoration(
              labelText: '命令草稿',
              hintText: '输入单行命令，或从下方模板开始',
            ),
          ),
        ),
        if (_approved case final approval?)
          _approvedActions(approval)
        else if (_running)
          const WorkspaceProgress(label: '正在提交并等待远端结果')
        else
          _draftActions(connected),
        if (_completionStatus case final status?)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: WorkspaceSpace.sm),
            child: _completing
                ? WorkspaceProgress(label: status)
                : WorkspaceNotice(icon: WorkspaceGlyph.code, message: status),
          ),
        if (candidates.isNotEmpty)
          WorkspaceReveal(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (!_localCandidates)
                  const Text('Bash 候选 · 选择后只替换草稿中的当前词'),
                Wrap(
                  spacing: WorkspaceSpace.sm,
                  runSpacing: WorkspaceSpace.xs,
                  children: [
                    for (final candidate in candidates)
                      OutlinedButton(
                        onPressed: () => _applyCandidate(candidate, candidates),
                        child: Text(candidate, style: WorkspaceType.mono),
                      ),
                  ],
                ),
              ],
            ),
          ),
        if (_result case final result?) ...[
          const SizedBox(height: WorkspaceSpace.md),
          WorkspaceReveal(
            key: ValueKey(result),
            child: WorkspaceNotice(
              tone: result.tone,
              icon: result.tone.icon,
              message: '上次请求 · ${result.message}',
            ),
          ),
          if (_output.isNotEmpty) ...[
            const SizedBox(height: WorkspaceSpace.sm),
            WorkspacePanel(
              child: Padding(
                padding: WorkspaceSpace.page,
                child: SelectableText(
                  _output,
                  style: WorkspaceType.mono,
                  maxLines: 12,
                ),
              ),
            ),
          ],
        ],
      ],
    );
  }

  Widget _draftActions(bool connected) => Wrap(
    spacing: WorkspaceSpace.sm,
    runSpacing: WorkspaceSpace.xs,
    children: [
      ValueListenableBuilder<TextEditingValue>(
        valueListenable: _draft,
        builder: (context, value, _) {
          if (value.text.length > 4096) {
            return const WorkspaceNotice(
              icon: WorkspaceGlyph.errorOutline,
              message: '草稿超过 4096 个 UTF-16 单元，请缩短后再审阅。',
            );
          }
          final ready =
              connected &&
              !_loading &&
              !_completing &&
              value.text.trim().isNotEmpty &&
              (!value.isComposingRangeValid || value.composing.isCollapsed);
          return FilledButton.icon(
            onPressed: ready ? _review : null,
            icon: const WorkspaceIcon(WorkspaceGlyph.factCheckOutlined),
            label: const Text('审阅命令'),
          );
        },
      ),
      TextButton(
        onPressed: _completing ? null : _suggestFromCatalog,
        child: const Text('离线补词'),
      ),
      if (_completing)
        TextButton(onPressed: _cancelCompletion, child: const Text('取消补全'))
      else
        Tooltip(
          message: '查询服务器上的命令名或简单路径，相对路径从 SSH 默认工作目录开始',
          child: TextButton(
            onPressed: connected ? _complete : null,
            child: const Text('Bash 补全'),
          ),
        ),
    ],
  );

  Widget _approvedActions(CommandIntent approval) => WorkspaceReveal(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ValueListenableBuilder<int>(
          valueListenable: _remaining,
          builder: (context, seconds, _) => Text(
            '已批准，尚未提交 · 剩余 $seconds 秒',
            style: Theme.of(context).textTheme.titleSmall,
          ),
        ),
        Text(approval.targetLabel, style: WorkspaceType.mono),
        const SizedBox(height: WorkspaceSpace.sm),
        Wrap(
          spacing: WorkspaceSpace.sm,
          children: [
            FilledButton(
              style: _approvalStyle(context, approval),
              onPressed: _submit,
              child: Text(approval.highRisk ? '提交高风险命令' : '提交已批准命令'),
            ),
            TextButton(
              onPressed: () => setState(_clearApproval),
              child: const Text('撤销审批'),
            ),
          ],
        ),
      ],
    ),
  );

  Future<void> _showGuidedTask(CommandTemplate template) async {
    if (template.unitFilter) return _chooseTemplate(template);
    final selected = await _showDraftDialog<bool>(
      builder: (dialogContext) => AlertDialog(
        title: Text(template.title),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(template.explanation),
              const SizedBox(height: WorkspaceSpace.sm),
              Text(template.privileges),
              const SizedBox(height: WorkspaceSpace.md),
              const Text('命令草稿'),
              SelectableText(template.command, style: WorkspaceType.mono),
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
    if (selected == true && mounted) _useTemplate(template);
  }
}
