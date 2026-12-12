import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../platform/credential_vault.dart';
import '../profiles/profile_store.dart';
import '../ssh/private_key_credential.dart';
import '../ssh/workspace.dart';
import 'workspace_components.dart';
import 'workspace_icon.dart';

Future<Profile?> editProfile(BuildContext context, {Profile? profile}) =>
    showDialog<Profile>(
      context: context,
      animationStyle: WorkspaceMotion.dialog(context),
      builder: (_) => _ProfileDialog(profile: profile),
    );

Future<({Uint8List bytes, String? publicKey})?> editCredential(
  BuildContext context,
  Profile profile,
) => showDialog(
  context: context,
  animationStyle: WorkspaceMotion.dialog(context),
  builder: (_) => _CredentialDialog(profile: profile),
);

Future<String?> reviewHostKey(BuildContext context, TrustChallenge challenge) =>
    showDialog(
      context: context,
      animationStyle: WorkspaceMotion.dialog(context),
      builder: (_) => _TrustDialog(challenge: challenge),
    );

class _ProfileDialog extends StatefulWidget {
  const _ProfileDialog({this.profile});
  final Profile? profile;

  @override
  State<_ProfileDialog> createState() => _ProfileDialogState();
}

class _ProfileDialogState extends State<_ProfileDialog> {
  late final _name = TextEditingController(text: widget.profile?.name);
  late final _group = TextEditingController(text: widget.profile?.group);
  late final _host = TextEditingController(text: widget.profile?.endpoint.host);
  late final _port = TextEditingController(
    text: (widget.profile?.endpoint.port ?? 22).toString(),
  );
  late final _user = TextEditingController(text: widget.profile?.username);
  late CredentialKind _kind = widget.profile?.kind ?? CredentialKind.password;
  String? _error;

  void _save() {
    try {
      final profile = Profile.create(
        id: widget.profile?.id,
        name: _name.text,
        group: _group.text,
        host: _host.text,
        port: int.parse(_port.text),
        username: _user.text,
        kind: _kind,
      );
      Navigator.pop(context, profile);
    } on FormatException {
      setState(() => _error = '请检查名称、DNS 主机名或 IP、端口和账号。');
    }
  }

  @override
  void dispose() {
    for (final input in [_name, _group, _host, _port, _user]) {
      input.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.profile == null ? '添加服务器' : '编辑服务器'),
    scrollable: true,
    content: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const _FieldGroup('本地标识'),
        _field(_name, '名称', 100, identifier: 'profile-name'),
        _field(_group, '分组（可选）', 100),
        const _FieldGroup('SSH 连接'),
        _field(
          _host,
          '主机名或 IP',
          255,
          identifier: 'profile-host',
          keyboard: TextInputType.url,
        ),
        _field(
          _port,
          '端口',
          5,
          keyboard: TextInputType.number,
          identifier: 'profile-port',
        ),
        _field(_user, 'SSH 用户名', 128, identifier: 'profile-account'),
        DropdownButtonFormField<CredentialKind>(
          icon: const WorkspaceIcon(WorkspaceGlyph.arrowDropDown),
          initialValue: _kind,
          isExpanded: true,
          itemHeight: null,
          decoration: const InputDecoration(labelText: '认证方式'),
          items: const [
            DropdownMenuItem(value: CredentialKind.password, child: Text('密码')),
            DropdownMenuItem(
              value: CredentialKind.ed25519,
              child: Text('Ed25519 私钥'),
            ),
            DropdownMenuItem(
              value: CredentialKind.privateKey,
              child: Text('SSH 私钥'),
            ),
          ],
          onChanged: (value) => setState(() => _kind = value!),
        ),
        const SizedBox(height: WorkspaceSpace.sm),
        if (_kind == CredentialKind.privateKey)
          const Text('可使用 OpenSSH 或受支持的 PEM 私钥文件。'),
        Text(
          widget.profile == null
              ? '保存后可单独录入凭据，连接由你发起。'
              : '更改端点、账号或认证方式后，需要重新录入凭据。',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        if (_error != null) _failure(_error!),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('取消'),
      ),
      FilledButton(
        onPressed: _save,
        child: Text(widget.profile == null ? '添加' : '保存'),
      ),
    ],
  );
}

class _CredentialDialog extends StatefulWidget {
  const _CredentialDialog({required this.profile});
  final Profile profile;

  @override
  State<_CredentialDialog> createState() => _CredentialDialogState();
}

class _CredentialDialogState extends State<_CredentialDialog> {
  final _secret = TextEditingController();
  final _publicKey = TextEditingController();
  final _passphrase = TextEditingController();
  String? _privateKey;
  String? _error;
  bool _readingKey = false;
  bool _checkingKey = false;
  bool get _busy => _readingKey || _checkingKey;

