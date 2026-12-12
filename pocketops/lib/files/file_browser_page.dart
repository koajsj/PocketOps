import 'dart:async';

import 'package:dartssh2/dartssh2.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../ssh/workspace.dart';
import '../ui/workspace_components.dart';
import '../ui/workspace_icon.dart';
import 'read_only_files.dart';

enum FileViewState {
  idle('空闲'),
  loading('读取中'),
  ready('已加载'),
  truncated('已截断'),
  choosing('等待选择位置'),
  transferring('传输中'),
  publishing('保存并校验中'),
  verified('已回读校验'),
  cancelled('已取消'),
  unknown('结果未知'),
  failed('失败');

  const FileViewState(this.label);
  final String label;
}

enum FileSort {
  name('名称升序'),
  size('大小降序'),
  modified('最近修改');

  const FileSort(this.label);
  final String label;
}

enum _FileActivity {
  listing('正在读取目录'),
  previewing('正在读取预览'),
  choosing('等待选择本机目录'),
  transferring('正在传输'),
  publishing('正在保存并回读校验'),
  cancelling('正在取消');

  const _FileActivity(this.label);
  final String label;
}

class FileBrowserPage extends StatefulWidget {
  const FileBrowserPage({
    super.key,
    required this.connection,
    required this.onDirectoryState,
    required this.onDownloadState,
    required this.onPreviewBackChanged,
  });
  final VerifiedConnection connection;
  final ValueChanged<FileViewState> onDirectoryState;
  final ValueChanged<FileViewState> onDownloadState;
  final ValueChanged<VoidCallback?> onPreviewBackChanged;

  @override
  State<FileBrowserPage> createState() => _FileBrowserPageState();
}

class _FileBrowserPageState extends State<FileBrowserPage> {
  late final ReadOnlyFiles files;
  DirectoryResult? directory;
  (String, WorkspaceTone)? notice;
  List<FileEntry> visible = const [];
  (FileEntry, String, double)? preview;
  String? failedPath;
  _FileActivity? activity;
  bool get busy => activity != null;
  bool showHidden = true;
  FileSort sort = FileSort.name;
  int operation = 0;
  final copied = ValueNotifier<int>(0);
  final scroll = ScrollController();
  int total = 0;

  @override
  void initState() {
    super.initState();
    files = ReadOnlyFiles(widget.connection);
    widget.connection.closed.then((_) {
      if (!mounted) return;
      files.cancel();
      setState(() {
        operation++;
        activity = null;
        directory = null;
        preview = null;
        visible = const [];
        notice = ('连接已失效。若下载已开始保存，请检查目标目录。', WorkspaceTone.warning);
      });
    });
    _load('.');
  }

  @override
  void dispose() {
    files.cancel();
    copied.dispose();
    scroll.dispose();
    super.dispose();
  }

  // Only rebuild the projection when its inputs change, never per chunk.
  void _project() {
    visible = directory!.entries
        .where((entry) => showHidden || !entry.name.startsWith('.'))
        .toList();
    visible.sort((a, b) {
      if (a.directory != b.directory) return a.directory ? -1 : 1;
      final order = switch (sort) {
        FileSort.name => a.name.compareTo(b.name),
        FileSort.size => (b.size ?? -1).compareTo(a.size ?? -1),
        FileSort.modified => (b.modified ?? -1).compareTo(a.modified ?? -1),
      };
      return order != 0 ? order : a.name.compareTo(b.name);
    });
  }

  void _toggleHidden() {
    if (directory == null) return;
    setState(() {
      showHidden = !showHidden;
      _project();
    });
  }

  Future<void> _load(String path) async {
    if (busy) return;
    if (scroll.hasClients) scroll.jumpTo(0);
    final id = ++operation;
    widget.onDirectoryState(FileViewState.loading);
    setState(() {
      activity = _FileActivity.listing;
      notice = null;
      total = 0;
      failedPath = null;
      preview = null;
    });
    try {
      final result = await files.list(path);
      if (!mounted || id != operation) return;
      widget.onDirectoryState(
        result.truncated ? FileViewState.truncated : FileViewState.ready,
      );
      setState(() {
        directory = result;
        _project();
      });
    } catch (error) {
      if (!mounted || id != operation) return;
      widget.onDirectoryState(
        error is FileOperationCancelled
            ? FileViewState.cancelled
            : FileViewState.failed,
      );
      setState(() {
        failedPath = path;
        notice = _failure(error);
      });
    } finally {
      if (mounted && id == operation) setState(() => activity = null);
    }
  }

