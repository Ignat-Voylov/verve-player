import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import 'discord_transport.dart';

// Discord на Windows слушает именованный канал \\.\pipe\discord-ipc-N.
// Dart не умеет открывать такой канал на чтение и запись одновременно, поэтому
// работаем напрямую через Win32: CreateFileW, PeekNamedPipe, ReadFile, WriteFile.
DiscordTransport? createDiscordTransport() =>
    Platform.isWindows ? _WindowsDiscordTransport() : null;

int discordProcessId() => pid;

bool get discordTransportSupported => Platform.isWindows;

typedef _CreateFileWNative = IntPtr Function(
  Pointer<Utf16> lpFileName,
  Uint32 dwDesiredAccess,
  Uint32 dwShareMode,
  Pointer<Void> lpSecurityAttributes,
  Uint32 dwCreationDisposition,
  Uint32 dwFlagsAndAttributes,
  IntPtr hTemplateFile,
);
typedef _CreateFileWDart = int Function(
  Pointer<Utf16>,
  int,
  int,
  Pointer<Void>,
  int,
  int,
  int,
);

typedef _WriteFileNative = Int32 Function(
  IntPtr hFile,
  Pointer<Uint8> lpBuffer,
  Uint32 nNumberOfBytesToWrite,
  Pointer<Uint32> lpNumberOfBytesWritten,
  Pointer<Void> lpOverlapped,
);
typedef _WriteFileDart = int Function(
  int,
  Pointer<Uint8>,
  int,
  Pointer<Uint32>,
  Pointer<Void>,
);

typedef _ReadFileNative = Int32 Function(
  IntPtr hFile,
  Pointer<Uint8> lpBuffer,
  Uint32 nNumberOfBytesToRead,
  Pointer<Uint32> lpNumberOfBytesRead,
  Pointer<Void> lpOverlapped,
);
typedef _ReadFileDart = int Function(
  int,
  Pointer<Uint8>,
  int,
  Pointer<Uint32>,
  Pointer<Void>,
);

typedef _PeekNamedPipeNative = Int32 Function(
  IntPtr hNamedPipe,
  Pointer<Uint8> lpBuffer,
  Uint32 nBufferSize,
  Pointer<Uint32> lpBytesRead,
  Pointer<Uint32> lpTotalBytesAvail,
  Pointer<Uint32> lpBytesLeftThisMessage,
);
typedef _PeekNamedPipeDart = int Function(
  int,
  Pointer<Uint8>,
  int,
  Pointer<Uint32>,
  Pointer<Uint32>,
  Pointer<Uint32>,
);

typedef _CloseHandleNative = Int32 Function(IntPtr hObject);
typedef _CloseHandleDart = int Function(int);

class _WindowsDiscordTransport implements DiscordTransport {
  static final DynamicLibrary _kernel32 = DynamicLibrary.open('kernel32.dll');

  static final _CreateFileWDart _createFile = _kernel32
      .lookupFunction<_CreateFileWNative, _CreateFileWDart>('CreateFileW');
  static final _WriteFileDart _writeFile = _kernel32
      .lookupFunction<_WriteFileNative, _WriteFileDart>('WriteFile');
  static final _ReadFileDart _readFile = _kernel32
      .lookupFunction<_ReadFileNative, _ReadFileDart>('ReadFile');
  static final _PeekNamedPipeDart _peek = _kernel32
      .lookupFunction<_PeekNamedPipeNative, _PeekNamedPipeDart>(
        'PeekNamedPipe',
      );
  static final _CloseHandleDart _closeHandle = _kernel32
      .lookupFunction<_CloseHandleNative, _CloseHandleDart>('CloseHandle');

  static const int _genericRead = 0x80000000;
  static const int _genericWrite = 0x40000000;
  static const int _openExisting = 3;
  static const int _fileAttributeNormal = 0x80;
  static const int _invalidHandle = -1;
  static const int _maxFrame = 4 * 1024 * 1024;

  int _handle = _invalidHandle;
  final List<int> _buffer = [];

  @override
  bool get isOpen => _handle != _invalidHandle;

  @override
  void open() {
    if (isOpen) return;
    for (var i = 0; i < 10; i++) {
      final path = '\\\\.\\pipe\\discord-ipc-$i'.toNativeUtf16();
      final handle = _createFile(
        path,
        _genericRead | _genericWrite,
        0,
        nullptr,
        _openExisting,
        _fileAttributeNormal,
        0,
      );
      malloc.free(path);
      if (handle != _invalidHandle) {
        _handle = handle;
        _buffer.clear();
        return;
      }
    }
    throw StateError('Discord IPC не найден');
  }

  @override
  void send(int opcode, Map<String, Object?> payload) {
    final handle = _handle;
    if (handle == _invalidHandle) throw StateError('канал Discord закрыт');
    final data = utf8.encode(jsonEncode(payload));
    final header = ByteData(8)
      ..setUint32(0, opcode, Endian.little)
      ..setUint32(4, data.length, Endian.little);
    final bytes = <int>[...header.buffer.asUint8List(), ...data];
    final buffer = malloc<Uint8>(bytes.length);
    final written = malloc<Uint32>();
    buffer.asTypedList(bytes.length).setAll(0, bytes);
    try {
      final ok = _writeFile(handle, buffer, bytes.length, written, nullptr);
      if (ok == 0) {
        close();
        throw StateError('не удалось отправить кадр в Discord');
      }
    } finally {
      malloc.free(buffer);
      malloc.free(written);
    }
  }

  @override
  List<DiscordFrame> poll() {
    final frames = <DiscordFrame>[];
    if (_handle == _invalidHandle) return frames;
    final available = malloc<Uint32>();
    final read = malloc<Uint32>();
    try {
      while (true) {
        final peek = _peek(_handle, nullptr, 0, nullptr, available, nullptr);
        if (peek == 0) {
          close();
          break;
        }
        final count = available.value;
        if (count == 0) break;
        final buffer = malloc<Uint8>(count);
        try {
          final ok = _readFile(_handle, buffer, count, read, nullptr);
          if (ok == 0) {
            close();
            break;
          }
          _buffer.addAll(buffer.asTypedList(read.value));
        } finally {
          malloc.free(buffer);
        }
        if (read.value == 0) break;
      }
    } finally {
      malloc.free(available);
      malloc.free(read);
    }
    _drain(frames);
    return frames;
  }

  void _drain(List<DiscordFrame> frames) {
    while (_buffer.length >= 8) {
      final opcode = _uint32At(0);
      final length = _uint32At(4);
      if (length > _maxFrame) {
        close();
        return;
      }
      if (_buffer.length < 8 + length) return;
      final bytes = Uint8List.fromList(_buffer.sublist(8, 8 + length));
      _buffer.removeRange(0, 8 + length);
      try {
        final decoded = jsonDecode(utf8.decode(bytes));
        if (decoded is Map<String, dynamic>) {
          frames.add(DiscordFrame(opcode, decoded));
        }
      } catch (_) {
        // Битый кадр просто пропускаем — следующий разберём отдельно.
      }
    }
  }

  int _uint32At(int offset) {
    final value =
        _buffer[offset] |
        (_buffer[offset + 1] << 8) |
        (_buffer[offset + 2] << 16) |
        (_buffer[offset + 3] << 24);
    return value & 0xFFFFFFFF;
  }

  @override
  void close() {
    if (_handle != _invalidHandle) {
      _closeHandle(_handle);
      _handle = _invalidHandle;
    }
    _buffer.clear();
  }
}
