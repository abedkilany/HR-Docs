import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'package:ffi/ffi.dart';

/// Only a refresh token and its OAuth client binding are stored here.
abstract class SessionVault {
  String? read();
  void write(String value);
  void clear();
}

/// The native bridge captures the Win32 error before returning to Dart.
/// Existing Credential Manager targets and UTF-8 payloads remain compatible.
class WindowsSessionVault implements SessionVault {
  WindowsSessionVault({
    this.target = 'AliBabaRecruitment/GoogleOAuth/v1',
    String? libraryPath,
  }) : _libraryPath = libraryPath;

  final String target;
  final String? _libraryPath;
  static const _notFound = 1168;
  static const _maxBlob = 2560;
  // Resolve only when used. Tests explicitly provide the freshly built DLL;
  // production loads its bundled DLL by absolute path, never from PATH.
  late final _native = DynamicLibrary.open(_libraryPath ??
      '${File(Platform.resolvedExecutable).parent.path}${Platform.pathSeparator}hr_session_vault.dll');
  late final _read = _native.lookupFunction<
      Uint32 Function(Pointer<Utf16>, Pointer<Uint8>, Uint32, Pointer<Uint32>),
      int Function(Pointer<Utf16>, Pointer<Uint8>, int, Pointer<Uint32>)>(
      'hr_vault_read');
  late final _write = _native.lookupFunction<
      Uint32 Function(Pointer<Utf16>, Pointer<Uint8>, Uint32),
      int Function(Pointer<Utf16>, Pointer<Uint8>, int)>('hr_vault_write');
  late final _clear = _native.lookupFunction<Uint32 Function(Pointer<Utf16>),
      int Function(Pointer<Utf16>)>('hr_vault_clear');

  void _checkPlatform() {
    if (!Platform.isWindows) {
      throw UnsupportedError('Secure Google session storage requires Windows.');
    }
  }

  Never _fail(String action, int code) => throw StateError(
      'Windows Credential Manager could not $action the Google session ($code).');

  @override
  String? read() {
    _checkPlatform();
    final name = target.toNativeUtf16();
    final data = calloc<Uint8>(_maxBlob);
    final length = calloc<Uint32>();
    try {
      final code = _read(name, data, _maxBlob, length);
      if (code == _notFound) return null;
      if (code != 0) _fail('read', code);
      if (length.value == 0 || length.value > _maxBlob) {
        throw const FormatException('Invalid saved Google session.');
      }
      return utf8.decode(data.asTypedList(length.value));
    } finally {
      data.asTypedList(_maxBlob).fillRange(0, _maxBlob, 0);
      calloc.free(length);
      calloc.free(data);
      calloc.free(name);
    }
  }

  @override
  void write(String value) {
    _checkPlatform();
    final bytes = utf8.encode(value);
    if (bytes.isEmpty || bytes.length > _maxBlob) {
      throw StateError('Google session exceeds secure storage limit.');
    }
    final name = target.toNativeUtf16();
    final data = calloc<Uint8>(bytes.length);
    try {
      data.asTypedList(bytes.length).setAll(0, bytes);
      final code = _write(name, data, bytes.length);
      if (code != 0) _fail('save', code);
    } finally {
      data.asTypedList(bytes.length).fillRange(0, bytes.length, 0);
      calloc.free(data);
      calloc.free(name);
    }
  }

  @override
  void clear() {
    _checkPlatform();
    final name = target.toNativeUtf16();
    try {
      final code = _clear(name);
      if (code != 0 && code != _notFound) _fail('remove', code);
    } finally {
      calloc.free(name);
    }
  }
}
