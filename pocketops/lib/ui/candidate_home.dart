import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../commands/command_assistant_page.dart';
import '../files/file_browser_page.dart';
import '../management/management_page.dart';
import '../platform/credential_vault.dart';
import '../profiles/profile_store.dart';
import '../ssh/workspace.dart' as ssh;
import '../terminal/terminal_page.dart';
import 'connection_path.dart';
import 'profile_dialogs.dart';
import 'profile_sheets.dart';
import 'server_directory.dart';
import 'workspace_components.dart';
import 'workspace_icon.dart';
import 'workspace_shell.dart';

const _local = MethodChannel('dev.pocketops.candidate/local');
const _lifecycle = MethodChannel('dev.pocketops.candidate/lifecycle');

class CandidateHome extends StatefulWidget {
  const CandidateHome({super.key});

  @override
  State<CandidateHome> createState() => _CandidateHomeState();
}

class _CandidateHomeState extends State<CandidateHome> {
  static const _exportUnknown = '导出结果未知，请检查所选目录';
  final _store = ProfileStore();
  final _vault = CredentialVault();
  late final _workspace = ssh.SshWorkspace(_store, _vault);
  final _serverScroll = ScrollController();
  final _visited = <int>{0};
  // Workspace-local only. Never infer trust or availability from this time.
  final _lastConnected = <String, DateTime>{};
  Profile? _target;
  List<Profile> get _jumpHosts => _store.jumpHostsFor(_target);
  ssh.VerifiedConnection? _connection;
  bool _loading = true;
  bool _storageReady = false;
  bool _busy = false;
  String? _message;
  WorkspaceTone _tone = WorkspaceTone.info;
  int _selected = 0;
  FileViewState _directory = FileViewState.idle;
  FileViewState _download = FileViewState.idle;
  VoidCallback? _filePreviewBack;

  @override
  void initState() {
    super.initState();
    _workspace.addListener(_changedConnection);
    _lifecycle.setMethodCallHandler((call) async {
      if (call.method == 'background') _workspace.disconnect();
    });
    unawaited(_load());
  }

  Future<void> _load() async {
    if (!_loading) setState(() => _loading = true);
    try {
      await _store.load();
      final cleaned = await _clearRemovedCredentials();
      final checkExport = await _local.invokeMethod<bool>('exportNeedsReview');
      if (mounted)
        setState(() {
          final current = {
            for (final profile in _store.profiles) profile.id: profile,
          };
          _target = current[_target?.id];
          _lastConnected.removeWhere((id, _) => !current.containsKey(id));
          _loading = false;
          _storageReady = true;
          _message = cleaned ? null : '部分已移除服务器的凭据仍待清理，可以重试。';
          if (checkExport == true) _message = _exportUnknown;
          _tone = WorkspaceTone.warning;
        });
    } on Exception {
      if (mounted)
        setState(() {
          _loading = false;
          _storageReady = false;
          _message = '服务器配置读取失败。原数据已保留。';
        });
    } on Error catch (failure) {
      if (failure is! TypeError && failure is! ArgumentError) rethrow;
      if (mounted)
        setState(() {
          _loading = false;
          _storageReady = false;
          _message = '服务器配置结构无效。原数据已保留。';
        });
    }
  }

  void _changedConnection() {
    final updated = _workspace.connection;
    if (!mounted) return;
    setState(() {
      if (_store.requiresReload) {
        _storageReady = false;
        _message = '本地保存结果未能确认。请重新读取配置后核对。';
      }
      if (_connection != updated) {
        _connection = updated;
        if (updated != null) _lastConnected[_target!.id] = DateTime.now();
        _filePreviewBack = null;
        _directory = FileViewState.idle;
        if (updated == null && _download == FileViewState.publishing) {
          _download = FileViewState.unknown;
          _tone = WorkspaceTone.warning;
          _message = '文件发布结果未知。请检查所选目录是否有未完成的新文件。';
        } else if (updated == null &&
            (_download == FileViewState.choosing ||
                _download == FileViewState.transferring)) {
          _download = FileViewState.cancelled;
          _tone = WorkspaceTone.neutral;
          _message = '连接已断开，下载已取消。';
        } else {
          _download = FileViewState.idle;
        }
        _visited.removeAll({1, 2, 4});
        if (updated == null && _selected != 0 && _selected != 3) _selected = 0;
      }
    });
  }

