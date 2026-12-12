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
import 'profile_dialogs.dart';
import 'workspace_components.dart';
import 'workspace_icon.dart';

const _local = MethodChannel('dev.pocketops.candidate/local');
const _lifecycle = MethodChannel('dev.pocketops.candidate/lifecycle');

const _destinations = [
  (
    label: '服务器',
    icon: WorkspaceGlyph.dnsOutlined,
    selected: WorkspaceGlyph.dns,
  ),
  (
    label: '终端',
    icon: WorkspaceGlyph.terminalOutlined,
    selected: WorkspaceGlyph.terminal,
  ),
  (
    label: '文件',
    icon: WorkspaceGlyph.folderOutlined,
    selected: WorkspaceGlyph.folder,
  ),
  (label: '助手', icon: WorkspaceGlyph.code, selected: WorkspaceGlyph.code),
  (
    label: '管理',
    icon: WorkspaceGlyph.monitorHeartOutlined,
    selected: WorkspaceGlyph.monitorHeart,
  ),
];

class CandidateHome extends StatefulWidget {
  const CandidateHome({super.key});

  @override
  State<CandidateHome> createState() => _CandidateHomeState();
}

class _CandidateHomeState extends State<CandidateHome> {
  final _store = ProfileStore();
  final _vault = CredentialVault();
  late final _workspace = ssh.SshWorkspace(_store, _vault);
  final _serverSearch = TextEditingController();
  final _serverScroll = ScrollController();
  final _visited = <int>{0};
  Profile? _target;
  List<Profile> get _jumpHosts => _store.jumpHostsFor(_target);
  ssh.VerifiedConnection? _connection;
  bool _loading = true;
  bool _storageReady = false;
  bool _busy = false;
  String? _message;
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
      if (mounted)
        setState(() {
          final current = {
            for (final profile in _store.profiles) profile.id: profile,
          };
          _target = current[_target?.id];
          _loading = false;
          _storageReady = true;
          _message = cleaned ? null : '部分已移除服务器的凭据仍待清理，可以重试。';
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
        _filePreviewBack = null;
        _directory = FileViewState.idle;
        if (updated == null && _download == FileViewState.publishing) {
          _download = FileViewState.unknown;
          _message = '文件发布结果未知。请检查所选目录是否有未完成的新文件。';
        } else if (updated == null &&
            (_download == FileViewState.choosing ||
                _download == FileViewState.transferring)) {
          _download = FileViewState.cancelled;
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
    _serverSearch.dispose();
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
    if (_busy) return;
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      await action();
    } on FormatException {
      _message = '输入无效、存在相同的端点及账号，或超过 200 项上限。';
    } on ImportRowError catch (failure) {
      _message = '第 ${failure.row} 条配置无效。请修正后重新导入。';
    } on PlatformException catch (failure) {
      if (_store.requiresReload) _storageReady = false;
      _message = switch (failure.code) {
        'device_lock' => '请先设置安全的设备锁屏凭据。',
        'cancelled' => '已取消设备授权。',
        'credential_unavailable' || 'device_locked' => '设备凭据不可用，请重新授权或录入。',
        'credential_unconfirmed' => '凭据保存结果未知。请重新授权保存后再连接。',
        'credential_cleanup_pending' => '待清理的凭据过多。请先重试清理。',
        'profile_used_as_jump' => '此服务器仍被其他连接路径用作跳板。请先调整对应路径。',
        'route_endpoint_conflict' => '新地址与当前连接路径上的跳板相同。请先调整路径。',
        'storage_unconfirmed' => '本地保存结果未能确认。请重新读取配置后核对。',
        'invalid_import' => '请选择设备本地的 UTF-8 配置文件，格式须有效且不超过 256 KiB。',
        'import_timeout' => '读取配置超时。请检查文件位置后重试。',
        'export_provider' => '请选择支持创建文件的设备本地目录。',
        'export_not_created' => '未创建导出文件，目录不可写或响应超时。',
        'export_unknown' => '导出结果未知，请检查所选目录',
        'export_busy' => '上次导出仍在等待系统返回，请稍后重试。',
        _ => '本地存储操作失败，请重试。',
      };
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _add() => _localChange(() async {
    final profile = await editProfile(context);
    if (profile == null || !mounted) return;
    await _store.addProfiles([profile]);
    _target ??= profile;
    _message = '已添加服务器。请录入凭据后连接。';
    if (mounted) await _enterCredential(profile);
  });

  Future<void> _edit(Profile profile) => _localChange(() async {
    final draft = await editProfile(context, profile: profile);
    if (draft == null || !mounted) return;
    if (draft.binding != profile.binding) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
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
              onPressed: () => Navigator.pop(context, true),
              child: const Text('确认更换'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
    }
    _workspace.dismissChallenge();
    final updated = await _store.updateProfile(profile, draft);
    if (_target == profile) _target = updated;
    if (updated.id == profile.id) {
      _message = '已更新服务器配置。';
    } else {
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
      _workspace.dismissChallenge();
      final cleanupComplete = await _vault.save(
        profile,
        value.bytes,
        publicKey: value.publicKey,
      );
      _message = cleanupComplete ? '凭据已加密保存。' : '新凭据已加密保存。旧密钥会在下次更换或移除时重试清理。';
    } finally {
      value.bytes.fillRange(0, value.bytes.length, 0);
    }
  }

  Future<void> _remove(Profile profile) => _localChange(() async {
    final choice = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('移除服务器和凭据'),
        content: Text('从候选应用移除 ${profile.name} 的连接配置与凭据。该端点已核对的主机公钥会保留。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('移除'),
          ),
        ],
      ),
    );
    if (choice != true) return;
    _workspace.dismissChallenge();
    await _store.deleteProfile(profile);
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
      builder: (context) => AlertDialog(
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
            onPressed: () => Navigator.pop(context, true),
            child: const Text('清理'),
          ),
        ],
      ),
    );
    if (!mounted || confirm != true) return;
    _workspace.dismissChallenge();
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
    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('合并预览 · ${pending.length} 条'),
        content: SizedBox(
          width: 440,
          height: 280,
          child: ListView(
            children: [
              if (tooMany) const Text('合并后会超过 200 条配置上限。'),
              if (conflicts.isNotEmpty)
                Text('检测到 ${conflicts.length} 条重复端点和账号。请修正文件。'),
              if (conflicts.isEmpty && !tooMany)
                Text(
                  clearsTrust == 0
                      ? '导入后请逐台录入凭据并核对主机公钥。'
                      : '导入将取消 $clearsTrust 个端点共用的信任。现有账号与导入账号均需重新核对相应主机。',
                ),
              const SizedBox(height: 8),
              for (final profile in pending)
                ListTile(
                  title: Text(profile.name),
                  subtitle: Text(profile.targetLabel),
                  trailing: conflicts.contains(profile)
                      ? const Text('重复')
                      : null,
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: conflicts.isNotEmpty || tooMany
                ? null
                : () => Navigator.pop(context, true),
            child: const Text('合并配置'),
          ),
        ],
      ),
    );
    if (confirm != true) return;
    _workspace.dismissChallenge();
    await _store.addProfiles(pending, requireNewTrust: true);
    _target ??= pending.first;
    _message = '导入完成。';
  });

  Future<void> _export() => _localChange(() async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('导出连接配置'),
        content: SizedBox(
          width: 440,
          height: 250,
          child: ListView(
            children: [
              const Text(
                'JSON 包含地址、账号、名称、分组与认证方式。请选择可信的设备本地目录；同名文件存在时，新文件可能自动添加后缀。',
              ),
              const SizedBox(height: 8),
              for (final profile in _store.profiles)
                ListTile(
                  title: Text(profile.name),
                  subtitle: Text(profile.targetLabel),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('选择本地目录'),
          ),
        ],
      ),
    );
    if (confirm != true || !mounted) return;
    if (await _store.exportProfiles()) {
      _message = '已导出并校验配置文件。若存在同名文件，新文件可能带有后缀。';
    }
  });

  Future<void> _checkTrust(ssh.TrustChallenge challenge) =>
      _localChange(() async {
        final publicKey = await reviewHostKey(context, challenge);
        if (publicKey == null) return;
        try {
          await _workspace.confirmTrust(challenge, publicKey);
          _message = '主机公钥已保存，请重新连接。';
        } on FormatException {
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
    final choice = await showDialog<Profile>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('追加跳板'),
        children: [
          if (allowed.isEmpty)
            const Padding(
              padding: EdgeInsets.all(24),
              child: Text('请先添加其他服务器。'),
            ),
          for (final hop in allowed)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(context, hop),
              child: ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(hop.name),
                subtitle: Text(hop.targetLabel),
              ),
            ),
        ],
      ),
    );
    if (choice != null) {
      _workspace.dismissChallenge();
      await _store.saveRoute(target, [...hops, choice]);
    }
  });

  Future<void> _moveJump(Profile target, int index, String action) =>
      _localChange(() async {
        final hops = _store.jumpHostsFor(target);
        final moved = hops.removeAt(index);
        if (action == 'up') hops.insert(index - 1, moved);
        if (action == 'down') hops.insert(index + 1, moved);
        _workspace.dismissChallenge();
        await _store.saveRoute(target, hops);
      });

  Future<void> _connect() async {
    final target = _target;
    if (target == null || _locked) return;
    setState(() => _message = null);
    try {
      await _workspace.connect([..._jumpHosts, target]);
    } on FormatException {
      if (mounted) setState(() => _message = '每一跳必须使用不同的端点。');
    }
  }

  void _switch(int index) {
    if (index != 0 && index != 3 && _connection == null) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('请先连接并完成主机核对。')));
      return;
    }
    if (_selected != index) FocusManager.instance.primaryFocus?.unfocus();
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
      builder: (context) => AlertDialog(
        title: const Text('脱敏诊断预览'),
        content: SingleChildScrollView(child: SelectableText(data)),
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
    child: _workspaceView(context),
  );

  Widget _workspaceView(BuildContext context) {
    final connection = _connection;
    final size = MediaQuery.sizeOf(context);
    final keyboardHeight = MediaQuery.viewInsetsOf(context).bottom;
    final useRail = size.width >= 760 && keyboardHeight == 0;
    final endpoint =
        _selected != 0 && (keyboardHeight == 0 || size.height >= 500)
        ? connection?.targetLabel
        : null;
    return Scaffold(
      appBar: AppBar(
        toolbarHeight: endpoint == null
            ? null
            : MediaQuery.textScalerOf(context).scale(40) + 16,
        title: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              switch (_selected) {
                1 => '远程终端',
                2 => '只读文件',
                3 => '命令助手',
                4 => '系统与容器',
                _ => 'PocketOps',
              },
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            if (endpoint != null)
              Tooltip(
                message: endpoint,
                excludeFromSemantics: true,
                child: Text(
                  endpoint,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.labelMedium,
                ),
              ),
          ],
        ),
        actions: [
          if (_selected == 0)
            IconButton(
              onPressed: () => showAboutDialog(
                context: context,
                applicationName: 'PocketOps',
                applicationLegalese:
                    'PocketOps 依据 GNU AGPL-3.0 发布，不提供担保。'
                    '基于 ServerBox 的迁移评估，保留 lollipopkit 及贡献者归属。',
                children: const [
                  Text('项目与对应源码'),
                  SelectableText('https://github.com/koajsj/PocketOps'),
                ],
              ),
              tooltip: '关于与许可证',
              icon: const WorkspaceIcon(WorkspaceGlyph.descriptionOutlined),
            ),
          IconButton(
            onPressed: _diagnose,
            tooltip: '脱敏诊断',
            icon: const WorkspaceIcon(WorkspaceGlyph.infoOutline),
          ),
          if (connection != null || _dialing)
            IconButton(
              onPressed: _workspace.disconnect,
              tooltip: connection == null ? '取消连接' : '断开连接',
              icon: const WorkspaceIcon(WorkspaceGlyph.linkOff),
            ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: Row(
          children: [
            if (useRail)
              NavigationRail(
                selectedIndex: _selected,
                onDestinationSelected: _switch,
                labelType: NavigationRailLabelType.all,
                scrollable: true,
                destinations: [
                  for (final destination in _destinations)
                    NavigationRailDestination(
                      icon: WorkspaceIcon(destination.icon),
                      selectedIcon: WorkspaceIcon(destination.selected),
                      label: Text(destination.label),
                    ),
                ],
              )
            else
              const SizedBox.shrink(),
            Expanded(
              child: IndexedStack(
                index: _selected,
                children: [
                  ExcludeFocus(
                    excluding: _selected != 0,
                    child: _servers(context),
                  ),
                  if (connection != null && _visited.contains(1))
                    ExcludeFocus(
                      excluding: _selected != 1,
                      child: TerminalPage(
                        key: ObjectKey(connection),
                        connection: connection,
                        visible: _selected == 1,
                      ),
                    )
                  else
                    const SizedBox.shrink(),
                  if (connection != null && _visited.contains(2))
                    ExcludeFocus(
                      excluding: _selected != 2,
                      child: FileBrowserPage(
                        key: ObjectKey(connection),
                        connection: connection,
                        onPreviewBackChanged: (close) {
                          if (identical(_connection, connection)) {
                            _filePreviewBack = close;
                          }
                        },
                        onDirectoryState: (state) {
                          if (identical(_connection, connection))
                            _directory = state;
                        },
                        onDownloadState: (state) {
                          if (identical(_connection, connection))
                            _download = state;
                        },
                      ),
                    )
                  else
                    const SizedBox.shrink(),
                  if (_visited.contains(3))
                    ExcludeFocus(
                      excluding: _selected != 3,
                      child: CommandAssistantPage(connection: connection),
                    )
                  else
                    const SizedBox.shrink(),
                  if (connection != null && _visited.contains(4))
                    ExcludeFocus(
                      excluding: _selected != 4,
                      child: ManagementPage(
                        key: ObjectKey(connection),
                        connection: connection,
                      ),
                    )
                  else
                    const SizedBox.shrink(),
                ],
              ),
            ),
          ],
        ),
      ),
      bottomNavigationBar: useRail || keyboardHeight > 0
          ? null
          : NavigationBar(
              selectedIndex: _selected,
              onDestinationSelected: _switch,
              destinations: [
                for (final destination in _destinations)
                  NavigationDestination(
                    icon: WorkspaceIcon(destination.icon),
                    selectedIcon: WorkspaceIcon(destination.selected),
                    label: destination.label,
                  ),
              ],
            ),
    );
  }

  Widget _servers(BuildContext context) {
    if (_loading) {
      return const Center(
        child: CircularProgressIndicator(semanticsLabel: '正在读取服务器配置'),
      );
    }
    final theme = Theme.of(context);
    final status = _stateLabel(_workspace.state);
    final challenge = _workspace.challenge;
    final error = _workspace.error;
    final target = _target;
    final activeHop = _dialing ? _workspace.activeHopNumber : null;
    final query = _serverSearch.text.trim().toLowerCase();
    final profiles = _store.profiles;
    final visible = query.isEmpty
        ? profiles
        : profiles.where((profile) {
            return [
              profile.name,
              profile.group,
              profile.targetLabel,
            ].any((field) => field.toLowerCase().contains(query));
          }).toList();
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 800),
        child: CustomScrollView(
          controller: _serverScroll,
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          slivers: [
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (challenge != null && _storageReady) ...[
                      WorkspaceNotice(
                        attention: true,
                        icon: WorkspaceGlyph.gppMaybeOutlined,
                        message: challenge.previous == null
                            ? '等待主机公钥核对'
                            : '主机公钥变更，连接已阻止',
                        description: endpointLabel(challenge.endpoint),
                        action: FilledButton(
                          onPressed: _busy
                              ? null
                              : () => _checkTrust(challenge),
                          child: const Text('核对主机公钥'),
                        ),
                      ),
                      const SizedBox(height: 12),
                    ],
                    if (_message != null ||
                        error != null ||
                        !_storageReady) ...[
                      WorkspaceNotice(
                        icon: error != null || !_storageReady
                            ? WorkspaceGlyph.errorOutline
                            : WorkspaceGlyph.infoOutline,
                        attention: error != null || !_storageReady,
                        message:
                            _message ??
                            (error == null ? status : _errorLabel(error)),
                        action: _storageReady
                            ? null
                            : TextButton(
                                onPressed: _busy || _dialing ? null : _load,
                                child: const Text('重新读取'),
                              ),
                      ),
                      const SizedBox(height: 12),
                    ],
                    if (_busy || _dialing)
                      const LinearProgressIndicator(semanticsLabel: '操作进行中'),
                    if (_storageReady) ...[
                      if (_store.pendingCredentialDeletes.isNotEmpty)
                        Align(
                          alignment: AlignmentDirectional.centerStart,
                          child: TextButton(
                            onPressed: _locked ? null : _retryCredentialCleanup,
                            child: const Text('重试清理已移除服务器的凭据'),
                          ),
                        ),
                      if (_store.unusedTrust.isNotEmpty)
                        Align(
                          alignment: AlignmentDirectional.centerStart,
                          child: TextButton(
                            onPressed: _locked ? null : _clearUnusedTrust,
                            child: const Text('清理未使用的主机信任'),
                          ),
                        ),
                      if (target != null) ...[
                        _connectionPanel(
                          context,
                          target,
                          activeHop == null
                              ? status
                              : '$status · 第 $activeHop / ${_jumpHosts.length + 1} 跳',
                        ),
                        const SizedBox(height: 24),
                      ],
                      Semantics(
                        header: true,
                        child: Text('服务器', style: theme.textTheme.titleLarge),
                      ),
                      const SizedBox(height: 8),
                      if (profiles.isNotEmpty) ...[
                        TextField(
                          controller: _serverSearch,
                          onChanged: (_) => setState(() {}),
                          textInputAction: TextInputAction.search,
                          decoration: InputDecoration(
                            labelText: '搜索名称、分组或地址',
                            prefixIcon: const WorkspaceIcon(
                              WorkspaceGlyph.search,
                            ),
                            suffixIcon: _serverSearch.text.isEmpty
                                ? null
                                : IconButton(
                                    tooltip: '清除服务器搜索',
                                    onPressed: () =>
                                        setState(_serverSearch.clear),
                                    icon: const WorkspaceIcon(
                                      WorkspaceGlyph.clear,
                                    ),
                                  ),
                          ),
                        ),
                        const SizedBox(height: 8),
                      ],
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          if (profiles.isNotEmpty)
                            FilledButton.tonalIcon(
                              onPressed: _locked ? null : _add,
                              icon: const WorkspaceIcon(WorkspaceGlyph.add),
                              label: const Text('添加服务器'),
                            ),
                          TextButton.icon(
                            onPressed: _locked ? null : _import,
                            icon: const WorkspaceIcon(
                              WorkspaceGlyph.fileOpenOutlined,
                            ),
                            label: const Text('导入配置'),
                          ),
                          if (profiles.isNotEmpty)
                            TextButton.icon(
                              onPressed: _locked ? null : _export,
                              icon: const WorkspaceIcon(WorkspaceGlyph.saveAlt),
                              label: const Text('导出配置'),
                            ),
                        ],
                      ),
                      if (profiles.isEmpty)
                        WorkspaceEmptyState(
                          icon: WorkspaceGlyph.dnsOutlined,
                          title: '尚未添加服务器',
                          description: '添加目标后录入凭据，首次连接时核对主机公钥。',
                          action: FilledButton.icon(
                            onPressed: _locked ? null : _add,
                            icon: const WorkspaceIcon(WorkspaceGlyph.add),
                            label: const Text('添加服务器'),
                          ),
                        )
                      else if (visible.isEmpty)
                        const WorkspaceEmptyState(
                          icon: WorkspaceGlyph.search,
                          title: '没有匹配的服务器',
                        ),
                    ],
                  ],
                ),
              ),
            ),
            if (_storageReady)
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                sliver: SliverList(
                  delegate: SliverChildBuilderDelegate(
                    (context, index) => _serverRow(visible[index]),
                    childCount: visible.length,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _connectionPanel(BuildContext context, Profile target, String status) {
    final theme = Theme.of(context);
    return WorkspacePanel(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Semantics(
              header: true,
              child: Text('连接路径', style: theme.textTheme.titleMedium),
            ),
            const SizedBox(height: 4),
            Semantics(
              liveRegion: true,
              child: Text(status, style: theme.textTheme.bodyMedium),
            ),
            const SizedBox(height: 8),
            for (final (index, hop) in _jumpHosts.indexed)
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(hop.name),
                subtitle: Text('第 ${index + 1} 跳 · ${hop.targetLabel}'),
                leading: const WorkspaceIcon(WorkspaceGlyph.altRoute),
                trailing: PopupMenuButton<String>(
                  icon: const WorkspaceIcon(WorkspaceGlyph.moreVert),
                  enabled: !_locked,
                  tooltip: '调整第 ${index + 1} 跳',
                  onSelected: (action) => _moveJump(target, index, action),
                  itemBuilder: (_) => [
                    if (index > 0)
                      const PopupMenuItem(value: 'up', child: Text('移到上一跳')),
                    if (index + 1 < _jumpHosts.length)
                      const PopupMenuItem(value: 'down', child: Text('移到下一跳')),
                    const PopupMenuItem(value: 'remove', child: Text('移除跳板')),
                  ],
                ),
              ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const WorkspaceIcon(WorkspaceGlyph.flagOutlined),
              title: Text(target.name),
              subtitle: Text(target.targetLabel),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (_connection != null)
                  FilledButton.icon(
                    onPressed: () => _switch(1),
                    icon: const WorkspaceIcon(WorkspaceGlyph.terminal),
                    label: const Text('打开终端'),
                  )
                else if (!_dialing)
                  FilledButton.icon(
                    onPressed: _locked ? null : _connect,
                    icon: const WorkspaceIcon(WorkspaceGlyph.link),
                    label: const Text('连接'),
                  ),
                if (_connection != null || _dialing)
                  OutlinedButton.icon(
                    onPressed: _workspace.disconnect,
                    icon: const WorkspaceIcon(WorkspaceGlyph.linkOff),
                    label: Text(_dialing ? '取消连接' : '断开连接'),
                  )
                else
                  OutlinedButton(
                    onPressed: _locked || _jumpHosts.length >= 4
                        ? null
                        : _addJump,
                    child: const Text('追加跳板'),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  void _selectProfile(Profile profile) {
    FocusManager.instance.primaryFocus?.unfocus();
    if (_target?.id != profile.id) _workspace.disconnect();
    setState(() {
      _target = profile;
      _message = null;
    });
    _serverScroll.jumpTo(0);
  }

  Widget _serverRow(Profile profile) {
    return ListTile(
      key: ValueKey(profile.id),
      contentPadding: const EdgeInsets.symmetric(horizontal: 12),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      selectedTileColor: Theme.of(context).colorScheme.secondaryContainer,
      title: Text(profile.name),
      subtitle: Text(
        [
          if (profile.group.isNotEmpty) profile.group,
          profile.targetLabel,
        ].join(' · '),
      ),
      selected: _target == profile,
      leading: WorkspaceIcon(
        _target == profile
            ? WorkspaceGlyph.checkCircleOutline
            : WorkspaceGlyph.dnsOutlined,
      ),
      onTap: _locked ? null : () => _selectProfile(profile),
      trailing: Semantics(
        identifier: 'profile-actions',
        child: PopupMenuButton<String>(
          icon: const WorkspaceIcon(WorkspaceGlyph.moreVert),
          enabled: !_locked,
          tooltip: '${profile.name} 的本地配置操作',
          onSelected: (action) => switch (action) {
            'credential' => _saveCredential(profile),
            'edit' => _edit(profile),
            _ => _remove(profile),
          },
          itemBuilder: (_) => const [
            PopupMenuItem(value: 'edit', child: Text('编辑服务器')),
            PopupMenuItem(value: 'credential', child: Text('录入或更换凭据')),
            PopupMenuItem(value: 'remove', child: Text('移除服务器和凭据')),
          ],
        ),
      ),
    );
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
