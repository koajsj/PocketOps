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
  publishing('发布中'),
  verified('已回读校验'),
  cancelled('已取消'),
  unknown('结果未知'),
  failed('失败');

  const FileViewState(this.label);
  final String label;
}

enum FileSort { name, size, modified }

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
  String? message;
  (FileEntry, String)? preview;
  String currentPath = '.';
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
        message = '连接已失效。若下载已开始发布，请检查目标目录是否有未完成的新文件。';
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

  Future<void> _load(String path) async {
    if (busy) return;
    if (scroll.hasClients) scroll.jumpTo(0);
    final id = ++operation;
    widget.onDirectoryState(FileViewState.loading);
    setState(() {
      activity = _FileActivity.listing;
      message = null;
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
        currentPath = result.path;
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
        message = _error(error);
      });
    } finally {
      if (mounted && id == operation) setState(() => activity = null);
    }
  }

  Future<void> _preview(FileEntry entry) async {
    final result = directory;
    if (busy || result == null) return;
    final id = ++operation;
    setState(() {
      activity = _FileActivity.previewing;
      failedPath = null;
      message = null;
      total = 0;
    });
    try {
      final value = await files.preview(result.path, entry);
      if (mounted && id == operation) {
        setState(() => preview = (entry, value));
        widget.onPreviewBackChanged(_closePreview);
      }
    } catch (error) {
      if (mounted && id == operation) setState(() => message = _error(error));
    } finally {
      if (mounted && id == operation) setState(() => activity = null);
    }
  }

  void _closePreview() {
    setState(() => preview = null);
    widget.onPreviewBackChanged(null);
  }

  Future<void> _download(FileEntry entry) async {
    if (busy || directory == null) return;
    if (scroll.hasClients) scroll.jumpTo(0);
    final id = ++operation;
    widget.onDownloadState(FileViewState.choosing);
    setState(() {
      activity = _FileActivity.choosing;
      failedPath = null;
      message = null;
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
      setState(
        () => message = switch (status) {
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
        },
      );
    } catch (error) {
      if (mounted && id == operation) {
        widget.onDownloadState(
          error is FileOperationCancelled
              ? FileViewState.cancelled
              : FileViewState.failed,
        );
        setState(() => message = _error(error));
      }
    } finally {
      if (mounted && id == operation) setState(() => activity = null);
    }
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
        TextButton(
          onPressed: busy ? null : () => _load(target),
          child: Text(part),
        ),
      );
    }
    return result;
  }

  @override
  Widget build(BuildContext context) {
    if (preview case (final entry, final contents)) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ListTile(
            title: Text(
              entry.name,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            subtitle: const Text('只读预览 · UTF-8'),
            leading: IconButton(
              tooltip: '返回目录',
              onPressed: _closePreview,
              icon: const WorkspaceIcon(WorkspaceGlyph.arrowBack),
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: contents.isEmpty
                  ? const Text('文件为空')
                  : SelectableText(
                      contents,
                      style: const TextStyle(fontFamily: 'monospace'),
                    ),
            ),
          ),
        ],
      );
    }
    final result = directory;
    final visible =
        result?.entries
            .where((entry) => showHidden || !entry.name.startsWith('.'))
            .toList() ??
        [];
    visible.sort((a, b) {
      if (a.directory != b.directory) return a.directory ? -1 : 1;
      final order = switch (sort) {
        FileSort.name => a.name.compareTo(b.name),
        FileSort.size => (b.size ?? -1).compareTo(a.size ?? -1),
        FileSort.modified => (b.modified ?? -1).compareTo(a.modified ?? -1),
      };
      return order != 0 ? order : a.name.compareTo(b.name);
    });
    return CustomScrollView(
      controller: scroll,
      slivers: [
        SliverToBoxAdapter(
          child: Column(
            children: [
              Row(
                children: [
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsetsDirectional.only(start: 16),
                      child: Semantics(
                        header: true,
                        child: Text(
                          result == null
                              ? '远端目录'
                              : result.path == '/'
                              ? '根目录'
                              : result.path.split('/').last,
                          style: Theme.of(context).textTheme.titleMedium,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: '刷新目录',
                    onPressed: busy || !widget.connection.isActive
                        ? null
                        : () => _load(currentPath),
                    icon: const WorkspaceIcon(WorkspaceGlyph.refresh),
                  ),
                  IconButton(
                    tooltip: showHidden ? '隐藏隐藏文件' : '显示隐藏文件',
                    onPressed: busy
                        ? null
                        : () => setState(() => showHidden = !showHidden),
                    icon: WorkspaceIcon(
                      showHidden
                          ? WorkspaceGlyph.visibility
                          : WorkspaceGlyph.visibilityOff,
                    ),
                  ),
                  PopupMenuButton<FileSort>(
                    icon: const WorkspaceIcon(WorkspaceGlyph.moreVert),
                    tooltip: '排序方式',
                    enabled: !busy && result != null,
                    initialValue: sort,
                    onSelected: (value) => setState(() => sort = value),
                    itemBuilder: (context) => const [
                      PopupMenuItem(value: FileSort.name, child: Text('按名称')),
                      PopupMenuItem(value: FileSort.size, child: Text('按大小')),
                      PopupMenuItem(
                        value: FileSort.modified,
                        child: Text('按修改时间'),
                      ),
                    ],
                  ),
                ],
              ),
              if (result != null)
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    reverse: true,
                    scrollDirection: Axis.horizontal,
                    child: Row(children: _breadcrumbs(result.path)),
                  ),
                ),
              const Divider(height: 1),
              if (activity case final current?) ...[
                if (current == _FileActivity.transferring && total > 0)
                  ValueListenableBuilder<int>(
                    valueListenable: copied,
                    builder: (context, count, _) => LinearProgressIndicator(
                      value: count / total,
                      semanticsLabel: current.label,
                    ),
                  )
                else
                  LinearProgressIndicator(semanticsLabel: current.label),
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 4,
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Semantics(
                              liveRegion: true,
                              child: Text(current.label),
                            ),
                            if (current == _FileActivity.transferring)
                              ValueListenableBuilder<int>(
                                valueListenable: copied,
                                builder: (context, count, _) => Text(
                                  '${_fileSize(count)} / ${_fileSize(total)}',
                                ),
                              ),
                          ],
                        ),
                      ),
                      TextButton(
                        onPressed: current == _FileActivity.cancelling
                            ? null
                            : _cancel,
                        child: const Text('取消'),
                      ),
                    ],
                  ),
                ),
              ],
              if (message case final text?)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                  child: WorkspaceNotice(
                    icon: WorkspaceGlyph.infoOutline,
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
              if (result?.truncated == true)
                const Padding(
                  padding: EdgeInsets.fromLTRB(16, 8, 16, 0),
                  child: WorkspaceNotice(
                    icon: WorkspaceGlyph.infoOutline,
                    message: '目录已截断',
                    description: '仅显示前 1,000 项。',
                  ),
                ),
            ],
          ),
        ),
        if (result != null && visible.isEmpty)
          SliverToBoxAdapter(
            child: WorkspaceEmptyState(
              icon: WorkspaceGlyph.folderOpen,
              title: !showHidden && result.entries.isNotEmpty
                  ? '没有可见文件'
                  : '目录为空',
              action: !showHidden && result.entries.isNotEmpty
                  ? TextButton(
                      onPressed: busy
                          ? null
                          : () => setState(() => showHidden = true),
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
              final mode = entry.mode == null
                  ? '权限未知'
                  : '权限 ${(entry.mode! & 4095).toRadixString(8).padLeft(4, '0')}';
              final time = entry.modified == null
                  ? '时间未知'
                  : DateTime.fromMillisecondsSinceEpoch(entry.modified! * 1000)
                        .toLocal()
                        .toString();
              final allowed = entry.canRead(maxDownloadBytes);
              final canPreview = entry.canRead(maxPreviewBytes);
              final detail = entry.regularFile && !allowed
                  ? (entry.size != null && entry.size! > maxDownloadBytes
                        ? ' · 超过 32 MiB'
                        : ' · 缺少下载校验所需信息')
                  : '';
              final hint = !busy && entry.directory && !entry.symlink
                  ? ' · 点按打开'
                  : !busy && canPreview
                  ? ' · 点按预览'
                  : '';
              return ListTile(
                leading: WorkspaceIcon(
                  entry.symlink
                      ? WorkspaceGlyph.link
                      : entry.directory
                      ? WorkspaceGlyph.folderOutlined
                      : WorkspaceGlyph.insertDriveFileOutlined,
                ),
                title: Text(
                  entry.name,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text(
                  '${entry.size == null ? '大小未知' : _fileSize(entry.size!)} · $mode\n$time$detail$hint',
                ),
                isThreeLine: true,
                onTap: !busy && entry.directory && !entry.symlink
                    ? () => _load(ReadOnlyFiles.join(result.path, entry.name))
                    : !busy && canPreview
                    ? () => _preview(entry)
                    : null,
                trailing: allowed
                    ? IconButton(
                        tooltip: '下载 ${entry.name}',
                        onPressed: busy ? null : () => _download(entry),
                        icon: const WorkspaceIcon(
                          WorkspaceGlyph.downloadOutlined,
                        ),
                      )
                    : null,
              );
            },
          ),
      ],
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
