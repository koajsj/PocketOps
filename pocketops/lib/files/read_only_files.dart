import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dartssh2/dartssh2.dart';
import 'package:flutter/services.dart';

import '../profiles/profile_store.dart';
import '../ssh/workspace.dart';

const _entryLimit = 1000;
const maxPreviewBytes = 128 * 1024;
const maxDownloadBytes = 32 * 1024 * 1024;
const _channel = MethodChannel('dev.pocketops.candidate/download');

class FileEntry {
  const FileEntry({
    required this.name,
    required this.directory,
    required this.regularFile,
    required this.symlink,
    required this.size,
    required this.modified,
    required this.mode,
  });

  final String name;
  final bool directory;
  final bool regularFile;
  final bool symlink;
  final int? size;
  final int? modified;
  final int? mode;

  bool canRead(int limit) =>
      regularFile &&
      !symlink &&
      modified != null &&
      size != null &&
      size! >= 0 &&
      size! <= limit;
}

class DirectoryResult {
  const DirectoryResult(this.path, this.entries, this.truncated);

  final String path;
  final List<FileEntry> entries;
  final bool truncated;
}

enum DownloadStatus {
  verified,
  cancelled,
  unknown,
  permission,
  failed,
  timeout,
}

typedef DownloadResult = ({DownloadStatus status, String? name});

class FileOperationCancelled implements Exception {}

class FileChannelBusy implements Exception {}

class FileSourceChanged implements Exception {}

class FilePreviewUnsupported implements Exception {}

/// A per-page adapter. The SFTP client stays inside this class.
class ReadOnlyFiles {
  ReadOnlyFiles(this._connection);

  final VerifiedConnection _connection;
  ChannelLease<ReadOnlySftpChannel>? _lease;
  bool _cancelled = false;
  bool _running = false;
  int _generation = 0;
  String? _downloadToken;

  void cancel() {
    _cancelled = true;
    _generation++;
    _lease?.close();
    _lease = null;
    final token = _downloadToken;
    _downloadToken = null;
    if (token != null)
      _channel.invokeMethod<void>('abort', {'token': token}).ignore();
  }

  void _check(int generation) {
    if (generation != _generation || _cancelled || !_connection.isActive)
      throw FileOperationCancelled();
  }

  Future<T> _withChannel<T>(
    Duration timeout,
    Future<T> Function(ReadOnlySftpChannel client, int generation) work,
  ) async {
    if (!_connection.isActive) throw FileOperationCancelled();
    if (_running || _connection.fileChannelInUse) throw FileChannelBusy();
    _running = true;
    _cancelled = false;
    final generation = ++_generation;
    ChannelLease<ReadOnlySftpChannel>? owned;
    try {
      final opening = _connection.openFiles();
      // A late channel must be closed even when the caller has timed out.
      opening.then((lease) {
        if (generation != _generation || _cancelled || !_connection.isActive)
          lease.close();
      }, onError: (Object _, StackTrace __) {});
      return await (() async {
        final lease = await opening;
        owned = lease;
        _check(generation);
        _lease = lease;
        return work(lease.value, generation);
      })().timeout(
        timeout,
        onTimeout: () {
          cancel();
          throw TimeoutException('文件操作超时');
        },
      );
    } on TimeoutException {
      rethrow;
    } catch (_) {
      // Closing the channel can make an in-flight request throw a protocol
      // error. Preserve the cancellation that caused it.
      _check(generation);
      rethrow;
    } finally {
      owned?.close();
      if (identical(_lease, owned)) _lease = null;
      _running = false;
    }
  }

  Future<DirectoryResult> list(String path) => _withChannel(
    const Duration(seconds: 25),
    (client, generation) async {
      if (path != '.') _validateAbsolute(path);
      final canonical = await client.absolute(path);
      _validateAbsolute(canonical);
      if ((path != '.' && canonical != path) ||
          !(await client.stat(canonical)).isDirectory) {
        throw FileSourceChanged();
      }
      _check(generation);
      final entries = <FileEntry>[];
      var truncated = false;
      var received = 0;
      await for (final batch in client.readdir(canonical)) {
        _check(generation);
        for (final item in batch) {
          if (++received > _entryLimit) {
            truncated = true;
            break;
          }
          if (!_validName(item.filename)) continue;
          final attrs = item.attr;
          entries.add(
            FileEntry(
              name: item.filename,
              directory: attrs.isDirectory,
              regularFile: attrs.isFile,
              symlink: attrs.isSymbolicLink,
              size: attrs.size,
              modified: attrs.modifyTime,
              mode: attrs.mode?.value,
            ),
          );
        }
        if (truncated) break;
      }
      // Cancelling a directory stream can deliver a normal EOF.
      _check(generation);
      return DirectoryResult(canonical, List.unmodifiable(entries), truncated);
    },
  );

  Future<String> preview(String directory, FileEntry entry) {
    if (!entry.canRead(maxPreviewBytes)) throw FilePreviewUnsupported();
    final target = join(directory, entry.name);
    return _withChannel(const Duration(seconds: 20), (
      client,
      generation,
    ) async {
      final bytes = BytesBuilder(copy: false);
      await _readVerified(
        client,
        generation,
        target,
        entry.size!,
        entry.modified!,
        (chunk) async {
          bytes.add(chunk);
        },
      );
      try {
        final value = utf8.decode(bytes.takeBytes());
        if (_unsafePreview.hasMatch(value)) {
          throw FilePreviewUnsupported();
        }
        return value;
      } on FormatException {
        throw FilePreviewUnsupported();
      }
    });
  }