  Future<void> _readPrivateKey(Future<String?> Function() read) async {
    setState(() {
      _readingKey = true;
    });
    try {
      final text = await read();
      if (text == null || !mounted) return;
      final pem = normalizePrivateKey(text);
      if (_privateKey != null && _privateKey != pem) {
        _passphrase.clear();
        _publicKey.clear();
      }
      setState(() {
        _privateKey = pem;
        _error = null;
      });
    } on UnsupportedError {
      if (mounted) {
        setState(
          () => _error =
              '不支持此文件格式。请选择 OpenSSH、RSA PRIVATE KEY 或 EC PRIVATE KEY 私钥。',
        );
      }
    } on FormatException {
      if (mounted) setState(() => _error = '私钥文本无效或不完整，请选择完整的私钥。');
    } on PlatformException catch (failure) {
      if (mounted) {
        setState(
          () => _error = switch (failure.code) {
            'private_key_timeout' => '读取私钥文件超时，请重试。',
            'export_busy' => '上次导出仍在等待系统返回，请稍后重试。',
            'private_key_size' => '请选择非空且不超过 64 KiB 的私钥文件。',
            _ => '无法读取私钥，请检查文件访问权限或重新选择。',
          },
        );
      }
    } on TimeoutException {
      if (mounted) setState(() => _error = '读取剪贴板超时，请重试。');
    } finally {
      if (mounted) setState(() => _readingKey = false);
    }
  }

  Future<void> _pastePrivateKey() => _readPrivateKey(() async {
    final clipboard = await Clipboard.getData(Clipboard.kTextPlain)
        .timeout(const Duration(seconds: 3));
    return clipboard?.text ?? '';
  });

  Future<void> _save() async {
    if (_busy) return;
    final useKey = widget.profile.kind != CredentialKind.password;
    final text = useKey ? _privateKey ?? '' : _secret.text;
    final passphrase = _passphrase.text;
    try {
      if (text.isEmpty) throw const FormatException();
      final stored = useKey
          ? jsonEncode({'privateKey': text, 'passphrase': passphrase})
          : text;
      final bytes = const Utf8Encoder().convert(stored);
      if (bytes.length > maxCredentialBytes || utf8.decode(bytes) != stored) {
        bytes.fillRange(0, bytes.length, 0);
        throw const FormatException();
      }
      String? publicKey;
      if (useKey) {
        setState(() {
          _checkingKey = true;
          _error = null;
        });
        try {
          publicKey = await compute(validateNewPrivateKey, (
            pem: text,
            passphrase: passphrase,
            publicKey: _publicKey.text,
            ed25519Only: widget.profile.kind == CredentialKind.ed25519,
          ));
        } finally {
          if (publicKey == null || !mounted)
            bytes.fillRange(0, bytes.length, 0);
          if (mounted) setState(() => _checkingKey = false);
        }
        if (!mounted || ModalRoute.of(context)?.isCurrent != true) {
          bytes.fillRange(0, bytes.length, 0);
          return;
        }
        if (publicKey == null) {
          setState(() => _error = '私钥校验失败。请核对格式、口令及选填的公钥。已保存的凭据未更改。');
          return;
        }
      }
      _secret.clear();
      _passphrase.clear();
      _privateKey = null;
      Navigator.pop(context, (bytes: bytes, publicKey: publicKey));
    } on FormatException {
      setState(() => _error = useKey ? '请选择私钥，凭据总长上限为 64 KiB。' : '请输入 SSH 密码。');
    }
  }

  @override
  void dispose() {
    _privateKey = null;
    _secret.dispose();
    _publicKey.dispose();
    _passphrase.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final useKey = widget.profile.kind != CredentialKind.password;
    final retryKey = _privateKey != null && _error != null;
    return AlertDialog(
      title: const Text('录入或更换凭据'),
      scrollable: true,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            widget.profile.name,
            style: Theme.of(context).textTheme.titleMedium,
          ),
          Text(widget.profile.targetLabel, style: WorkspaceType.mono),
          const SizedBox(height: 12),
          if (useKey) ...[
            OutlinedButton.icon(
              onPressed: _busy ? null : () => _readPrivateKey(pickPrivateKey),
              icon: const WorkspaceIcon(WorkspaceGlyph.fileOpenOutlined),
              label: Text(
                _readingKey
                    ? '正在读取私钥'
                    : _privateKey == null
                    ? '选择私钥文件'
                    : '已读取私钥 · 重新选择',
              ),
            ),
            TextButton(
              onPressed: _busy ? null : _pastePrivateKey,
              child: const Text('从剪贴板读取私钥'),
            ),
            if (_busy)
              WorkspaceProgress(label: _readingKey ? '正在读取私钥' : '正在核对私钥')
            else if (_privateKey != null)
              WorkspaceStatus(
                retryKey ? '尚未保存，仍使用上次读入的私钥' : '已读取，保存前将核对私钥',
                tone: retryKey ? WorkspaceTone.warning : WorkspaceTone.info,
                icon: WorkspaceGlyph.fileOpenOutlined,
              ),
            const SizedBox(height: WorkspaceSpace.md),
            _field(_publicKey, '公钥（可选，.pub 单行）', 6000, readOnly: _busy),
          ],
          if (!useKey)
            Semantics(
              identifier: 'credential-password',
              child: TextField(
                controller: _secret,
                maxLength: 4096,
                maxLines: 1,
                obscureText: true,
                autocorrect: false,
                enableSuggestions: false,
                enableIMEPersonalizedLearning: false,
                decoration: const InputDecoration(labelText: 'SSH 密码'),
              ),
            ),
          if (useKey)
            TextField(
              controller: _passphrase,
              readOnly: _busy,
              maxLength: 4096,
              maxLines: 1,
              obscureText: true,
              autocorrect: false,
              enableSuggestions: false,
              enableIMEPersonalizedLearning: false,
              decoration: const InputDecoration(labelText: 'OpenSSH 私钥口令（如有）'),
            ),
          if (useKey)
            Text(
              widget.profile.kind == CredentialKind.ed25519
                  ? '当前配置仅接受 OpenSSH Ed25519 私钥。'
                  : '支持 OpenSSH Ed25519、RSA、ECDSA 和未加密的 RSA / EC PEM。公钥可从私钥推导。',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          const SizedBox(height: 8),
          const Text('保存时需要系统锁屏授权。连接时，只有核对主机身份后才会使用凭据。'),
          if (_error != null) _failure(_error!),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: _busy ? null : _save,
          child: Text(
            _checkingKey
                ? '正在核对私钥'
                : retryKey
                ? '核对并保存上次读入的私钥'
                : '加密保存',
          ),
        ),
      ],
    );
  }
}