  Future<void> _preview(FileEntry entry) async {
    final result = directory;
    if (busy || result == null) return;
    final offset = scroll.offset;
    scroll.jumpTo(0);
    final id = ++operation;
    setState(() {
      activity = _FileActivity.previewing;
      failedPath = null;
      notice = null;
      total = 0;
    });
    try {
      final value = await files.preview(result.path, entry);
      if (mounted && id == operation) {
        setState(() => preview = (entry, value, offset));
        widget.onPreviewBackChanged(_closePreview);
      }
    } catch (error) {
      if (mounted && id == operation) setState(() => notice = _failure(error));
    } finally {
      if (mounted && id == operation) setState(() => activity = null);
    }
  }

  void _closePreview() {
    final offset = preview?.$3;
    if (offset == null) return;
    final id = operation;
    setState(() => preview = null);
    widget.onPreviewBackChanged(null);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || operation != id || !scroll.hasClients) return;
      final extent = scroll.position.maxScrollExtent;
      scroll.jumpTo(offset.clamp(0.0, extent).toDouble());
    });
  }

  Future<void> _download(FileEntry entry) async {
    if (busy || directory == null) return;
    if (scroll.hasClients) scroll.jumpTo(0);
    final id = ++operation;
    widget.onDownloadState(FileViewState.choosing);
    setState(() {
      activity = _FileActivity.choosing;
      failedPath = null;
      notice = null;
      copied.value = 0;
      total = entry.size ?? 0;
    });
    try {
      final result = await files.download(
        directory!.path,
        entry,
        (count, size) {
          if (!mounted ||
              id != operation ||
              activity == _FileActivity.cancelling)
            return;
          if (activity != _FileActivity.transferring) {
            widget.onDownloadState(FileViewState.transferring);
            setState(() {
              activity = _FileActivity.transferring;
              total = size;
            });
          }
          copied.value = count;
        },
        () {
          if (!mounted || id != operation) return;
          widget.onDownloadState(FileViewState.publishing);
          if (activity != _FileActivity.cancelling) {
            setState(() => activity = _FileActivity.publishing);
          }
        },
      );
      if (!mounted || id != operation) return;
      final (status: status, name: name) = result;
      widget.onDownloadState(switch (status) {
        DownloadStatus.verified => FileViewState.verified,
        DownloadStatus.cancelled => FileViewState.cancelled,
        DownloadStatus.unknown => FileViewState.unknown,
        _ => FileViewState.failed,
      });
      setState(() {
        final text = switch (status) {
          DownloadStatus.verified =>
            '已保存${name == null ? '' : '「$name」'}，本地大小和 SHA-256 回读一致。',
          DownloadStatus.cancelled => '下载已取消。',
          DownloadStatus.timeout => '下载超时，目标目录未开始写入。',
          DownloadStatus.permission => '本机目录拒绝访问。',
          DownloadStatus.unknown =>
            name == null
                ? '保存结果未知，请检查目标目录是否有未完成的新文件。'
                : '保存结果未知，请检查目标目录中的「$name」。',
          DownloadStatus.failed => '下载失败，请检查存储空间和目录权限。',
        };
        final tone = switch (status) {
          DownloadStatus.verified => WorkspaceTone.success,
          DownloadStatus.cancelled => WorkspaceTone.neutral,
          DownloadStatus.unknown => WorkspaceTone.warning,
          _ => WorkspaceTone.error,
        };
        notice = (text, tone);
      });
    } catch (error) {
      if (mounted && id == operation) {
        widget.onDownloadState(
          error is FileOperationCancelled
              ? FileViewState.cancelled
              : FileViewState.failed,
        );
        setState(() => notice = _failure(error));
      }
    } finally {
      if (mounted && id == operation) setState(() => activity = null);
    }
  }

  (String, WorkspaceTone) _failure(Object error) {
    final cancelled =
        error is FileOperationCancelled ||
        error is PlatformException && error.code == 'cancelled';
    final tone = cancelled ? WorkspaceTone.neutral : WorkspaceTone.error;
    return (_error(error), tone);
  }

  String _error(Object error) {
    if (error is FileOperationCancelled) return '操作已取消或连接已失效。';
    if (error is FileChannelBusy) return '上一次文件通道仍在关闭，请稍后重试。';
    if (error is FilePreviewUnsupported) return '仅可预览 128 KiB 以内的 UTF-8 文本。';
    if (error is FileSourceChanged) return '文件发生变化或类型无法确认，请刷新目录。';
    if (error is TimeoutException) return '操作超时，请重试。';
    if (error is SftpStatusError &&
        error.code == SftpStatusCode.permissionDenied) {
      return '服务器拒绝访问，请核对权限。';
    }
    if (error is PlatformException && error.code == 'permission')
      return '本机目录拒绝访问。';
    if (error is PlatformException && error.code == 'cancelled')
      return '下载已取消。';
    if (error is PlatformException && error.code == 'space')
      return '本机暂存空间不足。请释放空间后重试。';
    if (error is PlatformException && error.code == 'busy')
      return '上一次本机下载或文件选择仍在结束，请稍后重试。';
    if (error is PlatformException && error.code == 'provider')
      return '请选择设备本地存储目录。';
    return '操作失败，请检查连接、路径和目录权限。';
  }

  void _cancel() {
    files.cancel();
    // Keep the operation alive until native publication reports its outcome.
    setState(() => activity = _FileActivity.cancelling);
  }

  List<Widget> _breadcrumbs(String path) {
    final parts = path == '/' ? <String>[] : path.substring(1).split('/');
    final result = <Widget>[
      TextButton(
        onPressed: busy ? null : () => _load('/'),
        child: const Text('根目录'),
      ),
    ];
    var parent = '';
    for (final part in parts) {
      parent += '/$part';
      final target = parent;
      result.add(const Text('/'));
      result.add(
        target == path
            ? Semantics(
                header: true,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Text(part, style: WorkspaceType.mono),
                ),
              )
            : TextButton(
                onPressed: busy ? null : () => _load(target),
                child: Text(part, style: WorkspaceType.mono),
              ),
      );
    }
    return result;
  }

  Widget _header(DirectoryResult result) {
    final path = result.path;
    final hidden = result.entries.length - visible.length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 8, 0),
          child: WorkspaceHeading(
            path == '/' ? '根目录' : '远端目录',
            detail: [
              '显示 ${visible.length} 项',
              if (hidden > 0) '已隐藏 $hidden 项',
              sort.label,
            ].join(' · '),
            action: Wrap(
              children: [
                IconButton(
                  tooltip: '刷新目录',
                  onPressed: busy ? null : () => _load(path),
                  icon: const WorkspaceIcon(WorkspaceGlyph.refresh),
                ),
                Semantics(
                  toggled: showHidden,
                  child: IconButton(
                    tooltip: showHidden ? '不显示隐藏文件' : '显示隐藏文件',
                    onPressed: busy ? null : _toggleHidden,
                    icon: WorkspaceIcon(
                      showHidden
                          ? WorkspaceGlyph.visibility
                          : WorkspaceGlyph.visibilityOff,
                    ),
                  ),
                ),
                PopupMenuButton<FileSort>(
                  icon: const WorkspaceIcon(WorkspaceGlyph.moreVert),
                  tooltip: '排序方式',
                  enabled: !busy,
                  initialValue: sort,
                  onSelected: (value) {
                    if (directory != result || value == sort) return;
                    setState(() {
                      sort = value;
                      _project();
                    });
                  },
                  itemBuilder: (context) => [
                    for (final option in FileSort.values)
                      PopupMenuItem(value: option, child: Text(option.label)),
                  ],
                ),
              ],
            ),
          ),
        ),
        if (path != '/')
          WorkspaceReveal(
            key: ObjectKey(result),
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              reverse: true,
              scrollDirection: Axis.horizontal,
              child: Row(children: _breadcrumbs(path)),
            ),
          ),
        const Divider(height: 1),
      ],
    );
  }

  Widget _progress(_FileActivity current) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
    child: Row(
      children: [
        Expanded(
          child: current == _FileActivity.transferring && total > 0
              ? ValueListenableBuilder<int>(
                  valueListenable: copied,
                  builder: (context, count, _) => WorkspaceProgress(
                    label:
                        '${current.label} · ${_fileSize(count)} / '
                        '${_fileSize(total)}',
                    value: count / total,
                  ),
                )
              : WorkspaceProgress(label: current.label),
        ),
        const SizedBox(width: WorkspaceSpace.sm),
        TextButton(
          onPressed: current == _FileActivity.cancelling ? null : _cancel,
          child: const Text('取消'),
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    if (preview case (final entry, final contents, _)) {
      return ListView(
        primary: false,
        children: [
          ListTile(
            title: Text(entry.name),
            subtitle: Text('只读预览 · UTF-8 · ${_fileSize(entry.size!)}'),
            leading: IconButton(
              tooltip: '返回目录',
              onPressed: _closePreview,
              icon: const WorkspaceIcon(WorkspaceGlyph.arrowBack),
            ),
          ),
          const Divider(height: 1),
          if (contents.isEmpty)
            const WorkspaceEmptyState(
              icon: WorkspaceGlyph.descriptionOutlined,
              title: '文件为空',
            )
          else
            Padding(
              padding: WorkspaceSpace.page,
              child: SelectableText(contents, style: WorkspaceType.mono),
            ),
        ],
      );
    }
    final result = directory;
    return CustomScrollView(
      controller: scroll,
      slivers: [
        SliverToBoxAdapter(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (activity case final current?) _progress(current),
              if (notice case (final text, final tone))
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                  child: WorkspaceReveal(
                    key: ValueKey(operation),
                    child: WorkspaceNotice(
                      tone: tone,
                      icon: tone.icon,
                      message: text,
                      description: failedPath != null && result != null
                          ? '以下为上次打开的目录。'
                          : null,
                      action:
                          failedPath != null &&
                              !busy &&
                              widget.connection.isActive
                          ? TextButton(
                              onPressed: () => _load(failedPath!),
                              child: const Text('重新读取目录'),
                            )
                          : null,
                    ),
                  ),
                ),
              if (result != null) _header(result),
              if (result?.truncated == true)
                const Padding(
                  padding: EdgeInsets.fromLTRB(16, 8, 16, 0),
                  child: WorkspaceNotice(
                    tone: WorkspaceTone.warning,
                    icon: WorkspaceGlyph.warningAmberRounded,
                    message: '目录已截断',
                    description: '最多读取前 1,000 条记录，排序和筛选仅针对已加载的条目。',
                  ),
                ),
            ],
          ),
        ),
        if (result != null && visible.isEmpty)
          SliverToBoxAdapter(
            child: WorkspaceEmptyState(
              icon: WorkspaceGlyph.folderOpen,
              title: result.truncated || result.entries.isNotEmpty
                  ? '已加载的条目中没有可见文件'
                  : '目录为空',
              action: !showHidden && result.entries.isNotEmpty
                  ? TextButton(
                      onPressed: busy ? null : _toggleHidden,
                      child: const Text('显示隐藏文件'),
                    )
                  : null,
            ),
          ),
        if (result != null && visible.isNotEmpty)
          SliverList.builder(
            itemCount: visible.length,
            itemBuilder: (context, index) {
              final entry = visible[index];
              return _FileRow(
                key: ObjectKey(entry),
                entry: entry,
                busy: busy,
                open: () => _load(ReadOnlyFiles.join(result.path, entry.name)),
                preview: () => _preview(entry),
                download: () => _download(entry),
              );
            },
          ),
      ],
    );
  }
}

