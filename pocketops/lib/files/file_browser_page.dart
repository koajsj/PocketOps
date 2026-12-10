import 'dart:async';

import 'package:dartssh2/dartssh2.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../ssh/workspace.dart';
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

class FileBrowserPage extends StatefulWidget {
  const FileBrowserPage({
    super.key,
    required this.connection,
    required this.onDirectoryState,
    required this.onDownloadState,
  });
  final VerifiedConnection connection;
  final ValueChanged<FileViewState> onDirectoryState;
  final ValueChanged<FileViewState> onDownloadState;

  @override
  State<FileBrowserPage> createState() => _FileBrowserPageState();
}

class _FileBrowserPageState extends State<FileBrowserPage> {
  late final ReadOnlyFiles files;
  DirectoryResult? directory;
  String? message;
  (FileEntry, String)? preview;
  String currentPath = '.';
  bool busy = false;
  bool showHidden = true;
  FileSort sort = FileSort.name;
  int operation = 0;
  int copied = 0;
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
        busy = false;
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
    super.dispose();
  }

  Future<void> _load(String path) async {
    if (busy) return;
    final id = ++operation;
    widget.onDirectoryState(FileViewState.loading);
    setState(() {
      busy = true;
      message = null;
      total = 0;
      currentPath = path;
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
        directory = null;
        message = _error(error);
      });
    } finally {
      if (mounted && id == operation) setState(() => busy = false);
    }
  }

  Future<void> _preview(FileEntry entry) async {
    final result = directory;
    if (busy || result == null) return;
    final id = ++operation;
    setState(() {
      busy = true;
      message = null;
      total = 0;
    });
    try {
      final value = await files.preview(result.path, entry);
      if (mounted && id == operation) {
        setState(() => preview = (entry, value));
      }
    } catch (error) {
      if (mounted && id == operation) setState(() => message = _error(error));
    } finally {
      if (mounted && id == operation) setState(() => busy = false);
    }
  }

  Future<void> _download(FileEntry entry) async {
    if (busy || directory == null) return;
    final id = ++operation;
    widget.onDownloadState(FileViewState.choosing);
    setState(() {
      busy = true;
      message = null;
      copied = 0;
      total = entry.size ?? 0;
    });
    try {
      final status = await files.download(
        directory!.path,
        entry,
        (count, size) {
          if (mounted && id == operation) {
            widget.onDownloadState(FileViewState.transferring);
            setState(() {
              copied = count;
              total = size;
            });
          }
        },
        () {
          if (mounted && id == operation)
            widget.onDownloadState(FileViewState.publishing);
        },
      );
      if (!mounted || id != operation) return;
      widget.onDownloadState(switch (status) {
        'verified' => FileViewState.verified,
        'cancelled' => FileViewState.cancelled,
        'unknown' => FileViewState.unknown,
        _ => FileViewState.failed,
      });
      setState(
        () => message = switch (status) {
          'verified' => '下载完成，本地文件大小和 SHA-256 回读一致。',
          'cancelled' => '下载已取消。',
          'timeout' => '下载超时，目标目录未开始写入。',
          'permission' => '本机目录拒绝访问。',
          'unknown' => '发布结果未知，请检查目标目录是否有未完成的新文件。',
          _ => '下载失败，请检查连接、存储空间和目录权限。',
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
      if (mounted && id == operation) setState(() => busy = false);
    }
  }

  String _error(Object error) {
    if (error is FileOperationCancelled) return '操作已取消或连接已失效。';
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
    if (error is PlatformException && error.code == 'provider')
      return '请选择设备本地存储目录。';
    return '操作失败，请检查连接、路径和目录权限。';
  }

  void _cancel() {
    files.cancel();
    setState(() {
      // Keep the operation alive until native publication reports its outcome.
      message = '正在取消。';
    });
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
              onPressed: () => setState(() => preview = null),
              icon: const Icon(Icons.arrow_back),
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
    return Column(
      children: [
        Row(
          children: [
            Expanded(
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: result == null
                      ? const [Text('文件')]
                      : _breadcrumbs(result.path),
                ),
              ),
            ),
            IconButton(
              tooltip: '刷新目录',
              onPressed: busy || !widget.connection.isActive
                  ? null
                  : () => _load(currentPath),
              icon: const Icon(Icons.refresh),
            ),
            IconButton(
              tooltip: showHidden ? '隐藏隐藏文件' : '显示隐藏文件',
              onPressed: busy
                  ? null
                  : () => setState(() => showHidden = !showHidden),
              icon: Icon(showHidden ? Icons.visibility : Icons.visibility_off),
            ),
            PopupMenuButton<FileSort>(
              tooltip: '排序方式',
              enabled: !busy && result != null,
              initialValue: sort,
              onSelected: (value) => setState(() => sort = value),
              itemBuilder: (context) => const [
                PopupMenuItem(value: FileSort.name, child: Text('按名称')),
                PopupMenuItem(value: FileSort.size, child: Text('按大小')),
                PopupMenuItem(value: FileSort.modified, child: Text('按修改时间')),
              ],
            ),
          ],
        ),
        if (busy)
          Row(
            children: [
              const Padding(
                padding: EdgeInsets.all(12),
                child: SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              ),
              Expanded(
                child: Text(total > 0 ? '下载中 $copied / $total 字节' : '正在处理'),
              ),
              TextButton(onPressed: _cancel, child: const Text('取消')),
            ],
          ),
        if (message != null)
          Padding(
            padding: const EdgeInsets.all(12),
            child: Row(
              children: [
                Expanded(child: Text(message!)),
                if (!busy && widget.connection.isActive)
                  TextButton(
                    onPressed: () => _load(currentPath),
                    child: const Text('重试'),
                  ),
              ],
            ),
          ),
        if (result?.truncated == true)
          const Padding(
            padding: EdgeInsets.all(8),
            child: Text('目录仅显示前 1000 项，结果已截断。'),
          ),
        Expanded(
          child: result == null
              ? const Center(child: Text('选择目录后查看文件'))
              : visible.isEmpty
              ? Center(
                  child: Text(
                    !showHidden && result.entries.isNotEmpty
                        ? '没有可见文件，可显示隐藏文件。'
                        : '目录为空',
                  ),
                )
              : ListView.builder(
                  itemCount: visible.length,
                  itemBuilder: (context, index) {
                    final entry = visible[index];
                    final mode = entry.mode == null
                        ? '权限未知'
                        : '权限 ${(entry.mode! & 4095).toRadixString(8).padLeft(4, '0')}';
                    final time = entry.modified == null
                        ? '时间未知'
                        : DateTime.fromMillisecondsSinceEpoch(
                            entry.modified! * 1000,
                          ).toLocal().toString();
                    final allowed = entry.canRead(maxDownloadBytes);
                    final canPreview = entry.canRead(maxPreviewBytes);
                    final detail = entry.regularFile && !allowed
                        ? (entry.size != null && entry.size! > maxDownloadBytes
                              ? ' · 超过 32 MiB'
                              : ' · 缺少下载校验所需信息')
                        : '';
                    return ListTile(
                      leading: Icon(
                        entry.symlink
                            ? Icons.link
                            : entry.directory
                            ? Icons.folder_outlined
                            : Icons.insert_drive_file_outlined,
                      ),
                      title: Text(
                        entry.name,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      subtitle: Text(
                        '${entry.size ?? '大小未知'} · $mode · $time$detail',
                        maxLines: 2,
                      ),
                      onTap: !busy && entry.directory && !entry.symlink
                          ? () => _load(
                              ReadOnlyFiles.join(result.path, entry.name),
                            )
                          : !busy && canPreview
                          ? () => _preview(entry)
                          : null,
                      trailing: allowed
                          ? IconButton(
                              tooltip: '下载文件',
                              onPressed: busy ? null : () => _download(entry),
                              icon: const Icon(Icons.download_outlined),
                            )
                          : null,
                    );
                  },
                ),
        ),
      ],
    );
  }
}