  @override
  void dispose() {
    _lifecycle.setMethodCallHandler(null);
    _workspace.removeListener(_changedConnection);
    _workspace.dispose();
    _serverScroll.dispose();
    super.dispose();
  }

  bool get _dialing => {
    ssh.ConnectionState.dialing,
    ssh.ConnectionState.checking,
    ssh.ConnectionState.authenticating,
  }.contains(_workspace.state);

  bool get _locked => _busy || _dialing || _connection != null;

  Future<void> _localChange(Future<void> Function() action) async {
    if (_locked) return;
    setState(() {
      _busy = true;
      _tone = WorkspaceTone.info;
      _message = null;
    });
    try {
      await action();
    } on FormatException {
      _tone = WorkspaceTone.error;
      _message = '输入无效、存在相同的端点及账号，或超过 200 项上限。';
    } on ImportRowError catch (failure) {
      _tone = WorkspaceTone.error;
      _message = '第 ${failure.row} 条配置无效。请修正后重新导入。';
    } on PlatformException catch (failure) {
      if (_store.requiresReload) _storageReady = false;
      _tone = switch (failure.code) {
        'cancelled' => WorkspaceTone.neutral,
        'export_unknown' ||
        'export_busy' ||
        'credential_unconfirmed' ||
        'storage_unconfirmed' => WorkspaceTone.warning,
        _ => WorkspaceTone.error,
      };
      _message = switch (failure.code) {
        'device_lock' => '请先设置安全的设备锁屏凭据。',
        'cancelled' => '已取消设备授权。',
        'credential_unavailable' || 'device_locked' => '设备凭据不可用，请重新授权或录入。',
        'credential_unconfirmed' => '凭据保存结果未知。请重新授权保存后再连接。',
        'credential_cleanup_pending' => '待清理的凭据过多。请先重试清理。',
        'profile_used_as_jump' => '此服务器仍被其他连接路径用作跳板。请先调整对应路径。',
        'route_endpoint_conflict' => '新地址与当前连接路径上的跳板相同。请先调整路径。',
        'storage_busy' => '本地配置仍在保存，请稍后重试。',
        'storage_unconfirmed' => '本地保存结果未能确认。请重新读取配置后核对。',
        'trust_capacity' => '主机信任已达 200 项。请先清理未使用的主机信任。',
        'export_size' => '配置超过 256 KiB，未创建导出文件。',
        'invalid_import' => '请选择设备本地的 UTF-8 配置文件，格式须有效且不超过 256 KiB。',
        'import_timeout' => '读取配置超时。请检查文件位置后重试。',
        'export_provider' => '请选择支持创建文件的设备本地目录。',
        'export_not_created' => '未创建导出文件，目录不可写、响应超时或操作已中断。',
        'export_unknown' => _exportUnknown,
        'export_busy' => '上次导出仍在等待系统返回，请稍后重试。',
        _ => '本地存储操作失败，请重试。',
      };
    } finally {
      if (mounted) {
        setState(() => _busy = false);
        if (_message != null && _serverScroll.hasClients) {
          _serverScroll.jumpTo(0);
        }
      }
    }
  }

  void _clearRouteFeedback() {
    if (_workspace.state == ssh.ConnectionState.failed) {
      _workspace.disconnect();
    } else {
      _workspace.dismissChallenge();
    }
  }

  Future<void> _add() => _localChange(() async {
    final profile = await editProfile(context);
    if (profile == null || !mounted) return;
    await _store.addProfiles([profile]);
    if (!mounted) return;
    _clearRouteFeedback();
    _target = profile;
    _message = '已添加并选中服务器。请录入凭据后连接。';
    await _enterCredential(profile);
  });

