import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// D-Bus error returned by a remote service or bus daemon.
class DbusRemoteException implements Exception {
  /// Creates a [DbusRemoteException].
  const DbusRemoteException(this.errorName, this.message);

  /// D-Bus error name (e.g. `org.freedesktop.DBus.Error.ServiceUnknown`).
  final String errorName;

  /// Human-readable error message.
  final String message;

  @override
  String toString() => 'DbusRemoteException($errorName: $message)';
}

/// Decoded D-Bus message frame.
class DbusMessage {
  /// Creates a [DbusMessage].
  const DbusMessage({
    required this.type,
    required this.serial,
    required this.replySerial,
    required this.path,
    required this.interfaceName,
    required this.member,
    required this.errorName,
    required this.signature,
    required this.body,
  });

  /// D-Bus message type (`1`=call, `2`=return, `3`=error, `4`=signal).
  final int type;

  /// Message serial.
  final int serial;

  /// Reply serial for `METHOD_RETURN` and `ERROR`.
  final int? replySerial;

  /// Object path header field.
  final String? path;

  /// Interface header field.
  final String? interfaceName;

  /// Member name header field.
  final String? member;

  /// Error name header field.
  final String? errorName;

  /// Body signature string.
  final String signature;

  /// Decoded body values.
  final List<Object?> body;
}

/// Typed D-Bus value wrapper for wire encoding.
sealed class DbusArg {
  const DbusArg();
}

/// D-Bus `s` (UTF-8 string).
final class DbusString extends DbusArg {
  const DbusString(this.value);
  final String value;
}

/// D-Bus `u` (uint32).
final class DbusUint32 extends DbusArg {
  const DbusUint32(this.value);
  final int value;
}

/// D-Bus `b` (boolean).
final class DbusBoolean extends DbusArg {
  const DbusBoolean(this.value);
  final bool value;
}

/// D-Bus `as` (array of strings).
final class DbusStringArray extends DbusArg {
  const DbusStringArray(this.values);
  final List<String> values;
}

/// Minimal pure-Dart little-endian D-Bus wire codec.
abstract final class DbusWireCodec {
  static const int messageTypeMethodCall = 1;
  static const int messageTypeMethodReturn = 2;
  static const int messageTypeError = 3;
  static const int messageTypeSignal = 4;

  static const int _fieldPath = 1;
  static const int _fieldInterface = 2;
  static const int _fieldMember = 3;
  static const int _fieldErrorName = 4;
  static const int _fieldReplySerial = 5;
  static const int _fieldDestination = 6;
  static const int _fieldSignature = 8;

  /// Encodes a D-Bus `METHOD_CALL` message frame.
  static Uint8List encodeMethodCall({
    required int serial,
    required String destination,
    required String path,
    required String interfaceName,
    required String member,
    List<DbusArg> args = const <DbusArg>[],
  }) {
    final sigBuf = StringBuffer();
    final body = _DbusWriter();
    for (final arg in args) {
      switch (arg) {
        case DbusString(:final value):
          sigBuf.write('s');
          body.writeString(value);
        case DbusUint32(:final value):
          sigBuf.write('u');
          body.writeUint32(value);
        case DbusBoolean(:final value):
          sigBuf.write('b');
          body.writeUint32(value ? 1 : 0);
        case DbusStringArray(:final values):
          sigBuf.write('as');
          body.writeStringArray(values);
      }
    }
    final signature = sigBuf.toString();
    final bodyBytes = body.toBytes();

    final fields = _DbusWriter();
    _writeHeaderField(fields, _fieldPath, 'o', (w) => w.writeString(path));
    _writeHeaderField(
      fields,
      _fieldInterface,
      's',
      (w) => w.writeString(interfaceName),
    );
    _writeHeaderField(fields, _fieldMember, 's', (w) => w.writeString(member));
    _writeHeaderField(
      fields,
      _fieldDestination,
      's',
      (w) => w.writeString(destination),
    );
    if (signature.isNotEmpty) {
      _writeHeaderField(
        fields,
        _fieldSignature,
        'g',
        (w) => w.writeSignature(signature),
      );
    }
    final fieldsBytes = fields.toBytes();

    final out = _DbusWriter();
    out.writeByte(0x6c); // 'l' little-endian
    out.writeByte(messageTypeMethodCall);
    out.writeByte(0); // flags
    out.writeByte(1); // protocol version 1
    out.writeUint32(bodyBytes.length);
    out.writeUint32(serial);
    out.writeUint32(fieldsBytes.length);
    out.writeRaw(fieldsBytes);
    out.align(8);
    out.writeRaw(bodyBytes);
    return out.toBytes();
  }