class _TrustDialog extends StatefulWidget {
  const _TrustDialog({required this.challenge});
  final TrustChallenge challenge;

  @override
  State<_TrustDialog> createState() => _TrustDialogState();
}

class _TrustDialogState extends State<_TrustDialog> {
  final _key = TextEditingController();
  bool _confirmed = false;

  @override
  void dispose() {
    _key.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final old = widget.challenge.previous;
    return AlertDialog(
      title: Text(old == null ? '核对主机身份' : '主机公钥已变更 · 连接已阻止'),
      scrollable: true,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          WorkspaceNotice(
            icon: WorkspaceGlyph.gppMaybeOutlined,
            tone: old == null ? WorkspaceTone.warning : WorkspaceTone.error,
            message: old == null ? '尚未信任此端点' : '请先确认换钥原因，警惕冒充服务器',
            description: endpointLabel(widget.challenge.endpoint),
          ),
          const SizedBox(height: WorkspaceSpace.lg),
          _FieldGroup('本次握手 · ${widget.challenge.algorithm}'),
          SelectableText(
            widget.challenge.fingerprint,
            style: WorkspaceType.mono,
          ),
          if (old != null) ...[
            const SizedBox(height: WorkspaceSpace.md),
            const _FieldGroup('已保存的指纹'),
            SelectableText(old.key.fingerprint, style: WorkspaceType.mono),
          ],
          const SizedBox(height: 12),
          const Text('通过云控制台、管理员或其他独立渠道取得该服务器的主机公钥，再粘贴 OpenSSH 公钥单行。'),
          const SizedBox(height: 12),
          _field(
            _key,
            '独立取得的主机公钥',
            10000,
            identifier: 'host-public-key',
            onChanged: (_) {
              if (_confirmed) setState(() => _confirmed = false);
            },
          ),
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            value: _confirmed,
            title: const Text('我已通过独立渠道核对该端点'),
            onChanged: (value) => setState(() => _confirmed = value ?? false),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        FilledButton(
          style: old == null ? null : destructiveStyle(context),
          onPressed: !_confirmed
              ? null
              : () => Navigator.pop(context, _key.text),
          child: Text(old == null ? '保存信任' : '替换信任'),
        ),
      ],
    );
  }
}

Widget _field(
  TextEditingController controller,
  String label,
  int max, {
  TextInputType? keyboard,
  String? identifier,
  bool readOnly = false,
  ValueChanged<String>? onChanged,
}) => Padding(
  padding: const EdgeInsets.only(bottom: 12),
  child: Semantics(
    identifier: identifier,
    child: TextField(
      controller: controller,
      readOnly: readOnly,
      onChanged: onChanged,
      maxLength: max,
      keyboardType: keyboard,
      autocorrect: false,
      enableSuggestions: false,
      enableIMEPersonalizedLearning: false,
      decoration: InputDecoration(labelText: label, counterText: ''),
    ),
  ),
);

Widget _failure(String text) => Padding(
  padding: const EdgeInsets.only(top: WorkspaceSpace.md),
  child: WorkspaceNotice(
    attention: true,
    icon: WorkspaceGlyph.errorOutline,
    message: text,
  ),
);

class _FieldGroup extends StatelessWidget {
  const _FieldGroup(this.title);

  final String title;

  @override
  Widget build(BuildContext context) => Align(
    alignment: AlignmentDirectional.centerStart,
    child: Padding(
      padding: const EdgeInsets.only(bottom: WorkspaceSpace.sm),
      child: Semantics(
        header: true,
        child: Text(title, style: Theme.of(context).textTheme.titleSmall),
      ),
    ),
  );
}
