import 'dart:async';
import 'dart:collection';
import 'dart:convert';

import 'package:dartssh2/dartssh2.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:xterm_plus/xterm_plus.dart';

import '../ssh/workspace.dart';
import '../ui/workspace_components.dart';
import '../ui/workspace_icon.dart';

/// A view of independent remote shells on one verified connection.
class TerminalPage extends StatefulWidget {
  const TerminalPage({
    super.key,
    required this.connection,
    required this.visible,
  });

  final VerifiedConnection connection;
  final bool visible;

  @override
  State<TerminalPage> createState() => _TerminalPageState();
}

class _TerminalPageState extends State<TerminalPage> {
  static const _limit = 3;
  final List<_TerminalTab> _tabs = [];
  int _selected = 0;
  int _serial = 0;
  int _inputEpoch = 0;
  bool _opening = false;
  bool _readingClipboard = false;
  String? _message;

  @override
  void initState() {
    super.initState();
    _watchConnection(widget.connection);
    unawaited(_open());
  }

  void _watchConnection(VerifiedConnection connection) {
    connection.closed.then((_) {
      if (!mounted || widget.connection != connection) return;
      for (final tab in _tabs) {
        tab.stop('连接已断开');
      }
      setState(() => _message = '连接已断开，请重新连接后创建终端');
    });
  }