  static void _writeHeaderField(
    _DbusWriter writer,
    int code,
    String sig,
    void Function(_DbusWriter) writeVal,
  ) {
    writer.align(8);
    writer.writeByte(code);
    writer.writeSignature(sig);
    writeVal(writer);
  }

  /// Attempts to decode one complete D-Bus message from [buffer].
  /// Returns `(message, bytesConsumed)` or `null` if more bytes are needed.
  static (DbusMessage, int)? tryDecodeMessage(Uint8List buffer) {
    if (buffer.length < 16) {
      return null;
    }
    final littleEndian = buffer[0] == 0x6c;
    if (!littleEndian && buffer[0] != 0x42) {
      throw const FormatException('Invalid D-Bus endianness byte.');
    }
    final endian = littleEndian ? Endian.little : Endian.big;
    final data = ByteData.sublistView(buffer);

    final type = buffer[1];
    final bodyLen = data.getUint32(4, endian);
    final serial = data.getUint32(8, endian);
    final fieldsLen = data.getUint32(12, endian);

    final headerEndUnpadded = 16 + fieldsLen;
    final headerEnd = (headerEndUnpadded + 7) & ~7;
    final totalLen = headerEnd + bodyLen;
    if (buffer.length < totalLen) {
      return null;
    }

    final reader = _DbusReader(buffer, endian, offset: 16);
    final fieldsEnd = 16 + fieldsLen;

    int? replySerial;
    String? path;
    String? interfaceName;
    String? member;
    String? errorName;
    var signature = '';

    while (reader.offset < fieldsEnd) {
      reader.align(8);
      if (reader.offset >= fieldsEnd) {
        break;
      }
      final code = reader.readByte();
      final valSig = reader.readSignature();
      final val = reader.readSingleType(valSig);
      switch (code) {
        case _fieldPath:
          path = val as String?;
        case _fieldInterface:
          interfaceName = val as String?;
        case _fieldMember:
          member = val as String?;
        case _fieldErrorName:
          errorName = val as String?;
        case _fieldReplySerial:
          replySerial = val as int?;
        case _fieldSignature:
          signature = (val as String?) ?? '';
      }
    }

    final bodyReader = _DbusReader(buffer, endian, offset: headerEnd);
    final body = bodyReader.readSignatureValues(signature);

    return (
      DbusMessage(
        type: type,
        serial: serial,
        replySerial: replySerial,
        path: path,
        interfaceName: interfaceName,
        member: member,
        errorName: errorName,
        signature: signature,
        body: body,
      ),
      totalLen,
    );
  }
}

class _DbusWriter {
  final BytesBuilder _buf = BytesBuilder(copy: false);
  int _len = 0;

  void align(int boundary) {
    final rem = _len % boundary;
    if (rem != 0) {
      final pad = boundary - rem;
      for (var i = 0; i < pad; i++) {
        _buf.addByte(0);
      }
      _len += pad;
    }
  }

  void writeByte(int b) {
    _buf.addByte(b & 0xff);
    _len += 1;
  }

  void writeUint32(int v) {
    align(4);
    final bd = ByteData(4)..setUint32(0, v, Endian.little);
    _buf.add(bd.buffer.asUint8List());
    _len += 4;
  }

  void writeString(String s) {
    final bytes = utf8.encode(s);
    writeUint32(bytes.length);
    _buf.add(bytes);
    _buf.addByte(0);
    _len += bytes.length + 1;
  }

  void writeSignature(String s) {
    final bytes = utf8.encode(s);
    writeByte(bytes.length);
    _buf.add(bytes);
    _buf.addByte(0);
    _len += bytes.length + 1;
  }

  void writeStringArray(List<String> values) {
    final inner = _DbusWriter();
    for (final v in values) {
      inner.writeString(v);
    }
    final innerBytes = inner.toBytes();
    writeUint32(innerBytes.length);
    align(4);
    _buf.add(innerBytes);
    _len += innerBytes.length;
  }