  Future<DownloadResult> download(
    String directory,
    FileEntry entry,
    void Function(int current, int total) progress,
    void Function() beforePublish,
  ) async {
    if (!entry.canRead(maxDownloadBytes)) throw FileSourceChanged();
    if (!_connection.isActive) throw FileOperationCancelled();
    if (_running || _downloadToken != null || _connection.fileChannelInUse) {
      throw FileChannelBusy();
    }
    final size = entry.size!;
    final target = join(directory, entry.name);
    final pickerGeneration = ++_generation;
    _cancelled = false;
    final token = newId();
    _downloadToken = token;
    var publishing = false;
    try {
      final selected = await _channel.invokeMethod<bool>('choose', {
        'token': token,
      });
      if (selected != true ||
          pickerGeneration != _generation ||
          _cancelled ||
          !_connection.isActive) {
        return (status: DownloadStatus.cancelled, name: null);
      }
      progress(0, size);
      return await _withChannel(const Duration(seconds: 120), (
        client,
        generation,
      ) async {
        await _channel.invokeMethod<void>('start', {
          'token': token,
          'size': size,
        });
        _check(generation);
        var transferred = 0;
        await _readVerified(client, generation, target, size, entry.modified!, (
          chunk,
        ) async {
          await _channel.invokeMethod<void>('append', {
            'token': token,
            'bytes': chunk,
          });
          _check(generation);
          transferred += chunk.length;
          progress(transferred, size);
        });
        _check(generation);
        publishing = true;
        beforePublish();
        final result = await _channel.invokeMapMethod<String, String?>(
          'publish',
          {'token': token, 'name': entry.name},
        );
        publishing = false;
        final status = switch (result?['status']) {
          'verified' => DownloadStatus.verified,
          'cancelled' => DownloadStatus.cancelled,
          'permission' => DownloadStatus.permission,
          'failed' => DownloadStatus.failed,
          _ => DownloadStatus.unknown,
        };
        return (status: status, name: result?['name']);
      });
    } on TimeoutException {
      return (
        status: publishing ? DownloadStatus.unknown : DownloadStatus.timeout,
        name: null,
      );
    } on FileOperationCancelled {
      return (
        status: publishing ? DownloadStatus.unknown : DownloadStatus.cancelled,
        name: null,
      );
    } on PlatformException catch (failure) {
      if (publishing) return (status: DownloadStatus.unknown, name: null);
      if (failure.code == 'picker_timeout') {
        return (status: DownloadStatus.timeout, name: null);
      }
      if (failure.code == 'cancelled') {
        return (status: DownloadStatus.cancelled, name: null);
      }
      rethrow;
    } finally {
      if (_downloadToken == token) _downloadToken = null;
      // Native publication, if started, reports its own outcome. Cleanup must
      // preserve that outcome even if the activity has already been destroyed.
      _channel.invokeMethod<void>('abort', {'token': token}).ignore();
    }
  }

  Future<void> _readVerified(
    ReadOnlySftpChannel client,
    int generation,
    String path,
    int size,
    int modified,
    Future<void> Function(Uint8List chunk) consume,
  ) async {
    await _requireSource(client, path, size, modified);
    _check(generation);
    final file = await client.openRead(path);
    try {
      _matches(await file.stat(), size, modified);
      await _requireSource(client, path, size, modified);
      _check(generation);
      var received = 0;
      await for (final chunk in file.read(size)) {
        _check(generation);
        received += chunk.length;
        if (received > size) throw FileSourceChanged();
        await consume(chunk);
      }
      if (received != size) throw FileSourceChanged();
      _matches(await file.stat(), size, modified);
      await _requireSource(client, path, size, modified);
      _check(generation);
    } finally {
      // The enclosing lease is closed even when the handle close times out.
      await file.close().timeout(const Duration(seconds: 3), onTimeout: () {});
    }
    _check(generation);
  }

  static String join(String directory, String name) {
    return directory == '/' ? '/$name' : '$directory/$name';
  }

  static Future<void> _requireSource(
    ReadOnlySftpChannel client,
    String path,
    int size,
    int modified,
  ) async {
    _validateAbsolute(path);
    if (await client.absolute(path) != path) throw FileSourceChanged();
    _matches(await client.stat(path), size, modified);
  }

  static void _matches(SftpFileAttrs attrs, int size, int modified) {
    if (!attrs.isFile || attrs.size != size || attrs.modifyTime != modified) {
      throw FileSourceChanged();
    }
  }

  static void _validateAbsolute(String path) {
    if (!path.startsWith('/') ||
        path.length > 4096 ||
        path.contains('\uFFFD') ||
        _unsafeName.hasMatch(path) ||
        (path.length > 1 && path.endsWith('/')) ||
        (path != '/' &&
            (path.split('/').length > 65 ||
                path
                    .split('/')
                    .skip(1)
                    .any(
                      (part) => part.isEmpty || part == '.' || part == '..',
                    )))) {
      throw FileSourceChanged();
    }
  }

  static bool _validName(String name) =>
      name.isNotEmpty &&
      name.length <= 255 &&
      name != '.' &&
      name != '..' &&
      !name.contains('/') &&
      !name.contains('\uFFFD') &&
      !_unsafeName.hasMatch(name);
}

final _unsafeName = RegExp(
  r'[\x00-\x1f\x7f-\x9f\u061c\u200e\u200f\u2028-\u202e\u2066-\u2069]',
);

final _unsafePreview = RegExp(
  r'[\x00-\x08\x0b\x0c\x0e-\x1f\x7f-\x9f\u061c\u200e\u200f\u2028-\u202e\u2066-\u2069]',
);