  @override
  void didUpdateWidget(covariant TerminalPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.visible != widget.visible) _inputEpoch++;
    if (oldWidget.connection != widget.connection) {
      _inputEpoch++;
      final oldTabs = List<_TerminalTab>.of(_tabs);
      for (final tab in oldTabs) {
        tab.stop('连接已更换', notify: false);
      }
      _tabs.clear();
      _selected = 0;
      _message = '连接已更换，请重新打开终端';
      WidgetsBinding.instance.addPostFrameCallback((_) {
        for (final tab in oldTabs) {
          tab.dispose();
        }
      });
      _watchConnection(widget.connection);
    }
  }

  Future<void> _open() async {
    if (_opening || !widget.connection.isActive) return;
    if (_tabs.length >= _limit) {
      setState(() => _message = '最多同时打开三个终端');
      return;
    }
    final connection = widget.connection;
    setState(() {
      _opening = true;
      _message = null;
    });
    try {
      final lease = await connection.openShell();
      if (!mounted || widget.connection != connection || !connection.isActive) {
        lease.close();
        return;
      }
      late final _TerminalTab tab;
      tab = _TerminalTab(++_serial, lease, () => _isSelected(tab), () {
        if (mounted) setState(() {});
      });
      setState(() {
        if (_tabs.isNotEmpty) _tabs[_selected].focus.unfocus();
        _tabs.add(tab);
        _selected = _tabs.length - 1;
        _inputEpoch++;
      });
    } catch (_) {
      if (mounted && widget.connection == connection) {
        setState(() => _message = '终端打开失败，请检查连接后重试');
      }
    } finally {
      if (mounted) setState(() => _opening = false);
    }
  }

  void _select(int index) {
    if (_selected == index) return;
    _tabs[_selected].focus.unfocus();
    setState(() {
      _selected = index;
      _inputEpoch++;
    });
  }

  void _close(int index) {
    final tab = _tabs[index];
    tab.focus.unfocus();
    tab.stop('终端已关闭', notify: false);
    setState(() {
      _tabs.removeAt(index);
      _inputEpoch++;
      if (_tabs.isEmpty) {
        _selected = 0;
      } else if (index < _selected) {
        _selected--;
      } else if (_selected >= _tabs.length) {
        _selected = _tabs.length - 1;
      }
    });
    // Dispose after the old TerminalView has been removed from the tree.
    WidgetsBinding.instance.addPostFrameCallback((_) => tab.dispose());
  }

  bool _isSelected(_TerminalTab tab) =>
      mounted &&
      widget.visible &&
      _tabs.isNotEmpty &&
      identical(_tabs[_selected], tab);

  Future<void> _paste(_TerminalTab tab) async {
    if (!_isSelected(tab) || tab.isClosed || _readingClipboard) return;
    if (tab.isComposing) {
      setState(() => _message = '请先完成输入法选字，再粘贴。');
      return;
    }
    final revision = tab.draftRevision;
    final epoch = _inputEpoch;
    setState(() {
      _readingClipboard = true;
      _message = null;
    });
    String? text;
    var unavailable = false;
    try {
      final data = await Clipboard.getData(Clipboard.kTextPlain)
          .timeout(const Duration(seconds: 3));
      text = data?.text;
    } on PlatformException {
      unavailable = true;
    } on TimeoutException {
      unavailable = true;
    } finally {
      if (mounted) setState(() => _readingClipboard = false);
    }
    if (!mounted || !widget.visible) return;
    if (epoch != _inputEpoch || !_isSelected(tab) || tab.isClosed) {
      setState(() => _message = '终端已切换或关闭，请重新粘贴。');
    } else if (tab.draftRevision != revision) {
      setState(() => _message = '草稿已修改，请重新粘贴。');
    } else if (unavailable) {
      setState(() => _message = '暂时无法读取剪贴板，请重试。');
    } else if (text == null || text.isEmpty) {
      setState(() => _message = '剪贴板中没有可粘贴的文本。');
    } else {
      _stagePaste(tab, text);
    }
  }

  void _stagePaste(_TerminalTab tab, String text) {
    if (!_isSelected(tab) || tab.isClosed) return;
    final message = tab.isComposing
        ? '请先完成输入法选字，再粘贴。'
        : tab.stagePaste(text)
        ? '已放入中文草稿。检查后可发送文本。'
        : '粘贴只接受无控制字符的单行文本，草稿最多 2,048 个 UTF-16 代码单元。';
    setState(() => _message = message);
  }

  Future<void> _copy(_TerminalTab tab) async {
    if (!_isSelected(tab)) return;
    final selection = tab.controller.selection;
    if (selection == null) {
      setState(() => _message = '请先长按选取要复制的输出。');
      return;
    }
    final text = tab.terminal.buffer.getText(selection);
    if (text.length > 64 * 1024) {
      setState(() => _message = '选区过大，请缩小范围后再复制。');
      return;
    }
    var message = '已复制选中的终端输出。';
    try {
      await const MethodChannel('dev.pocketops.candidate/local')
          .invokeMethod<void>('copyTerminalSelection', text)
          .timeout(const Duration(seconds: 3));
    } on PlatformException {
      message = '无法复制终端输出，请重试。';
    } on MissingPluginException {
      message = '当前设备不支持复制终端输出。';
    } on TimeoutException {
      message = '无法确认是否已复制，请检查剪贴板。';
    }
    if (_isSelected(tab)) setState(() => _message = message);
  }

  @override
  void dispose() {
    for (final tab in _tabs) {
      tab.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final active = _tabs.isEmpty ? null : _tabs[_selected];
    return LayoutBuilder(
      builder: (context, constraints) {
        final height = constraints.maxHeight;
        final keyboardVisible = MediaQuery.viewInsetsOf(context).bottom > 0;
        final compactInput = active != null && height < 220 && keyboardVisible;
        return Column(
          children: [
            ConstrainedBox(
              constraints: BoxConstraints(maxHeight: height * 0.33),
              child: SingleChildScrollView(
                primary: false,
                child: Column(
                  children: [
                    if (_message case final message?)
                      Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 4,
                        ),
                        child: Semantics(
                          identifier: 'terminal-feedback',
                          liveRegion: true,
                          child: Text(message),
                        ),
                      ),
                    if (!compactInput) _tabStrip(context),
                    if (active?.status case final status?)
                      Padding(
                        padding: const EdgeInsets.all(8),
                        child: Semantics(liveRegion: true, child: Text(status)),
                      ),
                  ],
                ),
              ),
            ),
            if (active == null)
              Expanded(
                child: SingleChildScrollView(
                  child: WorkspaceEmptyState(
                    icon: WorkspaceGlyph.terminal,
                    title: _opening ? '正在打开终端' : '没有打开的终端',
                    action: _opening || !widget.connection.isActive
                        ? null
                        : FilledButton.icon(
                            onPressed: _open,
                            icon: const WorkspaceIcon(WorkspaceGlyph.add),
                            label: const Text('新建终端'),
                          ),
                  ),
                ),
              )
            else ...[
              Expanded(
                child: IndexedStack(
                  index: _selected,
                  children: [
                    for (final tab in _tabs)
                      Semantics(
                        key: ValueKey(tab.number),
                        label: '终端 ${tab.number}',
                        child: ExcludeFocus(
                          excluding: !_isSelected(tab),
                          child: TerminalView(
                            tab.terminal,
                            key: ValueKey(tab.number),
                            controller: tab.controller,
                            scrollController: tab.scroll,
                            focusNode: tab.focus,
                            keyboardType: TextInputType.text,
                            deleteDetection: true,
                            enableSuggestions: false,
                            showToolbar: false,
                            onPaste: () => unawaited(_paste(tab)),
                            onPasteText: (text) => _stagePaste(tab, text),
                            readOnly: tab.isClosed || !_isSelected(tab),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              ConstrainedBox(
                constraints: BoxConstraints(maxHeight: height * 0.5),
                child: SingleChildScrollView(
                  primary: false,
                  child: _inputControls(active),
                ),
              ),
            ],
          ],
        );
      },
    );
  }

  Widget _tabStrip(BuildContext context) => Material(
    color: Theme.of(context).colorScheme.surfaceContainerLow,
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Row(
        children: [
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (final (index, tab) in _tabs.indexed) ...[
                    ChoiceChip(
                      label: Text(
                        '终端 ${tab.number}${tab.isClosed ? ' · 已关闭' : ''}',
                      ),
                      showCheckmark: false,
                      selected: index == _selected,
                      onSelected: (_) => _select(index),
                    ),
                    IconButton(
                      tooltip: '关闭终端 ${tab.number}',
                      onPressed: () => _close(index),
                      icon: const WorkspaceIcon(WorkspaceGlyph.close),
                    ),
                  ],
                ],
              ),
            ),
          ),
          IconButton(
            tooltip: _tabs.length >= _limit ? '最多同时打开三个终端' : '新建终端',
            onPressed: _opening || !widget.connection.isActive ? null : _open,
            icon: _opening
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      semanticsLabel: '正在打开终端',
                    ),
                  )
                : const WorkspaceIcon(WorkspaceGlyph.add),
          ),
        ],
      ),
    ),
  );

  Widget _inputControls(_TerminalTab active) => Column(
    children: [
      if (active.showDraft && !active.isClosed)
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          child: ValueListenableBuilder<TextEditingValue>(
            valueListenable: active.draft,
            builder: (context, value, _) => Row(
              children: [
                Expanded(
                  child: Semantics(
                    identifier: 'terminal-draft',
                    child: TextField(
                      key: ValueKey(active.number),
                      controller: active.draft,
                      maxLength: 2048,
                      decoration: const InputDecoration(
                        labelText: '中文输入草稿',
                        counterText: '',
                      ),
                      autocorrect: false,
                      enableSuggestions: false,
                      enableIMEPersonalizedLearning: false,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                TextButton(
                  onPressed: !_draftSendable(value) ? null : active.sendDraft,
                  child: const Text('发送文本'),
                ),
              ],
            ),
          ),
        ),
      SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        child: Row(
          children: [
            TextButton(
              onPressed: active.isClosed
                  ? null
                  : () => setState(() => active.showDraft = !active.showDraft),
              child: Text(active.showDraft ? '收起草稿' : '中文草稿'),
            ),
            TextButton(
              onPressed: active.isClosed || _readingClipboard
                  ? null
                  : () => unawaited(_paste(active)),
              child: Text(_readingClipboard ? '读取剪贴板中…' : '粘贴到草稿'),
            ),
            Semantics(
              identifier: 'terminal-clipboard-actions',
              child: PopupMenuButton<String>(
                icon: const WorkspaceIcon(WorkspaceGlyph.moreVert),
                tooltip: '终端剪贴板与滚动操作',
                onSelected: (action) {
                  if (!_isSelected(active)) return;
                  switch (action) {
                    case 'copy':
                      unawaited(_copy(active));
                    case 'end':
                      active.scrollToEnd();
                    case 'clear':
                      active.clearDisplay();
                  }
                },
                itemBuilder: (_) => [
                  const PopupMenuItem(value: 'copy', child: Text('复制选中输出')),
                  const PopupMenuItem(value: 'end', child: Text('回到最新输出')),
                  const PopupMenuItem(
                    value: 'clear',
                    child: Text('清除本地显示与滚动记录'),
                  ),
                ],
              ),
            ),
            Semantics(
              toggled: active.ctrl,
              child: TextButton(
                onPressed: active.isClosed
                    ? null
                    : () => setState(() => active.ctrl = !active.ctrl),
                child: Text(active.ctrl ? 'Ctrl ✓' : 'Ctrl'),
              ),
            ),
            Semantics(
              toggled: active.alt,
              child: TextButton(
                onPressed: active.isClosed
                    ? null
                    : () => setState(() => active.alt = !active.alt),
                child: Text(active.alt ? 'Alt ✓' : 'Alt'),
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
                onPressed: active.isClosed ? null : () => active.key(key.key),
                child: Text(key.label),
              ),
          ],
        ),
      ),
    ],
  );
}

final _terminalDraftControls = RegExp(
  r'[\x00-\x1f\x7f-\x9f\u061c\u200e\u200f\u2028-\u202e\u2066-\u2069]',
);

bool _draftSendable(TextEditingValue value) =>
    value.text.isNotEmpty &&
    value.text.length <= 2048 &&
    !_terminalDraftControls.hasMatch(value.text) &&
    (!value.isComposingRangeValid || value.composing.isCollapsed);

/// Owns the emulator, PTY lease, input queue and composition widget state.
class _TerminalTab {
  _TerminalTab(this.number, this.lease, this.acceptsInput, this.changed) {
    draft.addListener(() => draftRevision++);
    terminal.addInputListener(_noteUserInput);
    terminal.onOutput = _send;
    terminal.onResize = (columns, rows, pixelWidth, pixelHeight) {
      if (!isClosed && columns > 0 && rows > 0) {
        lease.value.resizeTerminal(columns, rows, pixelWidth, pixelHeight);
      }
    };
    _stdout = lease.value.stdout
        .cast<List<int>>()
        .transform(const Utf8Decoder(allowMalformed: true))
        .listen(_receive, onDone: _streamDone, onError: (_) => stop('终端输出中断'));
    _stderr = lease.value.stderr
        .cast<List<int>>()
        .transform(const Utf8Decoder(allowMalformed: true))
        .listen(_receive, onDone: _streamDone, onError: (_) => stop('终端输出中断'));
    lease.value.done.then((_) {}, onError: (_) => stop('终端连接中断'));
  }

  static const _maxPendingBytes = 64 * 1024;
  final int number;
  final ChannelLease<SSHSession> lease;
  final bool Function() acceptsInput;
  final VoidCallback changed;
  final terminal = Terminal(
    maxLines: 2000,
    platform: TerminalTargetPlatform.android,
  );
  final controller = TerminalController();
  final scroll = ScrollController();
  final focus = FocusNode();
  final draft = TextEditingController();
  bool showDraft = false;
  int draftRevision = 0;
  final Queue<Uint8List> _pending = Queue();
  late final StreamSubscription<String> _stdout;
  late final StreamSubscription<String> _stderr;
  int _pendingBytes = 0;
  int _finishedStreams = 0;
  bool _sending = false;
  bool _closed = false;
  bool _disposed = false;
  bool _nextOutputIsUserInput = false;
  bool ctrl = false;
  bool alt = false;
  String? status;

  bool get isClosed => _closed || !lease.isActive;
  bool get isComposing =>
      draft.value.isComposingRangeValid && !draft.value.composing.isCollapsed;

  void _noteUserInput(String _) => _nextOutputIsUserInput = true;

  void _receive(String text) {
    if (!isClosed && !_disposed) terminal.write(text);
  }

  void _streamDone() {
    _finishedStreams++;
    if (_finishedStreams == 2) stop('终端已关闭');
  }

  void sendDraft() {
    if (isClosed || !acceptsInput() || !_draftSendable(draft.value)) return;
    // Draft text is reviewed verbatim. Modifiers apply to direct terminal input.
    if (!_enqueueOutput(draft.text)) return;
    draft.clear();
    ctrl = false;
    alt = false;
    changed();
    focus.requestFocus();
  }

  bool stagePaste(String text) {
    final value = draft.value;
    if (text.isEmpty || text.length > 2048) return false;
    final selection = value.selection;
    final start = selection.isValid ? selection.start : value.text.length;
    final end = selection.isValid ? selection.end : start;
    final updated = TextEditingValue(
      text: value.text.replaceRange(start, end, text),
      selection: TextSelection.collapsed(offset: start + text.length),
    );
    if (!_draftSendable(updated)) return false;
    draft.value = updated;
    showDraft = true;
    return true;
  }

  void scrollToEnd() {
    if (scroll.hasClients) scroll.jumpTo(scroll.position.maxScrollExtent);
  }

  void clearDisplay() {
    controller.clearSelection();
    terminal.write('\x1b[2J\x1b[3J');
    scrollToEnd();
  }

  void key(TerminalKey key) {
    if (isClosed || !acceptsInput()) return;
    final useCtrl = ctrl;
    final useAlt = alt;
    ctrl = false;
    alt = false;
    terminal.keyInput(key, ctrl: useCtrl, alt: useAlt);
    changed();
    focus.requestFocus();
  }

  void _send(String data) {
    final userInput = _nextOutputIsUserInput;
    _nextOutputIsUserInput = false;
    if (isClosed || _disposed || (userInput && !acceptsInput())) return;
    if (userInput && (ctrl || alt)) {
      if (data.runes.length == 1) {
        final code = data.runes.single;
        if (ctrl &&
            ((code >= 65 && code <= 90) || (code >= 97 && code <= 122))) {
          data = String.fromCharCode((code & 31));
        }
        if (alt) data = '\x1b$data';
      }
      ctrl = false;
      alt = false;
      changed();
    }
    _enqueueOutput(data);
  }

  bool _enqueueOutput(String data) {
    final bytes = Uint8List.fromList(utf8.encode(data));
    if (bytes.length + _pendingBytes > _maxPendingBytes) {
      stop('输入队列已满，终端已关闭');
      return false;
    }
    _pending.add(bytes);
    _pendingBytes += bytes.length;
    if (!_sending) unawaited(_drain());
    return true;
  }

  Future<void> _drain() async {
    _sending = true;
    try {
      while (_pending.isNotEmpty && !isClosed && !_disposed) {
        final bytes = _pending.removeFirst();
        // Include the current packet in the limit until it has flushed.
        lease.value.write(bytes);
        await lease.value.flush().timeout(const Duration(seconds: 10));
        if (isClosed) break;
        _pendingBytes -= bytes.length;
      }
    } catch (_) {
      stop('终端输入中断，请重新打开终端');
    } finally {
      _sending = false;
    }
  }

  void stop(String message, {bool notify = true}) {
    if (_closed || _disposed) return;
    _closed = true;
    status = message;
    _pending.clear();
    _pendingBytes = 0;
    lease.close();
    unawaited(_stdout.cancel());
    unawaited(_stderr.cancel());
    if (notify) changed();
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _closed = true;
    _pending.clear();
    lease.close();
    unawaited(_stdout.cancel());
    unawaited(_stderr.cancel());
    terminal.onOutput = null;
    terminal.onResize = null;
    terminal.removeInputListener(_noteUserInput);
    focus.dispose();
    scroll.dispose();
    draft.dispose();
    controller.dispose();
  }
}