class _FileRow extends StatelessWidget {
  const _FileRow({
    super.key,
    required this.entry,
    required this.busy,
    required this.open,
    required this.preview,
    required this.download,
  });

  final FileEntry entry;
  final bool busy;
  final VoidCallback open;
  final VoidCallback preview;
  final VoidCallback download;

  @override
  Widget build(BuildContext context) {
    final folder = entry.directory && !entry.symlink;
    final canPreview = entry.canRead(maxPreviewBytes);
    final canDownload = entry.canRead(maxDownloadBytes);
    final type = switch (entry) {
      _ when entry.symlink => '符号链接 · 不跟随',
      _ when folder => '目录',
      _ when !entry.regularFile => '不支持的文件类型',
      _ when canPreview => '点按预览',
      _ when canDownload => '可下载',
      _ when (entry.size ?? 0) > maxDownloadBytes => '超过 32 MiB',
      _ => '缺少校验信息',
    };
    final mode = entry.mode;
    final modified = entry.modified;
    final time = modified == null
        ? '时间未知'
        : DateTime.fromMillisecondsSinceEpoch(modified * 1000)
              .toString()
              .split('.')
              .first;
    final info = [
      type,
      if (entry.size case final size? when size >= 0) _fileSize(size),
      mode == null
          ? '权限未知'
          : '权限 ${(mode & 4095).toRadixString(8).padLeft(4, '0')}',
    ];
    final theme = Theme.of(context);
    return ListTile(
      leading: WorkspaceIcon(
        entry.symlink
            ? WorkspaceGlyph.link
            : folder
            ? WorkspaceGlyph.folder
            : canPreview
            ? WorkspaceGlyph.descriptionOutlined
            : WorkspaceGlyph.insertDriveFileOutlined,
        color: folder ? theme.colorScheme.primary : null,
      ),
      title: Text(entry.name),
      subtitle: Text(
        '${info.join(' · ')}\n$time',
        style: theme.textTheme.bodySmall,
      ),
      isThreeLine: true,
      onTap: busy
          ? null
          : folder
          ? open
          : canPreview
          ? preview
          : null,
      trailing: canDownload
          ? IconButton(
              tooltip: '下载 ${entry.name}',
              onPressed: busy ? null : download,
              icon: const WorkspaceIcon(WorkspaceGlyph.downloadOutlined),
            )
          : null,
    );
  }
}

String _fileSize(int bytes) {
  if (bytes >= 1024 * 1024) {
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MiB';
  }
  if (bytes >= 1024) return '${(bytes / 1024).toStringAsFixed(1)} KiB';
  return '$bytes B';
}