  void writeRaw(Uint8List bytes) {
    if (bytes.isEmpty) {
      return;
    }
    _buf.add(bytes);
    _len += bytes.length;
  }

  Uint8List toBytes() => _buf.toBytes();
}

class _DbusReader {
  _DbusReader(this._bytes, this._endian, {this.offset = 0})
      : _data = ByteData.sublistView(_bytes);

  final Uint8List _bytes;
  final ByteData _data;
  final Endian _endian;
  int offset;

  void align(int boundary) {
    final rem = offset % boundary;
    if (rem != 0) {
      offset += boundary - rem;
    }
  }

  int readByte() {
    final v = _bytes[offset];
    offset += 1;
    return v;
  }

  int readUint32() {
    align(4);
    final v = _data.getUint32(offset, _endian);
    offset += 4;
    return v;
  }

  int readInt32() {
    align(4);
    final v = _data.getInt32(offset, _endian);
    offset += 4;
    return v;
  }

  int readUint64() {
    align(8);
    final v = _data.getUint64(offset, _endian);
    offset += 8;
    return v;
  }

  String readString() {
    final len = readUint32();
    final str = utf8.decode(_bytes.sublist(offset, offset + len));
    offset += len + 1; // NUL
    return str;
  }

  String readSignature() {
    final len = readByte();
    final str = utf8.decode(_bytes.sublist(offset, offset + len));
    offset += len + 1; // NUL
    return str;
  }

  Object? readSingleType(String sig) {
    return switch (sig) {
      'y' => readByte(),
      'b' => readUint32() != 0,
      'i' => readInt32(),
      'u' => readUint32(),
      't' => readUint64(),
      's' || 'o' => readString(),
      'g' => readSignature(),
      _ => null,
    };
  }

  List<Object?> readSignatureValues(String sig) {
    final values = <Object?>[];
    var i = 0;
    while (i < sig.length) {
      final ch = sig[i];
      if (ch == 'a' && i + 1 < sig.length && sig[i + 1] == 's') {
        final len = readUint32();
        align(4);
        final end = offset + len;
        final list = <String>[];
        while (offset < end) {
          list.add(readString());
        }
        values.add(list);
        i += 2;
      } else {
        values.add(readSingleType(ch));
        i += 1;
      }
    }
    return values;
  }
}

/// Persistent connection to the Linux D-Bus system bus over UNIX socket.
class DbusSystemClient {
  /// Creates a [DbusSystemClient].
  DbusSystemClient({
    this.socketPath = '/run/dbus/system_bus_socket',
  });

  /// UNIX socket path for the system bus.
  final String socketPath;

  Socket? _socket;
  StreamSubscription<Uint8List>? _sub;
  final BytesBuilder _rxBuffer = BytesBuilder(copy: false);
  final Map<int, Completer<DbusMessage>> _pending =
      <int, Completer<DbusMessage>>{};
  final StreamController<DbusMessage> _signalController =
      StreamController<DbusMessage>.broadcast();

  int _nextSerial = 1;
  bool _connected = false;
  bool _closed = false;

  /// Broadcast stream of incoming D-Bus signals.
  Stream<DbusMessage> get signals => _signalController.stream;

  /// Whether the client is currently connected and authenticated.
  bool get isConnected => _connected && !_closed;

  /// Connects, performs SASL EXTERNAL auth, and calls `Hello()`.
  Future<void> connect() async {
    if (_connected) {
      return;
    }
    // ignore: close_sinks
    final socket = await Socket.connect(
      InternetAddress(socketPath, type: InternetAddressType.unix),
      0,
    );
    _socket = socket;

    final uidStr = await _resolveCurrentUidString();
    final hexUid = uidStr.codeUnits
        .map((c) => c.toRadixString(16).padLeft(2, '0'))
        .join();

    final authCompleter = Completer<void>();
    final lineBuf = <int>[];
    var authDone = false;

    _sub = socket.listen(
      (Uint8List chunk) {
        if (!authDone) {
          for (final b in chunk) {
            lineBuf.add(b);
            if (b == 0x0a) {
              final line = ascii.decode(lineBuf, allowInvalid: true).trim();
              lineBuf.clear();
              if (line.startsWith('OK ')) {
                authDone = true;
                socket.add(ascii.encode('BEGIN\r\n'));
                if (!authCompleter.isCompleted) {
                  authCompleter.complete();
                }
              } else {
                if (!authCompleter.isCompleted) {
                  authCompleter.completeError(
                    DbusRemoteException('DBus.AuthFailed', line),
                  );
                }
              }
            }
          }
          return;
        }
        _onWireBytes(chunk);
      },
      onError: (Object error) {
        if (!authCompleter.isCompleted) {
          authCompleter.completeError(error);
        }
        _failAllPending(error);
      },
      onDone: () {
        _connected = false;
        _failAllPending(
          const DbusRemoteException(
            'org.freedesktop.DBus.Error.Disconnected',
            'D-Bus connection closed.',
          ),
        );
      },
    );

    socket.add(<int>[0, ...ascii.encode('AUTH EXTERNAL $hexUid\r\n')]);
    await authCompleter.future.timeout(const Duration(seconds: 5));
    _connected = true;

    await callMethod(
      destination: 'org.freedesktop.DBus',
      path: '/org/freedesktop/DBus',
      interfaceName: 'org.freedesktop.DBus',
      member: 'Hello',
    );
  }