  Future<void> _edit(Profile profile) => _localChange(() async {
    final draft = await editProfile(context, profile: profile);
    if (draft == null || !mounted) return;
    if (draft.binding != profile.binding) {
      final confirmed = await showDialog<bool>(
        context: context,
        animationStyle: WorkspaceMotion.dialog(context),
        builder: (context) => AlertDialog(
          scrollable: true,
          title: const Text('更换连接身份'),
          content: Text(
            '${profile.targetLabel} → ${draft.targetLabel}\n'
            '保存后会清理原配置的凭据。请为新连接身份重新录入。',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('取消'),
            ),
            FilledButton(
              style: destructiveStyle(context),
              onPressed: () => Navigator.pop(context, true),
              child: const Text('确认更换'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
    }
    _clearRouteFeedback();
    final updated = await _store.updateProfile(profile, draft);
    if (_target == profile) _target = updated;
    if (updated.id == profile.id) {
      _message = '已更新服务器配置。';
    } else {
      _lastConnected.remove(profile.id);
      final cleaned = await _clearRemovedCredentials();
      _message = cleaned ? '已更新连接身份，请录入新凭据。' : '请录入新凭据。旧凭据清理仍可重试。';
    }
  });

  Future<void> _saveCredential(Profile profile) =>
      _localChange(() => _enterCredential(profile));

  Future<void> _enterCredential(Profile profile) async {
    final value = await editCredential(context, profile);
    if (value == null) return;
    try {
      if (!mounted) return;
      _clearRouteFeedback();
      final cleanupComplete = await _vault.save(
        profile,
        value.bytes,
        publicKey: value.publicKey,
      );
      _tone = cleanupComplete ? WorkspaceTone.success : WorkspaceTone.warning;
      _message = cleanupComplete ? '凭据已加密保存。' : '新凭据已加密保存。旧密钥会在下次更换或移除时重试清理。';
    } finally {
      value.bytes.fillRange(0, value.bytes.length, 0);
    }
  }

  Future<void> _remove(Profile profile) => _localChange(() async {
    final choice = await showDialog<bool>(
      context: context,
      animationStyle: WorkspaceMotion.dialog(context),
      builder: (context) => AlertDialog(
        scrollable: true,
        title: const Text('移除服务器和凭据'),
        content: Text(
          '从本机移除 ${profile.name}（${profile.targetLabel}）的配置与凭据。'
          '该端点已核对的主机公钥会保留。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            style: destructiveStyle(context),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('移除'),
          ),
        ],
      ),
    );
    if (choice != true || !mounted) return;
    _clearRouteFeedback();
    await _store.deleteProfile(profile);
    _lastConnected.remove(profile.id);
    if (_target == profile) _target = null;
    final cleaned = await _clearRemovedCredentials();
    _message = cleaned ? '已移除本地连接配置及凭据。' : '已移除本地连接配置，部分凭据仍待清理。';
  });

  Future<bool> _clearRemovedCredentials() async {
    final removed = <String>{};
    for (final id in _store.pendingCredentialDeletes) {
      try {
        await _vault.delete(id);
        removed.add(id);
      } on PlatformException {
        // Keep the ID persisted for the next cleanup attempt.
      }
    }
    if (removed.isNotEmpty) await _store.confirmCredentialDeletes(removed);
    return _store.pendingCredentialDeletes.isEmpty;
  }

  Future<void> _retryCredentialCleanup() => _localChange(() async {
    _message = await _clearRemovedCredentials()
        ? '已清理移除服务器留下的凭据。'
        : '仍有凭据待清理。请检查设备存储后重试。';
  });

  Future<void> _clearUnusedTrust() => _localChange(() async {
    final unused = _store.unusedTrust;
    final confirm = await showDialog<bool>(
      context: context,
      animationStyle: WorkspaceMotion.dialog(context),
      builder: (context) => AlertDialog(
        scrollable: true,
        title: const Text('清理未使用的主机信任？'),
        content: Text(
          '会移除 ${unused.length} 项已无服务器配置引用的主机公钥。'
          '将来重新添加这些端点时，需要再次通过独立渠道核对公钥。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          FilledButton(
            style: destructiveStyle(context),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('清理'),
          ),
        ],
      ),
    );
    if (!mounted || confirm != true) return;
    _clearRouteFeedback();
    await _store.clearUnusedTrust();
    _message = '已清理未使用的主机信任。';
  });

  Future<void> _import() => _localChange(() async {
    final pending = await _store.chooseImport();
    if (!mounted || pending == null) return;
    final unique = {for (final profile in _store.profiles) profile.targetLabel};
    final conflicts = pending
        .where((profile) => !unique.add(profile.targetLabel))
        .toSet();
    final tooMany = pending.length + _store.profiles.length > 200;
    final clearsTrust = pending
        .map((profile) => profile.endpoint)
        .toSet()
        .where((endpoint) => _store.trustFor(endpoint) != null)
        .length;
    final confirm = await previewProfiles(
      context,
      pending,
      title: '合并预览',
      conflicts: conflicts,
      tooMany: tooMany,
      description: clearsTrust == 0
          ? '导入后请逐台录入凭据并核对主机公钥。'
          : '导入将取消 $clearsTrust 个端点共用的信任。现有账号与导入账号均需重新核对相应主机。',
      confirm: '合并配置',
    );
    if (confirm != true || !mounted) return;
    _clearRouteFeedback();
    await _store.addProfiles(pending, requireNewTrust: true);
    _target ??= pending.first;
    _message = '导入完成。';
  });

  Future<void> _export() => _localChange(() async {
    final confirm = await previewProfiles(
      context,
      _store.profiles,
      title: '导出连接配置',
      description:
          'JSON 包含地址、账号、名称、分组与认证方式。请选择可信的设备本地目录。'
          '同名文件存在时，新文件可能自动添加后缀。若导出期间应用退出，请先检查所选目录再重试。',
      confirm: '选择本地目录',
    );
    if (confirm != true || !mounted) return;
    if (await _store.exportProfiles()) {
      _tone = WorkspaceTone.success;
      _message = '已导出并校验配置文件。若存在同名文件，新文件可能带有后缀。';
    } else {
      _tone = WorkspaceTone.neutral;
      _message = '已取消选择目录，未创建导出文件。';
    }
  });

  Future<void> _checkTrust(ssh.TrustChallenge challenge) =>
      _localChange(() async {
        final publicKey = await reviewHostKey(context, challenge);
        if (publicKey == null || !mounted) return;
        try {
          await _workspace.confirmTrust(challenge, publicKey);
          _message = '主机公钥已保存，请重新连接。';
        } on FormatException {
          _tone = WorkspaceTone.error;
          _message = '带外公钥与本次握手信息不匹配，或核对请求已过期。';
        }
      });

  Future<void> _addJump() => _localChange(() async {
    final target = _target;
    final hops = _jumpHosts;
    if (target == null || hops.length >= 4) return;
    final allowed = _store.profiles
        .where(
          (p) =>
              p.endpoint != target.endpoint &&
              !hops.any((hop) => hop.endpoint == p.endpoint),
        )
        .toList();
    final choice = await chooseJump(context, target, allowed, hops.length + 1);
    if (choice != null && mounted) {
      _clearRouteFeedback();
      await _store.saveRoute(target, [...hops, choice]);
    }
  });

  Future<void> _moveJump(Profile target, int index, String action) =>
      _localChange(() async {
        final hops = _store.jumpHostsFor(target);
        final moved = hops.removeAt(index);
        if (action == 'up') hops.insert(index - 1, moved);
        if (action == 'down') hops.insert(index + 1, moved);
        _clearRouteFeedback();
        await _store.saveRoute(target, hops);
      });

  Future<void> _connect() async {
    final target = _target;
    if (target == null || _locked) return;
    setState(() {
      _message = null;
      _tone = WorkspaceTone.error;
    });
    try {
      await _workspace.connect([..._jumpHosts, target]);
    } on FormatException {
      if (mounted) setState(() => _message = '每一跳必须使用不同的端点。');
    }
  }

  void _switch(int index) {
    if (index != 0 && index != 3 && _connection == null) {
      ScaffoldMessenger.of(context)
        ..removeCurrentSnackBar()
        ..showSnackBar(const SnackBar(content: Text('请先连接并完成主机核对。')));
      return;
    }
    if (_selected == index) return;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _selected = index;
      _visited.add(index);
    });
  }

