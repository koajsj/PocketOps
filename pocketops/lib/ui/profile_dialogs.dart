import 'dart:async';
import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../profiles/profile_store.dart';
import '../ssh/workspace.dart';
import 'workspace_icon.dart';

Future<Profile?> editProfile(BuildContext context) => showDialog<Profile>(
  context: context,
  builder: (_) => const _NewProfileDialog(),
);

Future<({Uint8List bytes, String? publicKey})?> editCredential(
  BuildContext context,
  Profile profile,
) => showDialog(
  context: context,
  builder: (_) => _CredentialDialog(profile: profile),
);

Future<({String name, String group})?> renameProfile(
  BuildContext context,
  Profile profile,
) => showDialog(
  context: context,
  builder: (_) => _ProfileLabelDialog(profile: profile),
);

Future<String?> reviewHostKey(BuildContext context, TrustChallenge challenge) =>
    showDialog(
      context: context,
      builder: (_) => _TrustDialog(challenge: challenge),
    );

class _NewProfileDialog extends StatefulWidget {
  const _NewProfileDialog();

  @override
  State<_NewProfileDialog> createState() => _NewProfileDialogState();
}

class _NewProfileDialogState extends State<_NewProfileDialog> {
  final _name = TextEditingController();
  final _group = TextEditingController();
  final _host = TextEditingController();
  final _port = TextEditingController(text: '22');
  final _user = TextEditingController();
  CredentialKind _kind = CredentialKind.password;
  String? _error;

  void _save() {
    try {
      final profile = Profile.create(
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
    title: const Text('添加服务器'),
    scrollable: true,
    content: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        _field(_name, '名称', 100, identifier: 'profile-name'),
        _field(_group, '分组（可选）', 100),
        _field(_host, '主机名或 IP', 255, identifier: 'profile-host'),
        _field(
          _port,
          '端口',
          5,
          keyboard: TextInputType.number,
          identifier: 'profile-port',
        ),
        _field(_user, 'SSH 账号', 128, identifier: 'profile-account'),
        DropdownButtonFormField<CredentialKind>(
          icon: const WorkspaceIcon(WorkspaceGlyph.arrowDropDown),
          initialValue: _kind,
          isExpanded: true,
          decoration: const InputDecoration(labelText: '认证方式'),
          items: const [
            DropdownMenuItem(value: CredentialKind.password, child: Text('密码')),
            DropdownMenuItem(
              value: CredentialKind.ed25519,
              child: Text('Ed25519 私钥'),
            ),
            DropdownMenuItem(
              value: CredentialKind.privateKey,
              child: Text('OpenSSH 通用私钥'),
            ),
          ],
          onChanged: (value) => setState(() => _kind = value!),
        ),
        if (_error != null) _failure(context, _error!),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('取消'),
      ),
      FilledButton(onPressed: _save, child: const Text('添加')),
    ],
  );
}

class _ProfileLabelDialog extends StatefulWidget {
  const _ProfileLabelDialog({required this.profile});
  final Profile profile;

  @override
  State<_ProfileLabelDialog> createState() => _ProfileLabelDialogState();
}

class _ProfileLabelDialogState extends State<_ProfileLabelDialog> {
  late final _name = TextEditingController(text: widget.profile.name);
  late final _group = TextEditingController(text: widget.profile.group);

