import 'package:material_ui/material_ui.dart';

import '../profiles/profile_store.dart';
import '../ssh/workspace.dart' as ssh;
import 'workspace_components.dart';
import 'workspace_icon.dart';

/// Render the actual route in authentication order. A configured hop does
/// not imply the server key is trusted or the account is authenticated.
class ConnectionPath extends StatelessWidget {
  const ConnectionPath({
    super.key,
    required this.target,
    required this.jumps,
    required this.state,
    required this.label,
    required this.activeHop,
    required this.lastConnected,
    required this.locked,
    required this.connect,
    required this.terminal,
    required this.addJump,
    required this.moveJump,
  });

  final Profile target;
  final List<Profile> jumps;
  final ssh.ConnectionState state;
  final String label;
  final int? activeHop;
  final DateTime? lastConnected;
  final bool locked;
  final VoidCallback connect;
  final VoidCallback terminal;
  final VoidCallback addJump;
  final void Function(int, String) moveJump;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final (tone, icon) = switch (state) {
      ssh.ConnectionState.idle => (
        WorkspaceTone.neutral,
        WorkspaceGlyph.linkOff,
      ),
      ssh.ConnectionState.connected => (
        WorkspaceTone.success,
        WorkspaceGlyph.link,
      ),
      ssh.ConnectionState.trustRequired => (
        WorkspaceTone.warning,
        WorkspaceGlyph.gppMaybeOutlined,
      ),
      ssh.ConnectionState.failed => (
        WorkspaceTone.error,
        WorkspaceGlyph.errorOutline,
      ),
      _ => (WorkspaceTone.info, WorkspaceGlyph.altRoute),
    };
    return WorkspacePanel(
      child: Padding(
        padding: WorkspaceSpace.page,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              runSpacing: WorkspaceSpace.sm,
              spacing: WorkspaceSpace.md,
              children: [
                Text(
                  jumps.isEmpty ? 'SSH 直连' : 'SSH · ${jumps.length} 台跳板',
                  style: theme.textTheme.labelMedium,
                ),
                WorkspaceStatus(label, tone: tone, icon: icon),
              ],
            ),
            if (activeHop case final number?) ...[
              const SizedBox(height: WorkspaceSpace.sm),
              WorkspaceProgress(label: '正在连接第 $number / ${jumps.length + 1} 跳'),
            ],
            const SizedBox(height: WorkspaceSpace.md),
            for (final (index, hop) in jumps.indexed)
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text('第 ${index + 1} 跳 · ${hop.name}'),
                subtitle: Text(hop.targetLabel, style: WorkspaceType.mono),
                trailing: PopupMenuButton<String>(
                  icon: const WorkspaceIcon(WorkspaceGlyph.moreVert),
                  enabled: !locked,
                  tooltip: '调整第 ${index + 1} 跳',
                  onSelected: (action) => moveJump(index, action),
                  itemBuilder: (_) => [
                    if (index > 0)
                      const PopupMenuItem(value: 'up', child: Text('移到上一跳')),
                    if (index + 1 < jumps.length)
                      const PopupMenuItem(value: 'down', child: Text('移到下一跳')),
                    const PopupMenuItem(value: 'remove', child: Text('移除跳板')),
                  ],
                ),
              ),
            if (jumps.isNotEmpty) const Divider(height: 24),
            Semantics(
              header: true,
              child: Text(target.name, style: theme.textTheme.headlineSmall),
            ),
            const SizedBox(height: WorkspaceSpace.xs),
            SelectableText(target.targetLabel, style: WorkspaceType.mono),
            const SizedBox(height: WorkspaceSpace.xs),
            Text(
              switch (target.kind) {
                CredentialKind.password => '密码认证',
                CredentialKind.ed25519 => 'Ed25519 私钥认证',
                CredentialKind.privateKey => 'SSH 私钥认证',
              },
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            if (lastConnected case final time?) ...[
              const SizedBox(height: WorkspaceSpace.xs),
              Text(
                '${state == ssh.ConnectionState.connected ? '连接于' : '上次连接'}'
                ' · ${time.toString().split('.').first}',
                style: theme.textTheme.bodySmall,
              ),
            ],
            if (activeHop == null) ...[
              const SizedBox(height: WorkspaceSpace.lg),
              Wrap(
                spacing: WorkspaceSpace.sm,
                runSpacing: WorkspaceSpace.sm,
                children: [
                  if (state == ssh.ConnectionState.connected)
                    FilledButton.icon(
                      onPressed: terminal,
                      icon: const WorkspaceIcon(WorkspaceGlyph.terminal),
                      label: const Text('打开终端'),
                    )
                  else ...[
                    if (state != ssh.ConnectionState.trustRequired)
                      FilledButton.icon(
                        onPressed: locked ? null : connect,
                        icon: const WorkspaceIcon(WorkspaceGlyph.link),
                        label: Text(
                          state == ssh.ConnectionState.failed ? '重新连接' : '连接',
                        ),
                      ),
                    if (jumps.length < 4)
                      OutlinedButton(
                        onPressed: locked ? null : addJump,
                        child: const Text('追加跳板'),
                      ),
                  ],
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}