  Future<void> _diagnose() async {
    Map<String, Object?>? device;
    try {
      device = await _local
          .invokeMapMethod<String, Object?>('diagnostics')
          .timeout(const Duration(seconds: 3));
    } on PlatformException {
      // Connection and file state are still available from this workspace.
    } on TimeoutException {
      // Leave unavailable device fields unreported in the preview.
    }
    if (!mounted) return;
    final api = device?['androidApi'];
    final secureLock = device?['secureScreenLock'] as bool?;
    final connection = _connection;
    final data = [
      'PocketOps ${device?['appVersion'] ?? "版本未知"}',
      'Android API ${api ?? "未知"}',
      '安全锁屏：${secureLock == null
          ? "未知"
          : secureLock
          ? "已设置"
          : "未设置"}',
      '连接：${_stateLabel(_workspace.state)}',
      if (_workspace.activeHopNumber case final hop?) '当前跳数：$hop',
      '当前服务器及配置：${connection == null ? "未连接" : "已选择（详情见服务器页面）"}',
      'PTY：${connection?.terminalCount ?? 0}/3',
      '文件通道：${connection?.fileChannelInUse == true ? "活动" : "空闲"}',
      '目录：${_directory.label}',
      '下载：${_download.label}',
      '能力：SSH 逐跳校验 / PTY / SFTP 只读 / Bash 补全 / 本地模板 / Linux、Docker、Podman 手动只读查询',
      if (_workspace.error case final error?) '本地状态：${_errorLabel(error)}',
    ].join('\n');
    final copy = await showDialog<bool>(
      context: context,
      animationStyle: WorkspaceMotion.dialog(context),
      builder: (context) => AlertDialog(
        title: const Text('脱敏诊断预览'),
        scrollable: true,
        content: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('仅在本机预览。复制后，其他应用可能读取剪贴板。'),
            const SizedBox(height: WorkspaceSpace.md),
            SelectableText(data, style: WorkspaceType.mono),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('关闭'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('复制这份诊断'),
          ),
        ],
      ),
    );
    if (copy != true || !mounted) return;
    var message = '已复制脱敏诊断。';
    try {
      await Clipboard.setData(ClipboardData(text: data))
          .timeout(const Duration(seconds: 3));
    } on PlatformException {
      message = '无法复制诊断，请重试。';
    } on TimeoutException {
      message = '无法确认是否已复制，请检查剪贴板。';
    }
    if (mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
    }
  }

  @override
  Widget build(BuildContext context) => PopScope<void>(
    canPop: _selected == 0,
    onPopInvokedWithResult: (didPop, _) {
      if (didPop || _selected == 0) return;
      final close = _selected == 2 ? _filePreviewBack : null;
      if (close != null) {
        close();
      } else {
        _switch(0);
      }
    },
    child: _workspaceView(),
  );

  Widget _workspaceView() {
    final connection = _connection;
    return WorkspaceShell(
      selected: _selected,
      onSelect: _switch,
      endpoint: connection?.targetLabel,
      dialing: _dialing,
      disconnect: _workspace.disconnect,
      diagnose: _diagnose,
      pages: [
        _servers(),
        if (connection != null && _visited.contains(1))
          TerminalPage(
            key: ObjectKey(connection),
            connection: connection,
            visible: _selected == 1,
          )
        else
          const SizedBox.shrink(),
        if (connection != null && _visited.contains(2))
          FileBrowserPage(
            key: ObjectKey(connection),
            connection: connection,
            onPreviewBackChanged: (close) {
              if (identical(_connection, connection)) _filePreviewBack = close;
            },
            onDirectoryState: (state) {
              if (identical(_connection, connection)) _directory = state;
            },
            onDownloadState: (state) {
              if (identical(_connection, connection)) _download = state;
            },
          )
        else
          const SizedBox.shrink(),
        if (_visited.contains(3))
          CommandAssistantPage(connection: connection)
        else
          const SizedBox.shrink(),
        if (connection != null && _visited.contains(4))
          ManagementPage(key: ObjectKey(connection), connection: connection)
        else
          const SizedBox.shrink(),
      ],
    );
  }

  Widget _servers() {
    if (_loading) {
      return const Center(
        child: Padding(
          padding: WorkspaceSpace.page,
          child: WorkspaceProgress(label: '正在读取服务器配置'),
        ),
      );
    }
    final challenge = _workspace.challenge;
    final error = _workspace.error;
    final target = _target;
    return ServerDirectory(
      scroll: _serverScroll,
      profiles: _storageReady ? _store.profiles : null,
      selected: target,
      locked: _locked,
      select: _selectProfile,
      add: _add,
      importProfiles: _import,
      exportProfiles: _export,
      onAction: (profile, action) => switch (action) {
        ProfileAction.edit => _edit(profile),
        ProfileAction.credential => _saveCredential(profile),
        ProfileAction.remove => _remove(profile),
      },
      header: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (challenge != null && _storageReady) ...[
            WorkspaceNotice(
              tone: challenge.previous == null
                  ? WorkspaceTone.warning
                  : WorkspaceTone.error,
              icon: WorkspaceGlyph.gppMaybeOutlined,
              message: challenge.previous == null
                  ? '主机身份待核对，连接已阻止'
                  : '主机公钥变更，连接已阻止',
              description: endpointLabel(challenge.endpoint),
              action: Wrap(
                spacing: WorkspaceSpace.sm,
                children: [
                  FilledButton(
                    onPressed: _busy ? null : () => _checkTrust(challenge),
                    child: const Text('核对主机公钥'),
                  ),
                  TextButton(
                    onPressed: _busy ? null : _workspace.dismissChallenge,
                    child: const Text('放弃本次核对'),
                  ),
                ],
              ),
            ),
            const SizedBox(height: WorkspaceSpace.md),
          ],
          if (_message != null || !_storageReady) ...[
            WorkspaceNotice(
              icon: (_storageReady ? _tone : WorkspaceTone.error).icon,
              tone: _tone,
              attention: !_storageReady,
              message: _message ?? '本地配置需要重新读取。',
              action: _storageReady
                  ? null
                  : TextButton(
                      onPressed: _busy || _dialing ? null : _load,
                      child: const Text('重新读取'),
                    ),
            ),
            const SizedBox(height: WorkspaceSpace.md),
          ],
          if (error != null) ...[
            WorkspaceNotice(
              attention: true,
              icon: WorkspaceGlyph.errorOutline,
              message: _errorLabel(error),
            ),
            const SizedBox(height: WorkspaceSpace.md),
          ],
          if (_busy) ...[
            const WorkspaceProgress(label: '正在处理本地配置'),
            const SizedBox(height: WorkspaceSpace.md),
          ],
          if (_storageReady) ...[
            if (_store.pendingCredentialDeletes.isNotEmpty)
              TextButton(
                onPressed: _locked ? null : _retryCredentialCleanup,
                child: const Text('重试清理已移除服务器的凭据'),
              ),
            if (_store.unusedTrust.isNotEmpty)
              TextButton(
                onPressed: _locked ? null : _clearUnusedTrust,
                child: const Text('清理未使用的主机信任'),
              ),
            if (target != null) ...[
              ConnectionPath(
                target: target,
                jumps: _jumpHosts,
                state: _workspace.state,
                label: _stateLabel(_workspace.state),
                activeHop: _dialing ? _workspace.activeHopNumber : null,
                lastConnected: _lastConnected[target.id],
                locked: _locked,
                connect: _connect,
                terminal: () => _switch(1),
                addJump: _addJump,
                moveJump: (index, action) => _moveJump(target, index, action),
              ),
              const SizedBox(height: WorkspaceSpace.xl),
            ],
          ],
        ],
      ),
    );
  }

  void _selectProfile(Profile profile) {
    if (_locked) return;
    FocusManager.instance.primaryFocus?.unfocus();
    if (_target?.id != profile.id) _workspace.disconnect();
    setState(() {
      _target = profile;
      _message = null;
    });
    _serverScroll.jumpTo(0);
  }
}

