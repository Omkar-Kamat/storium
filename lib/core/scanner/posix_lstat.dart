import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'enumeration_models.dart';

typedef _MallocNative = Pointer<Uint8> Function(IntPtr size);
typedef _MallocDart = Pointer<Uint8> Function(int size);
typedef _FreeNative = Void Function(Pointer<Uint8> ptr);
typedef _FreeDart = void Function(Pointer<Uint8> ptr);
typedef _LstatNative = Int32 Function(Pointer<Uint8> path, Pointer<Uint8> buf);
typedef _LstatDart = int Function(Pointer<Uint8> path, Pointer<Uint8> buf);
typedef _LxstatNative = Int32 Function(
  Int32 ver,
  Pointer<Uint8> path,
  Pointer<Uint8> buf,
);
typedef _LxstatDart = int Function(
  int ver,
  Pointer<Uint8> path,
  Pointer<Uint8> buf,
);
typedef _ErrnoLocationNative = Pointer<Int32> Function();
typedef _ErrnoLocationDart = Pointer<Int32> Function();

/// Lightweight mutable or value result from a single POSIX `lstat` call.
class PosixStatResult {
  /// Creates a [PosixStatResult].
  const PosixStatResult({
    required this.kind,
    required this.deviceId,
    required this.inode,
    required this.linkCount,
    required this.permissions,
    required this.logicalSizeBytes,
    required this.allocatedSizeBytes,
    required this.modifiedAtMs,
    this.changedAtMs,
  });

  /// Filesystem entry kind from `st_mode & S_IFMT`.
  final EnumeratedEntryKind kind;

  /// `st_dev` device identifier (or `null` in fallback mode).
  final int? deviceId;

  /// `st_ino` inode identifier (or `null` in fallback mode).
  final int? inode;

  /// `st_nlink` hard-link count.
  final int linkCount;

  /// `st_mode & 0x0FFF` permission bits.
  final int permissions;

  /// `st_size` logical size in bytes.
  final int logicalSizeBytes;

  /// `st_blocks * 512` physical allocated size in bytes.
  final int allocatedSizeBytes;

  /// `st_mtim` modification time in UTC epoch milliseconds.
  final int modifiedAtMs;

  /// `st_ctim` status change time in UTC epoch milliseconds, if available.
  final int? changedAtMs;
}

/// Fast, reusable-buffer POSIX `lstat` reader for Linux x86_64 with a pure
/// `dart:io` fallback for other platforms/architectures (SCN-05, SCN-20).
///
/// Each worker isolate should create one [PosixLstat] instance and call
/// [dispose] in a `finally` block when finished.
class PosixLstat {
  PosixLstat._({
    required this._useFfi,
    _MallocDart? mallocFn,
    _FreeDart? freeFn,
    _LstatDart? lstatFn,
    _LxstatDart? lxstatFn,
    _ErrnoLocationDart? errnoFn,
  })  : _malloc = mallocFn,
        _free = freeFn,
        _lstat = lstatFn,
        _lxstat = lxstatFn,
        _errnoLocation = errnoFn {
    if (_useFfi) {
      _statBuf = _malloc!(_statStructSizeBytes);
      _pathCapacity = 4096;
      _pathBuf = _malloc(_pathCapacity);
    }
  }