  @override
  void dispose() {
    _name.dispose();
    _group.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('编辑服务器名称与分组'),
    scrollable: true,
    content: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        _field(_name, '名称', 100),
        _field(_group, '分组（可选）', 100),
        Text(widget.profile.targetLabel),
        const Text('更改端点、账号或认证方式时，请添加新配置并重新录入凭据。'),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('取消'),
      ),
      FilledButton(
        onPressed: () =>
            Navigator.pop(context, (name: _name.text, group: _group.text)),
        child: const Text('保存'),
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
  bool _readingClipboard = false;

  Future<void> _pastePrivateKey() async {
    setState(() {
      _readingClipboard = true;
      _privateKey = null;
      _error = null;
    });
    String? text;
    try {
      final clipboard = await Clipboard.getData(Clipboard.kTextPlain)
          .timeout(const Duration(seconds: 3));
      text = clipboard?.text;
    } on PlatformException {
      if (mounted) setState(() => _error = '暂时无法读取剪贴板，请重试。');
      return;
    } on TimeoutException {
      if (mounted) setState(() => _error = '读取剪贴板超时，请重试。');
      return;
    } finally {
      if (mounted) setState(() => _readingClipboard = false);
    }
    if (!mounted) return;
    final pem = text == null || text.length > 65536
        ? null
        : text.replaceAll('\r\n', '\n').trim();
    final valid =
        pem != null &&
        pem.startsWith('-----BEGIN OPENSSH PRIVATE KEY-----\n') &&
        pem.endsWith('\n-----END OPENSSH PRIVATE KEY-----');
    setState(() {
      _privateKey = valid ? pem : null;
      _error = valid ? null : '剪贴板中没有完整的 OpenSSH 私钥。请保留原始换行。';
    });
  }

  void _save() {
    final useKey = widget.profile.kind != CredentialKind.password;
    final text = useKey ? _privateKey ?? '' : _secret.text;
    try {
      final key = useKey ? PublicKeyIdentity.parse(_publicKey.text) : null;
      if (text.isEmpty ||
          (useKey &&
              ((widget.profile.kind == CredentialKind.ed25519 &&
                      key?.algorithm != 'ssh-ed25519') ||
                  !text.startsWith('-----BEGIN OPENSSH PRIVATE KEY-----')))) {
        throw const FormatException();
      }
      final stored = useKey
          ? jsonEncode({'privateKey': text, 'passphrase': _passphrase.text})
          : text;
      final bytes = const Utf8Encoder().convert(stored);
      if (bytes.length > 65536 || utf8.decode(bytes) != stored) {
        bytes.fillRange(0, bytes.length, 0);
        throw const FormatException();
      }
      _secret.clear();
      _passphrase.clear();
      _privateKey = null;
      final normalizedKey = key == null ? null : '${key.algorithm} ${key.blob}';
      Navigator.pop(context, (bytes: bytes, publicKey: normalizedKey));
    } on FormatException {
      setState(() => _error = '请检查凭据长度和格式。私钥需要 OpenSSH 格式及对应公钥。');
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
    return AlertDialog(
      title: const Text('录入或更换凭据'),
      scrollable: true,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(widget.profile.targetLabel),
          const SizedBox(height: 12),
          if (useKey) _field(_publicKey, '对应公钥（.pub 单行）', 6000),
          if (useKey)
            OutlinedButton.icon(
              onPressed: _readingClipboard ? null : _pastePrivateKey,
              icon: const WorkspaceIcon(WorkspaceGlyph.paste),
              label: Text(
                _readingClipboard
                    ? '正在读取剪贴板'
                    : _privateKey == null
                    ? '从剪贴板读取私钥'
                    : '已读取私钥 · 重新粘贴',
              ),
            ),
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
              maxLength: 4096,
              maxLines: 1,
              obscureText: true,
              autocorrect: false,
              enableSuggestions: false,
              enableIMEPersonalizedLearning: false,
              decoration: const InputDecoration(labelText: '私钥口令（如有）'),
            ),
          if (useKey)
            const Text(
              '支持 OpenSSH Ed25519、RSA 和 ECDSA。私钥与口令一起加密保存。解析与公私钥检查在主机校验成功后进行。',
            ),
          const SizedBox(height: 8),
          const Text('保存时需要系统锁屏授权。'),
          if (_error != null) _failure(context, _error!),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: _readingClipboard ? null : _save,
          child: const Text('加密保存'),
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
          Text(endpointLabel(widget.challenge.endpoint)),
          const SizedBox(height: 8),
          SelectableText(
            '${widget.challenge.algorithm}\n${widget.challenge.fingerprint}',
          ),
          if (old != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: SelectableText('已保存的指纹\n${old.key.fingerprint}'),
            ),
          const SizedBox(height: 12),
          const Text('通过云控制台、管理员或其他独立渠道取得该服务器的主机公钥，再粘贴 OpenSSH 公钥单行。'),
          const SizedBox(height: 12),
          _field(_key, '独立取得的主机公钥', 10000, identifier: 'host-public-key'),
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
}) => Padding(
  padding: const EdgeInsets.only(bottom: 12),
  child: Semantics(
    identifier: identifier,
    child: TextField(
      controller: controller,
      maxLength: max,
      keyboardType: keyboard,
      autocorrect: false,
      enableSuggestions: false,
      enableIMEPersonalizedLearning: false,
      decoration: InputDecoration(labelText: label, counterText: ''),
    ),
  ),
);

Widget _failure(BuildContext context, String text) => Semantics(
  liveRegion: true,
  child: Text(
    text,
    style: TextStyle(color: Theme.of(context).colorScheme.error),
  ),
);
