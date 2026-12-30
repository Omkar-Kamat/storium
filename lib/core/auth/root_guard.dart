import 'dart:ffi';
import 'dart:io';

typedef _GetEuidNative = Uint32 Function();
typedef _GetEuidDart = int Function();

/// Returns `true` if the current process is running with effective UID 0 (`root`).
///
/// Used to enforce AUTH-06: the unprivileged Flutter app must never run as root.
bool isRunningAsRoot({
  int Function()? effectiveUidProvider,
  Map<String, String>? environment,
}) {
  if (effectiveUidProvider != null) {
    return effectiveUidProvider() == 0;
  }
  try {
    final libc = DynamicLibrary.open('libc.so.6');
    final geteuid =
        libc.lookupFunction<_GetEuidNative, _GetEuidDart>('geteuid');
    return geteuid() == 0;
  } catch (_) {
    final env = environment ?? Platform.environment;
    return env['EUID'] == '0' || env['UID'] == '0';
  }
}