  /// Creates a [PosixLstat] instance, using `dart:ffi` `lstat` on Linux x86_64
  /// when available.
  factory PosixLstat() {
    if (Platform.isLinux && _isX86_64()) {
      try {
        final libc = DynamicLibrary.open('libc.so.6');
        final mallocFn = libc.lookupFunction<_MallocNative, _MallocDart>(
          'malloc',
        );
        final freeFn = libc.lookupFunction<_FreeNative, _FreeDart>('free');
        _LstatDart? lstatFn;
        _LxstatDart? lxstatFn;
        if (libc.providesSymbol('lstat')) {
          lstatFn = libc.lookupFunction<_LstatNative, _LstatDart>('lstat');
        } else if (libc.providesSymbol('__lxstat')) {
          lxstatFn = libc.lookupFunction<_LxstatNative, _LxstatDart>('__lxstat');
        }
        _ErrnoLocationDart? errnoFn;
        if (libc.providesSymbol('__errno_location')) {
          errnoFn = libc
              .lookupFunction<_ErrnoLocationNative, _ErrnoLocationDart>(
            '__errno_location',
          );
        }
        if (lstatFn != null || lxstatFn != null) {
          return PosixLstat._(
            useFfi: true,
            mallocFn: mallocFn,
            freeFn: freeFn,
            lstatFn: lstatFn,
            lxstatFn: lxstatFn,
            errnoFn: errnoFn,
          );
        }
      } catch (_) {
        // Fall back to dart:io FileStat.
      }
    }
    return PosixLstat._(useFfi: false);
  }

  // Linux x86_64 `struct stat` layout (verified via sys/stat.h).
  static const int _statStructSizeBytes = 144;
  static const int _offDev = 0;
  static const int _offIno = 8;
  static const int _offNlink = 16;
  static const int _offMode = 24;
  static const int _offSize = 48;
  static const int _offBlocks = 64;
  static const int _offMtimeSec = 88;
  static const int _offMtimeNsec = 96;
  static const int _offCtimeSec = 104;
  static const int _offCtimeNsec = 112;

  static const int _sIfmt = 0xF000;
  static const int _sIfdir = 0x4000;
  static const int _sIfreg = 0x8000;
  static const int _sIflnk = 0xA000;

  final bool _useFfi;
  final _MallocDart? _malloc;
  final _FreeDart? _free;
  final _LstatDart? _lstat;
  final _LxstatDart? _lxstat;
  final _ErrnoLocationDart? _errnoLocation;

  Pointer<Uint8>? _statBuf;
  Pointer<Uint8>? _pathBuf;
  int _pathCapacity = 0;
  int _lastErrno = 0;

  /// Whether native `lstat` FFI is active.
  bool get isNativeActive => _useFfi;

  /// OS `errno` from the most recent failed [lstat] call.
  int get lastErrno => _lastErrno;

  static bool _isX86_64() {
    final ver = Platform.version.toLowerCase();
    return ver.contains('x64') || ver.contains('x86_64');
  }

  /// Performs `lstat` (never follows symlinks) on [path]. Returns `null` if the
  /// entry does not exist or cannot be statted (check [lastErrno]).
  PosixStatResult? lstat(String path) {
    if (!_useFfi) {
      return _lstatFallback(path);
    }
    _ensurePathBuffer(path);
    final rc = _lstat != null
        ? _lstat(_pathBuf!, _statBuf!)
        : _lxstat!(1, _pathBuf!, _statBuf!);
    if (rc != 0) {
      _lastErrno = _errnoLocation != null ? _errnoLocation().value : 0;
      return null;
    }
    _lastErrno = 0;

    final bytes = _statBuf!.asTypedList(_statStructSizeBytes);
    final bd = ByteData.sublistView(bytes);

    final mode = bd.getUint32(_offMode, Endian.host);
    final kind = _kindFromMode(mode);
    final dev = bd.getUint64(_offDev, Endian.host);
    final ino = bd.getUint64(_offIno, Endian.host);
    final nlink = bd.getUint64(_offNlink, Endian.host);
    final size = bd.getInt64(_offSize, Endian.host);
    final blocks = bd.getInt64(_offBlocks, Endian.host);
    final mtimeSec = bd.getInt64(_offMtimeSec, Endian.host);
    final mtimeNsec = bd.getInt64(_offMtimeNsec, Endian.host);
    final ctimeSec = bd.getInt64(_offCtimeSec, Endian.host);
    final ctimeNsec = bd.getInt64(_offCtimeNsec, Endian.host);

    return PosixStatResult(
      kind: kind,
      deviceId: dev,
      inode: ino,
      linkCount: nlink,
      permissions: mode & 0x0FFF,
      logicalSizeBytes: size < 0 ? 0 : size,
      allocatedSizeBytes: blocks < 0 ? 0 : blocks * 512,
      modifiedAtMs: mtimeSec * 1000 + (mtimeNsec ~/ 1000000),
      changedAtMs: ctimeSec * 1000 + (ctimeNsec ~/ 1000000),
    );
  }

