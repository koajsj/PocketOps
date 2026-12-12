import 'package:material_ui/material_ui.dart';

import '../profiles/profile_store.dart';
import 'workspace_components.dart';
import 'workspace_icon.dart';

Future<T?> _profileSheet<T>(
  BuildContext context, {
  required String title,
  required Widget summary,
  required List<Profile> profiles,
  Set<Profile> conflicts = const {},
  WidgetBuilder? footer,
  T Function(Profile)? pick,
}) => showModalBottomSheet<T>(
  context: context,
  useSafeArea: true,
  isScrollControlled: true,
  sheetAnimationStyle: MediaQuery.disableAnimationsOf(context)
      ? AnimationStyle.noAnimation
      : const AnimationStyle(
          duration: WorkspaceMotion.panel,
          reverseDuration: WorkspaceMotion.control,
        ),
  builder: (context) => SafeArea(
    top: false,
    child: FractionallySizedBox(
      heightFactor: 0.88,
      child: Column(
        children: [
          Expanded(
            child: ListView.builder(
              padding: WorkspaceSpace.page,
              itemCount: profiles.length + 1,
              itemBuilder: (context, index) {
                if (index == 0) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      WorkspaceHeading(
                        title,
                        action: IconButton(
                          tooltip: '关闭',
                          onPressed: () => Navigator.pop(context),
                          icon: const WorkspaceIcon(WorkspaceGlyph.close),
                        ),
                      ),
                      const SizedBox(height: WorkspaceSpace.sm),
                      summary,
                      const SizedBox(height: WorkspaceSpace.md),
                    ],
                  );
                }
                final profile = profiles[index - 1];
                return ListTile(
                  key: ValueKey(profile.id),
                  contentPadding: EdgeInsets.zero,
                  title: Text(profile.name),
                  subtitle: Text(
                    profile.targetLabel,
                    style: WorkspaceType.mono,
                  ),
                  trailing: conflicts.contains(profile)
                      ? Text(
                          '重复',
                          style: TextStyle(
                            color: WorkspaceTone.error.color(context),
                          ),
                        )
                      : null,
                  onTap: pick == null
                      ? null
                      : () => Navigator.pop(context, pick(profile)),
                );
              },
            ),
          ),
          if (footer != null) ...[
            const Divider(),
            Padding(padding: WorkspaceSpace.page, child: footer(context)),
          ],
        ],
      ),
    ),
  ),
);

Future<Profile?> chooseJump(
  BuildContext context,
  Profile target,
  List<Profile> allowed,
  int number,
) => _profileSheet<Profile>(
  context,
  title: '选择第 $number 台跳板',
  summary: allowed.isEmpty
      ? const WorkspaceEmptyState(
          icon: WorkspaceGlyph.altRoute,
          title: '没有可用跳板',
          description: '请先添加地址和端口与当前路径不同的服务器。',
        )
      : Text('目标为 ${target.targetLabel}。每一跳都需要独立核对主机公钥。'),
  profiles: allowed,
  pick: (profile) => profile,
);

Future<bool?> previewProfiles(
  BuildContext context,
  List<Profile> profiles, {
  required String title,
  required String description,
  required String confirm,
  Set<Profile> conflicts = const {},
  bool tooMany = false,
}) {
  final blocked = tooMany || conflicts.isNotEmpty;
  return _profileSheet<bool>(
    context,
    title: '$title · ${profiles.length} 条',
    profiles: profiles,
    conflicts: conflicts,
    summary: WorkspaceNotice(
      icon: blocked ? WorkspaceGlyph.errorOutline : WorkspaceGlyph.infoOutline,
      tone: blocked ? WorkspaceTone.error : WorkspaceTone.warning,
      message: blocked
          ? [
              if (tooMany) '合并后会超过 200 条配置上限。',
              if (conflicts.isNotEmpty) '有 ${conflicts.length} 条重复端点和账号。',
            ].join()
          : description,
    ),
    footer: (context) => SizedBox(
      width: double.infinity,
      child: FilledButton(
        onPressed: blocked ? null : () => Navigator.pop(context, true),
        child: Text(confirm),
      ),
    ),
  );
}