String _stateLabel(ssh.ConnectionState state) => switch (state) {
  ssh.ConnectionState.idle => '未连接',
  ssh.ConnectionState.dialing => '正在拨号',
  ssh.ConnectionState.checking => '正在校验主机公钥',
  ssh.ConnectionState.authenticating => '正在授权并认证当前一跳',
  ssh.ConnectionState.connected => '已连接',
  ssh.ConnectionState.trustRequired => '主机身份待核对',
  ssh.ConnectionState.failed => '连接失败',
};

String _errorLabel(ssh.ConnectionError error) => switch (error) {
  ssh.ConnectionError.timeout => '连接超时，请检查网络后手动重试。',
  ssh.ConnectionError.network => '传输已断开，活动通道已失效。',
  ssh.ConnectionError.protocol => 'SSH 握手或协议失败，请核对服务器设置。',
  ssh.ConnectionError.authentication => '服务器拒绝或未完成认证，请核对账号和凭据。',
  ssh.ConnectionError.missingCredential => '路径上有服务器尚未录入凭据。',
  ssh.ConnectionError.unlockCancelled => '已取消设备授权。',
  ssh.ConnectionError.deviceLock => '请设置安全的设备锁屏凭据。',
  ssh.ConnectionError.credentialUnavailable => '凭据无法读取或私钥格式不受支持，请重新录入。',
  ssh.ConnectionError.channelCleanup => '通道无法安全回收，整条连接已失效。',
  ssh.ConnectionError.localStorage => '本地数据无法保存或读取。',
};