  void _ensurePathBuffer(String path) {
    // Fast-path ASCII check to avoid allocating a Uint8List for common paths.
    final len = path.length;
    var isAscii = true;
    for (var i = 0; i < len; i++) {
      if (path.codeUnitAt(i) >= 0x80) {
        isAscii = false;
        break;
      }
    }

    if (isAscii) {
      final needed = len + 1;
      if (needed > _pathCapacity) {
        _free!(_pathBuf!);
        _pathCapacity = needed * 2;
        _pathBuf = _malloc!(_pathCapacity);
      }
      final buf = _pathBuf!.asTypedList(_pathCapacity);
      for (var i = 0; i < len; i++) {
        buf[i] = path.codeUnitAt(i);
      }
      buf[len] = 0;
      return;
    }

    final encoded = utf8.encode(path);
    final needed = encoded.length + 1;
    if (needed > _pathCapacity) {
      _free!(_pathBuf!);
      _pathCapacity = needed * 2;
      _pathBuf = _malloc!(_pathCapacity);
    }
    final buf = _pathBuf!.asTypedList(_pathCapacity);
    buf.setRange(0, encoded.length, encoded);
    buf[encoded.length] = 0;
  }

  static EnumeratedEntryKind _kindFromMode(int mode) {
    switch (mode & _sIfmt) {
      case _sIfreg:
        return EnumeratedEntryKind.file;
      case _sIfdir:
        return EnumeratedEntryKind.directory;
      case _sIflnk:
        return EnumeratedEntryKind.symlink;
      default:
        return EnumeratedEntryKind.other;
    }
  }

  PosixStatResult? _lstatFallback(String path) {
    try {
      final type = FileSystemEntity.typeSync(path, followLinks: false);
      if (type == FileSystemEntityType.notFound) {
        _lastErrno = 2;
        return null;
      }
      if (type == FileSystemEntityType.link) {
        _lastErrno = 0;
        return const PosixStatResult(
          kind: EnumeratedEntryKind.symlink,
          deviceId: null,
          inode: null,
          linkCount: 1,
          permissions: 0,
          logicalSizeBytes: 0,
          allocatedSizeBytes: 0,
          modifiedAtMs: 0,
        );
      }
      final stat = FileStat.statSync(path);
      final kind = switch (stat.type) {
        FileSystemEntityType.file => EnumeratedEntryKind.file,
        FileSystemEntityType.directory => EnumeratedEntryKind.directory,
        FileSystemEntityType.link => EnumeratedEntryKind.symlink,
        _ => EnumeratedEntryKind.other,
      };
      _lastErrno = 0;
      return PosixStatResult(
        kind: kind,
        deviceId: null,
        inode: null,
        linkCount: 1,
        permissions: stat.mode & 0x0FFF,
        logicalSizeBytes: stat.size,
        allocatedSizeBytes: stat.size,
        modifiedAtMs: stat.modified.toUtc().millisecondsSinceEpoch,
      );
    } on FileSystemException catch (e) {
      _lastErrno = e.osError?.errorCode ?? 0;
      return null;
    }
  }

  /// Releases native buffers allocated by this instance.
  void dispose() {
    if (_useFfi) {
      if (_statBuf != null) {
        _free!(_statBuf!);
        _statBuf = null;
      }
      if (_pathBuf != null) {
        _free!(_pathBuf!);
        _pathBuf = null;
      }
    }
  }
}