  Future<String> _resolveCurrentUidString() async {
    final envUid = Platform.environment['UID'];
    if (envUid != null && int.tryParse(envUid) != null) {
      return envUid;
    }
    final res = await Process.run('id', const <String>['-u']);
    if (res.exitCode == 0) {
      return res.stdout.toString().trim();
    }
    return '1000';
  }

  void _onWireBytes(Uint8List chunk) {
    _rxBuffer.add(chunk);
    var bytes = _rxBuffer.toBytes();
    while (true) {
      final decoded = DbusWireCodec.tryDecodeMessage(bytes);
      if (decoded == null) {
        break;
      }
      final (msg, consumed) = decoded;
      bytes = Uint8List.sublistView(bytes, consumed);
      _dispatchMessage(msg);
    }
    _rxBuffer.clear();
    if (bytes.isNotEmpty) {
      _rxBuffer.add(bytes);
    }
  }

  void _dispatchMessage(DbusMessage msg) {
    if (msg.type == DbusWireCodec.messageTypeSignal) {
      if (!_signalController.isClosed) {
        _signalController.add(msg);
      }
      return;
    }
    final replySerial = msg.replySerial;
    if (replySerial == null) {
      return;
    }
    final completer = _pending.remove(replySerial);
    if (completer == null || completer.isCompleted) {
      return;
    }
    if (msg.type == DbusWireCodec.messageTypeError) {
      final errMsg = msg.body.isNotEmpty && msg.body.first is String
          ? msg.body.first as String
          : 'D-Bus call failed';
      completer.completeError(
        DbusRemoteException(
          msg.errorName ?? 'org.freedesktop.DBus.Error.Failed',
          errMsg,
        ),
      );
    } else {
      completer.complete(msg);
    }
  }

  void _failAllPending(Object error) {
    final entries = _pending.values.toList(growable: false);
    _pending.clear();
    for (final c in entries) {
      if (!c.isCompleted) {
        c.completeError(error);
      }
    }
  }

  /// Calls a D-Bus method and awaits its reply.
  Future<DbusMessage> callMethod({
    required String destination,
    required String path,
    required String interfaceName,
    required String member,
    List<DbusArg> args = const <DbusArg>[],
    Duration timeout = const Duration(minutes: 5),
  }) async {
    if (!isConnected) {
      await connect();
    }
    final serial = _nextSerial++;
    final frame = DbusWireCodec.encodeMethodCall(
      serial: serial,
      destination: destination,
      path: path,
      interfaceName: interfaceName,
      member: member,
      args: args,
    );
    final completer = Completer<DbusMessage>();
    _pending[serial] = completer;
    _socket!.add(frame);
    return completer.future.timeout(
      timeout,
      onTimeout: () {
        _pending.remove(serial);
        throw const DbusRemoteException(
          'org.freedesktop.DBus.Error.NoReply',
          'Timed out waiting for D-Bus reply.',
        );
      },
    );
  }

  /// Closes the D-Bus socket and releases resources.
  Future<void> close() async {
    _closed = true;
    _connected = false;
    await _sub?.cancel();
    await _socket?.close();
    _failAllPending(
      const DbusRemoteException(
        'org.freedesktop.DBus.Error.Disconnected',
        'D-Bus client closed.',
      ),
    );
    await _signalController.close();
  }
}
