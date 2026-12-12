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

part 'terminal_controls.dart';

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
    final openingEpoch = _inputEpoch;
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
        // A slow OPEN must not redirect the user's next keystroke after
        // they have selected another tab or left this page.
        final activate = _tabs.isEmpty || openingEpoch == _inputEpoch;
        if (activate && _tabs.isNotEmpty) _tabs[_selected].focus.unfocus();
        _tabs.add(tab);
        if (activate) {
          _message = null;
          _selected = _tabs.length - 1;
          _inputEpoch++;
        } else {
          _message = '终端 ${tab.number} 已打开，当前标签未切换。';
        }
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
      _message = null;
      _inputEpoch++;
    });
  }

  void _close(_TerminalTab tab) {
    if (!_isSelected(tab)) return;
    tab.focus.unfocus();
    tab.stop('终端已关闭', notify: false);
    setState(() {
      _tabs.removeAt(_selected);
      _message = null;
      _inputEpoch++;
      if (_tabs.isEmpty) {
        _selected = 0;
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
    } on MissingPluginException {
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
        : '粘贴只接受无控制字符、编码完整的单行文本，草稿最多 2,048 个 UTF-16 代码单元。';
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
    final epoch = _inputEpoch;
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
    if (epoch == _inputEpoch && _isSelected(tab)) {
      setState(() => _message = message);
    }
  }

  @override
  void dispose() {
    for (final tab in _tabs) {
      tab.dispose();
    }
    super.dispose();
  }

  void _toggleDraft(_TerminalTab tab) {
    if (!_isSelected(tab) || tab.isClosed) return;
    setState(() => tab.showDraft = !tab.showDraft);
  }

  @override
  Widget build(BuildContext context) {
    final active = _tabs.isEmpty ? null : _tabs[_selected];
    return LayoutBuilder(
      builder: (context, constraints) {
        final height = constraints.maxHeight;
        final compact =
            height < (active?.showDraft == true ? 280 : 220) ||
            constraints.maxWidth < 256;
        final message = _message;
        final status = active?.status;
        return Column(
          children: [
            if (active != null && !compact)
              _TerminalStrip(
                tabs: _tabs,
                selected: _selected,
                opening: _opening,
                onSelect: _select,
                onClose: () => _close(active),
                onOpen: widget.connection.isActive ? _open : null,
              ),
            if (message != null || status != null)
              ConstrainedBox(
                constraints: BoxConstraints(maxHeight: height * 0.25),
                child: SingleChildScrollView(
                  primary: false,
                  child: Column(
                    children: [
                      if (message != null)
                        Semantics(
                          identifier: 'terminal-feedback',
                          liveRegion: true,
                          child: Row(
                            children: [
                              const SizedBox(width: WorkspaceSpace.md),
                              Expanded(child: Text(message)),
                              IconButton(
                                tooltip: '关闭终端提示',
                                onPressed: () =>
                                    setState(() => _message = null),
                                icon: const WorkspaceIcon(WorkspaceGlyph.close),
                              ),
                            ],
                          ),
                        ),
                      if (status != null)
                        WorkspaceStatus(
                          status,
                          icon: WorkspaceGlyph.linkOff,
                          tone: WorkspaceTone.warning,
                        ),
                    ],
                  ),
                ),
              ),
            if (active == null)
              Expanded(
                child: SingleChildScrollView(
                  child: _opening
                      ? const Padding(
                          padding: WorkspaceSpace.page,
                          child: WorkspaceProgress(label: '正在打开终端'),
                        )
                      : WorkspaceEmptyState(
                          icon: WorkspaceGlyph.terminal,
                          title: '没有打开的终端',
                          description: '当前连接最多可同时打开三个独立终端。',
                          action: !widget.connection.isActive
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
                      _viewport(tab, selected: _isSelected(tab)),
                  ],
                ),
              ),
              ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: height * (compact ? 0.66 : 0.48),
                ),
                child: SingleChildScrollView(
                  key: ValueKey(active.number),
                  primary: false,
                  child: Column(
                    children: [
                      if (active.showDraft && !active.isClosed)
                        _DraftEditor(
                          tab: active,
                          onHide: () => _toggleDraft(active),
                        ),
                      _TerminalToolbar(
                        tab: active,
                        sessionMenu: compact ? _sessionMenu(active) : null,
                        onToggleDraft: () => _toggleDraft(active),
                        onPaste: _readingClipboard
                            ? null
                            : () => _paste(active),
                        onCopy: () => _copy(active),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ],
        );
      },
    );
  }

  // Keep each emulator mounted. Never transition between two live PTY views.
  Widget _viewport(_TerminalTab tab, {required bool selected}) => TickerMode(
    key: ValueKey(tab.number),
    enabled: selected,
    child: ExcludeFocus(
      excluding: !selected,
      child: Semantics(
        label: '终端 ${tab.number}',
        child: RepaintBoundary(
          child: TerminalView(
            tab.terminal,
            controller: tab.controller,
            scrollController: tab.scroll,
            focusNode: tab.focus,
            keyboardType: TextInputType.text,
            deleteDetection: true,
            enableSuggestions: false,
            showToolbar: false,
            onPaste: () => unawaited(_paste(tab)),
            onPasteText: (text) => _stagePaste(tab, text),
            readOnly: tab.isClosed || !selected,
          ),
        ),
      ),
    ),
  );

  Widget _sessionMenu(_TerminalTab active) => PopupMenuButton<int>(
    tooltip: '切换或管理终端 ${active.number}',
    onSelected: (number) {
      if (!_isSelected(active)) return;
      if (number == 0) {
        unawaited(_open());
      } else if (number == -1) {
        _close(active);
      } else {
        final index = _tabs.indexWhere((tab) => tab.number == number);
        if (index >= 0) _select(index);
      }
    },
    itemBuilder: (_) => [
      for (final tab in _tabs)
        PopupMenuItem(
          value: tab.number,
          enabled: tab != active,
          child: Text('终端 ${tab.number}${tab.isClosed ? ' · 已关闭' : ''}'),
        ),
      PopupMenuItem(
        value: 0,
        enabled: !_opening && widget.connection.isActive,
        child: Text(_tabs.length >= _limit ? '最多同时打开三个终端' : '新建终端'),
      ),
      PopupMenuItem(value: -1, child: Text('关闭终端 ${active.number}')),
    ],
    child: ConstrainedBox(
      constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
      child: Center(
        child: Text('#${active.number}', style: WorkspaceType.mono),
      ),
    ),
  );
}

final _terminalDraftControls = RegExp(
  r'[\x00-\x1f\x7f-\x9f\u061c\u200e\u200f\u2028-\u202e\u2066-\u2069]',
);

bool _draftSendable(TextEditingValue value) =>
    value.text.isNotEmpty &&
    value.text.length <= 2048 &&
    !_terminalDraftControls.hasMatch(value.text) &&
    utf8.decode(utf8.encode(value.text)) == value.text &&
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
  final modifiers = ValueNotifier((ctrl: false, alt: false));
  String? status;

  void _resetModifiers() => modifiers.value = (ctrl: false, alt: false);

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
    _resetModifiers();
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
    final keys = modifiers.value;
    _resetModifiers();
    terminal.keyInput(key, ctrl: keys.ctrl, alt: keys.alt);
    focus.requestFocus();
  }

  void _send(String data) {
    final userInput = _nextOutputIsUserInput;
    _nextOutputIsUserInput = false;
    if (isClosed || _disposed || (userInput && !acceptsInput())) return;
    final (:ctrl, :alt) = modifiers.value;
    if (userInput && (ctrl || alt)) {
      if (data.runes.length == 1) {
        final code = data.runes.single;
        if (ctrl &&
            ((code >= 65 && code <= 90) || (code >= 97 && code <= 122))) {
          data = String.fromCharCode((code & 31));
        }
        if (alt) data = '\x1b$data';
      }
      _resetModifiers();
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
    modifiers.dispose();
    controller.dispose();
  }
}
