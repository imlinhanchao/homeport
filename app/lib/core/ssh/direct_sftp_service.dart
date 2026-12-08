import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:dartssh2/dartssh2.dart';
import 'direct_ssh_pool.dart';

class DirectSftpService {
  static const int maxEditableFileSize = 2 * 1024 * 1024;
  final DirectSshPool pool;

  DirectSftpService(this.pool);

  String _normalizePath(String p) {
    final norm = p.replaceAll(r'\', '/').trim();
    return norm.isEmpty ? '.' : norm;
  }

  String _joinPath(String dir, String name) {
    final d = _normalizePath(dir);
    final n = _normalizePath(name).replaceFirst(RegExp(r'^/+'), '');
    if (d == '.') return n;
    if (d.endsWith('/') || d.endsWith(':')) return '$d$n';
    return '$d/$n';
  }

  bool _isProtectedRoot(String p) {
    final norm = p.replaceAll(r'\', '/').trim();
    if (norm.isEmpty || norm == '/' || norm == '.') return true;
    final trimmed = norm.replaceFirst(RegExp(r'^/+'), '').replaceFirst(RegExp(r'/+$'), '');
    return RegExp(r'^[A-Za-z]:$').hasMatch(trimmed);
  }

  Future<T> _withSftp<T>(
    String serverId,
    Future<T> Function(SftpClient sftp) fn,
  ) async {
    SSHClient client = await pool.getClient(serverId);
    SftpClient sftp;
    try {
      sftp = await client.sftp();
    } catch (_) {
      pool.invalidate(serverId);
      client = await pool.getClient(serverId);
      sftp = await client.sftp();
    }
    try {
      return await fn(sftp);
    } finally {
      sftp.close();
    }
  }

  Future<Map<String, dynamic>> list(String serverId, String path) async {
    final target = _normalizePath(path);
    return _withSftp(serverId, (sftp) async {
      String resolved;
      try {
        resolved = _normalizePath(await sftp.absolute(target));
      } catch (_) {
        resolved = target;
      }
      final rawEntries = await sftp.listdir(resolved);
      final entries = <Map<String, dynamic>>[];
      for (final item in rawEntries) {
        if (item.filename == '.' || item.filename == '..') continue;
        final permVal = (item.attr.mode?.value ?? 0) & 0x1FF;
        final modeOctal = '0${permVal.toRadixString(8).padLeft(3, '0')}';
        entries.add({
          'name': item.filename,
          'path': _joinPath(resolved, item.filename),
          'size': item.attr.size ?? 0,
          'mode': modeOctal,
          'mode_octal': modeOctal,
          'is_dir': item.attr.isDirectory,
          'mod_time': item.attr.modifyTime ?? 0,
        });
      }
      entries.sort((a, b) {
        final ad = a['is_dir'] == true ? 0 : 1;
        final bd = b['is_dir'] == true ? 0 : 1;
        if (ad != bd) return ad.compareTo(bd);
        return (a['name'] as String)
            .toLowerCase()
            .compareTo((b['name'] as String).toLowerCase());
      });
      return {'path': resolved, 'entries': entries};
    });
  }

  Future<Map<String, dynamic>> readText(String serverId, String path) async {
    final target = _normalizePath(path);
    return _withSftp(serverId, (sftp) async {
      final stat = await sftp.stat(target);
      final size = stat.size ?? 0;
      if (size > maxEditableFileSize) {
        throw StateError('文件过大 (${(size / (1024 * 1024)).toStringAsFixed(1)}MB)，仅支持编辑 <= 2MB 的文本文件');
      }
      final file = await sftp.open(target, mode: SftpFileOpenMode.read);
      try {
        final bytes = await file.readBytes();
        return {
          'path': target,
          'size': bytes.length,
          'content': utf8.decode(bytes, allowMalformed: true),
        };
      } finally {
        await file.close();
      }
    });
  }

  Future<void> writeText(String serverId, String path, String content) async {
    final target = _normalizePath(path);
    await _withSftp(serverId, (sftp) async {
      final file = await sftp.open(
        target,
        mode: SftpFileOpenMode.write |
            SftpFileOpenMode.create |
            SftpFileOpenMode.truncate,
      );
      try {
        await file.writeBytes(Uint8List.fromList(utf8.encode(content)));
      } finally {
        await file.close();
      }
    });
  }

  Future<void> mkdir(String serverId, String path) async {
    final target = _normalizePath(path);
    await _withSftp(serverId, (sftp) => sftp.mkdir(target));
  }

  Future<void> rename(String serverId, String oldPath, String newPath) async {
    await _withSftp(
      serverId,
      (sftp) => sftp.rename(_normalizePath(oldPath), _normalizePath(newPath)),
    );
  }

  Future<void> chmod(String serverId, String path, String modeOctal) async {
    final cleaned = modeOctal.trim().replaceFirst(RegExp(r'^0+'), '');
    final parsed = int.tryParse(cleaned.isEmpty ? '0' : cleaned, radix: 8);
    if (parsed == null) {
      throw FormatException('无效的八进制权限: $modeOctal');
    }
    await _withSftp(serverId, (sftp) async {
      final target = _normalizePath(path);
      final cur = await sftp.stat(target);
      final typeBits = (cur.mode?.value ?? 0) & ~0xFFF;
      await sftp.setStat(
        target,
        SftpFileAttrs(mode: SftpFileMode.value(typeBits | (parsed & 0xFFF))),
      );
    });
  }

  Future<void> remove(String serverId, String path) async {
    final target = _normalizePath(path);
    if (_isProtectedRoot(target)) {
      throw ArgumentError('禁止删除根目录或无效路径: $path');
    }
    await _withSftp(serverId, (sftp) async {
      final stat = await sftp.stat(target);
      if (stat.isDirectory) {
        await _removeDirRecursive(sftp, target);
      } else {
        await sftp.remove(target);
      }
    });
  }

  Future<void> _removeDirRecursive(SftpClient sftp, String dirPath) async {
    final entries = await sftp.listdir(dirPath);
    for (final item in entries) {
      if (item.filename == '.' || item.filename == '..') continue;
      final child = _joinPath(dirPath, item.filename);
      if (item.attr.isDirectory) {
        await _removeDirRecursive(sftp, child);
      } else {
        await sftp.remove(child);
      }
    }
    await sftp.rmdir(dirPath);
  }

  Future<int> uploadFile(String serverId, String remoteDir, File localFile) async {
    final bytes = await localFile.readAsBytes();
    final name = localFile.uri.pathSegments
        .where((e) => e.isNotEmpty)
        .lastOrNull ??
        localFile.path.split(RegExp(r'[/\\]')).last;
    return uploadBytes(serverId, remoteDir, name, bytes);
  }

  Future<int> uploadBytes(
    String serverId,
    String remoteDir,
    String fileName,
    Uint8List bytes,
  ) async {
    final remotePath = _joinPath(remoteDir, fileName);
    await _withSftp(serverId, (sftp) async {
      final remote = await sftp.open(
        remotePath,
        mode: SftpFileOpenMode.write |
            SftpFileOpenMode.create |
            SftpFileOpenMode.truncate,
      );
      try {
        await remote.writeBytes(bytes);
      } finally {
        await remote.close();
      }
    });
    return bytes.length;
  }

  Future<Uint8List> downloadBytes(
    String serverId,
    String remotePath,
  ) async {
    final target = _normalizePath(remotePath);
    return _withSftp(serverId, (sftp) async {
      final remote = await sftp.open(target, mode: SftpFileOpenMode.read);
      try {
        return await remote.readBytes();
      } finally {
        await remote.close();
      }
    });
  }

  Future<int> downloadFile(
    String serverId,
    String remotePath,
    File localFile,
  ) async {
    final target = _normalizePath(remotePath);
    return _withSftp(serverId, (sftp) async {
      final remote = await sftp.open(target, mode: SftpFileOpenMode.read);
      final sink = localFile.openWrite();
      try {
        return await remote.downloadTo(sink);
      } finally {
        await sink.flush();
        await sink.close();
        await remote.close();
      }
    });
  }
}
