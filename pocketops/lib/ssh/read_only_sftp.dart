part of 'workspace.dart';

/// The candidate's SFTP capability exposes only directory and read operations.
/// The write-capable protocol client and handles stay inside the workspace.
class ReadOnlySftpChannel {
  ReadOnlySftpChannel._(this._client);
  final SftpClient _client;

  Future<String> absolute(String path) => _client.absolute(path);
  Stream<List<SftpName>> readdir(String path) => _client.readdir(path);
  Future<SftpFileAttrs> stat(String path) =>
      _client.stat(path, followLink: false);

  Future<SftpReadHandle> openRead(String path) async =>
      SftpReadHandle._(await _client.open(path, mode: SftpFileOpenMode.read));
}

class SftpReadHandle {
  SftpReadHandle._(this._file);
  final SftpFile _file;

  Future<SftpFileAttrs> stat() => _file.stat();
  Stream<Uint8List> read(int length) =>
      _file.read(length: length, chunkSize: 32 * 1024, maxPendingRequests: 1);
  Future<void> close() => _file.close();
}
