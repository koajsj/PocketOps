import 'package:material_ui/material_ui.dart';

import '../profiles/profile_store.dart';
import 'workspace_components.dart';
import 'workspace_icon.dart';

enum ProfileAction { edit, credential, remove }

/// Keep filter edits local to the directory, including while a PTY is open.
class ServerDirectory extends StatefulWidget {
  const ServerDirectory({
    super.key,
    required this.scroll,
    required this.header,
    required this.profiles,
    required this.selected,
    required this.locked,
    required this.select,
    required this.onAction,
    required this.add,
    required this.importProfiles,
    required this.exportProfiles,
  });

  final ScrollController scroll;
  final Widget header;
  final List<Profile>? profiles;
  final Profile? selected;
  final bool locked;
  final ValueChanged<Profile> select;
  final void Function(Profile, ProfileAction) onAction;
  final VoidCallback add;
  final VoidCallback importProfiles;
  final VoidCallback exportProfiles;

  @override
  State<ServerDirectory> createState() => _ServerDirectoryState();
}

class _ServerDirectoryState extends State<ServerDirectory> {
  final _search = TextEditingController();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final profiles = widget.profiles;
    final query = _search.text.trim().toLowerCase();
    final groups = <String, List<Profile>>{};
    for (final profile in profiles ?? const <Profile>[]) {
      if (query.isNotEmpty &&
          !profile.name.toLowerCase().contains(query) &&
          !profile.group.toLowerCase().contains(query) &&
          !profile.targetLabel.toLowerCase().contains(query)) {
        continue;
      }
      (groups[profile.group] ??= []).add(profile);
    }
    final grouped = groups.keys.any((group) => group.isNotEmpty);
    final rows = groups.values.expand((profiles) => profiles).toList();
    final theme = Theme.of(context);
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 840),
        child: CustomScrollView(
          controller: widget.scroll,
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          slivers: [
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
              sliver: SliverToBoxAdapter(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    widget.header,
                    if (profiles != null && profiles.isEmpty)
                      WorkspaceEmptyState(
                        icon: WorkspaceGlyph.dnsOutlined,
                        title: '添加第一台服务器',
                        description: '保存地址和账号后录入凭据。首次连接时，需独立核对主机公钥。',
                        action: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            FilledButton.icon(
                              onPressed: widget.locked ? null : widget.add,
                              icon: const WorkspaceIcon(WorkspaceGlyph.add),
                              label: const Text('添加服务器'),
                            ),
                            TextButton(
                              onPressed: widget.locked
                                  ? null
                                  : widget.importProfiles,
                              child: const Text('导入本地配置'),
                            ),
                          ],
                        ),
                      )
                    else if (profiles != null) ...[
                      WorkspaceHeading(
                        '服务器',
                        detail: query.isEmpty
                            ? '共 ${profiles.length} 台'
                            : '匹配 ${rows.length} / ${profiles.length} 台',
                        action: Wrap(
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            TextButton.icon(
                              onPressed: widget.locked ? null : widget.add,
                              icon: const WorkspaceIcon(WorkspaceGlyph.add),
                              label: const Text('添加服务器'),
                            ),
                            PopupMenuButton<bool>(
                              enabled: !widget.locked,
                              tooltip: '导入或导出配置',
                              icon: const WorkspaceIcon(
                                WorkspaceGlyph.moreHoriz,
                              ),
                              onSelected: (isExport) => isExport
                                  ? widget.exportProfiles()
                                  : widget.importProfiles(),
                              itemBuilder: (_) => const [
                                PopupMenuItem(
                                  value: false,
                                  child: Text('导入配置'),
                                ),
                                PopupMenuItem(value: true, child: Text('导出配置')),
                              ],
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: WorkspaceSpace.md),
                      WorkspaceSearch(
                        controller: _search,
                        label: '搜索名称、分组、地址或账号',
                        onChanged: (_) => setState(() {}),
                      ),
                      if (rows.isEmpty)
                        const WorkspaceEmptyState(
                          icon: WorkspaceGlyph.search,
                          title: '没有匹配的服务器',
                          description: '换个关键词，或清除搜索查看全部服务器。',
                        ),
                    ],
                  ],
                ),
              ),
            ),
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
              sliver: SliverList.builder(
                itemCount: rows.length,
                itemBuilder: (context, index) {
                  final profile = rows[index];
                  final group = profile.group;
                  final start = index == 0 || rows[index - 1].group != group;
                  final end =
                      index == rows.length - 1 ||
                      rows[index + 1].group != group;
                  final name = group.isEmpty ? '未分组' : group;
                  return Column(
                    key: ValueKey(profile.id),
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (grouped && start)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(4, 12, 4, 8),
                          child: Semantics(
                            header: true,
                            child: Text(
                              '$name · ${groups[group]!.length}',
                              style: theme.textTheme.titleSmall,
                            ),
                          ),
                        ),
                      _serverRow(profile, start, end),
                    ],
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _serverRow(Profile profile, bool start, bool end) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final selected = widget.selected == profile;
    const corner = Radius.circular(16);
    return Material(
      color: selected ? colors.secondaryContainer : colors.surfaceContainerLow,
      animationDuration: WorkspaceMotion.duration(
        context,
        WorkspaceMotion.fast,
      ),
      borderRadius: BorderRadius.vertical(
        top: start ? corner : Radius.zero,
        bottom: end ? corner : Radius.zero,
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          ListTile(
            selected: selected,
            selectedColor: colors.onSecondaryContainer,
            contentPadding: const EdgeInsets.only(left: 16, right: 4),
            title: Row(
              children: [
                Expanded(
                  child: Text(profile.name, style: theme.textTheme.titleMedium),
                ),
                if (selected)
                  Padding(
                    padding: const EdgeInsets.only(left: WorkspaceSpace.sm),
                    child: Text('已选', style: theme.textTheme.labelMedium),
                  ),
              ],
            ),
            subtitle: Text(
              profile.targetLabel,
              style: theme.textTheme.bodySmall?.merge(WorkspaceType.mono),
            ),
            onTap: widget.locked ? null : () => widget.select(profile),
            trailing: Semantics(
              identifier: 'profile-actions',
              child: PopupMenuButton<ProfileAction>(
                icon: const WorkspaceIcon(WorkspaceGlyph.moreVert),
                enabled: !widget.locked,
                tooltip: '${profile.name} 的本地配置操作',
                onSelected: (action) => widget.onAction(profile, action),
                itemBuilder: (_) => [
                  const PopupMenuItem(
                    value: ProfileAction.edit,
                    child: Text('编辑服务器'),
                  ),
                  const PopupMenuItem(
                    value: ProfileAction.credential,
                    child: Text('录入或更换凭据'),
                  ),
                  PopupMenuItem(
                    value: ProfileAction.remove,
                    child: Text(
                      '移除服务器和凭据',
                      style: TextStyle(color: colors.error),
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (!end) const Divider(indent: 16),
        ],
      ),
    );
  }
}
