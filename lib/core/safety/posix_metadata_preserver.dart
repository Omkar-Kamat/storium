import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

typedef _MallocNative = Pointer<Uint8> Function(IntPtr size);
typedef _MallocDart = Pointer<Uint8> Function(int size);
typedef _FreeNative = Void Function(Pointer<Uint8> ptr);
typedef _FreeDart = void Function(Pointer<Uint8> ptr);
typedef _ChmodNative = Int32 Function(Pointer<Uint8> path, Uint32 mode);
typedef _ChmodDart = int Function(Pointer<Uint8> path, int mode);
typedef _UtimensatNative = Int32 Function(
  Int32 dirfd,
  Pointer<Uint8> path,
  Pointer<Int64> times,
  Int32 flags,
);
typedef _UtimensatDart = int Function(
  int dirfd,
  Pointer<Uint8> path,
  Pointer<Int64> times,
  int flags,
);

/// Captured POSIX file metadata used to preserve permissions and timestamps
/// across cross-filesystem copies (SAF-05).
class PreservedFileMetadata {
  /// Creates a [PreservedFileMetadata].
  const PreservedFileMetadata({
    required this.mode,
    required this.accessedAt,
    required this.modifiedAt,
  });

  /// POSIX permission bits (`st_mode & 0x0FFF`).
  final int mode;

  /// Last access timestamp.
  final DateTime accessedAt;

  /// Last modification timestamp.
  final DateTime modifiedAt;
}

/// Preserves supported POSIX permissions and timestamps (`chmod` / `utimensat`)
/// when copying files across filesystems (SAF-05).
class PosixMetadataPreserver {
  /// Creates a [PosixMetadataPreserver].
  PosixMetadataPreserver() {
    if (Platform.isLinux) {
      try {
        final libc = DynamicLibrary.open('libc.so.6');
        _malloc = libc.lookupFunction<_MallocNative, _MallocDart>('malloc');
        _free = libc.lookupFunction<_FreeNative, _FreeDart>('free');
        if (libc.providesSymbol('chmod')) {
          _chmod = libc.lookupFunction<_ChmodNative, _ChmodDart>('chmod');
        }
        if (libc.providesSymbol('utimensat')) {
          _utimensat =
              libc.lookupFunction<_UtimensatNative, _UtimensatDart>('utimensat');
        }
      } catch (_) {
        // Best-effort fallback when libc symbols are unavailable.
      }
    }
  }

  static const int _atFdcwd = -100;
  static const int _atSymlinkNofollow = 0x100;

  _MallocDart? _malloc;
  _FreeDart? _free;
  _ChmodDart? _chmod;
  _UtimensatDart? _utimensat;

  /// Captures permissions and timestamps from [sourcePath], or returns `null`
  /// if [sourcePath] cannot be stat'd.
  Future<PreservedFileMetadata?> capture(String sourcePath) async {
    try {
      final stat = await FileStat.stat(sourcePath);
      if (stat.type == FileSystemEntityType.notFound) {
        return null;
      }
      return PreservedFileMetadata(
        mode: stat.mode & 0x0FFF,
        accessedAt: stat.accessed,
        modifiedAt: stat.modified,
      );
    } on FileSystemException {
      return null;
    }
  }

  /// Applies [metadata] to [destinationPath] on a best-effort basis.
  Future<void> apply(
    String destinationPath,
    PreservedFileMetadata? metadata,
  ) async {
    if (metadata == null) {
      return;
    }

    final mallocFn = _malloc;
    final freeFn = _free;
    if (mallocFn != null && freeFn != null) {
      final pathBytes = utf8.encode(destinationPath);
      final pathBuf = mallocFn(pathBytes.length + 1);
      final timesBuf = mallocFn(32).cast<Int64>();
      try {
        final nativeList = pathBuf.asTypedList(pathBytes.length + 1);
        nativeList.setRange(0, pathBytes.length, pathBytes);
        nativeList[pathBytes.length] = 0;

        if (_chmod != null) {
          _chmod!(pathBuf, metadata.mode);
        }

        if (_utimensat != null) {
          final atimeUs = metadata.accessedAt.toUtc().microsecondsSinceEpoch;
          final mtimeUs = metadata.modifiedAt.toUtc().microsecondsSinceEpoch;
          timesBuf[0] = atimeUs ~/ 1000000;
          timesBuf[1] = (atimeUs % 1000000) * 1000;
          timesBuf[2] = mtimeUs ~/ 1000000;
          timesBuf[3] = (mtimeUs % 1000000) * 1000;
          _utimensat!(
            _atFdcwd,
            pathBuf,
            timesBuf,
            _atSymlinkNofollow,
          );
        }
        return;
      } finally {
        freeFn(pathBuf);
        freeFn(timesBuf.cast<Uint8>());
      }
    }

    // Fallback when FFI is unavailable: preserve modification time via dart:io.
    try {
      await File(destinationPath).setLastModified(metadata.modifiedAt);
    } on FileSystemException {
      // Best-effort metadata preservation.
    }
  }
}
