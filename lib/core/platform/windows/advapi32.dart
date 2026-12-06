import 'dart:ffi';

import 'package:ffi/ffi.dart';

/// The registry of Windows through advapi32, bound by hand with dart:ffi.
/// The functions return the error themselves (`LSTATUS`), so nothing here
/// depends on `GetLastError`.

const _errorSuccess = 0;
const _errorFileNotFound = 2;

const _keyRead = 0x20019;
const _keyWrite = 0x20006;
const _keyWow6464Key = 0x100;

const _regSz = 1;
const _regExpandSz = 2;
const _regDword = 4;

final _advapi32 = DynamicLibrary.open('advapi32.dll');

final _regOpenKeyEx = _advapi32
    .lookupFunction<
      Int32 Function(
        IntPtr,
        Pointer<Utf16>,
        Uint32,
        Uint32,
        Pointer<IntPtr>,
      ),
      int Function(int, Pointer<Utf16>, int, int, Pointer<IntPtr>)
    >('RegOpenKeyExW');

final _regCreateKeyEx = _advapi32
    .lookupFunction<
      Int32 Function(
        IntPtr,
        Pointer<Utf16>,
        Uint32,
        Pointer<Utf16>,
        Uint32,
        Uint32,
        Pointer<Void>,
        Pointer<IntPtr>,
        Pointer<Uint32>,
      ),
      int Function(
        int,
        Pointer<Utf16>,
        int,
        Pointer<Utf16>,
        int,
        int,
        Pointer<Void>,
        Pointer<IntPtr>,
        Pointer<Uint32>,
      )
    >('RegCreateKeyExW');

final _regQueryValueEx = _advapi32
    .lookupFunction<
      Int32 Function(
        IntPtr,
        Pointer<Utf16>,
        Pointer<Uint32>,
        Pointer<Uint32>,
        Pointer<Uint8>,
        Pointer<Uint32>,
      ),
      int Function(
        int,
        Pointer<Utf16>,
        Pointer<Uint32>,
        Pointer<Uint32>,
        Pointer<Uint8>,
        Pointer<Uint32>,
      )
    >('RegQueryValueExW');

final _regSetValueEx = _advapi32
    .lookupFunction<
      Int32 Function(
        IntPtr,
        Pointer<Utf16>,
        Uint32,
        Uint32,
        Pointer<Uint8>,
        Uint32,
      ),
      int Function(int, Pointer<Utf16>, int, int, Pointer<Uint8>, int)
    >('RegSetValueExW');

final _regDeleteValue = _advapi32
    .lookupFunction<
      Int32 Function(IntPtr, Pointer<Utf16>),
      int Function(int, Pointer<Utf16>)
    >('RegDeleteValueW');

final _regDeleteKey = _advapi32
    .lookupFunction<
      Int32 Function(IntPtr, Pointer<Utf16>),
      int Function(int, Pointer<Utf16>)
    >('RegDeleteKeyW');

final _regCloseKey = _advapi32
    .lookupFunction<Int32 Function(IntPtr), int Function(int)>('RegCloseKey');

class WindowsRegistryException implements Exception {
  const WindowsRegistryException(this.operation, this.code);

  final String operation;
  final int code;

  @override
  String toString() => 'WindowsRegistryException: $operation failed ($code)';
}

/// An open key of the registry. Close it when done.
class RegistryKey {
  RegistryKey._(this._handle);

  /// `HKEY_CURRENT_USER` and `HKEY_LOCAL_MACHINE` (pointer-sized, sign
  /// extended from 32 bits as the API defines them).
  static const hkcu = -2147483647;
  static const hklm = -2147483646;

  final int _handle;

  /// Opens a key that exists, or returns null when it does not. [view64] reads
  /// the 64-bit view of the registry whatever the app is.
  static RegistryKey? open(
    int root,
    String path, {
    bool write = false,
    bool view64 = false,
  }) {
    final name = path.toNativeUtf16();
    final result = calloc<IntPtr>();
    try {
      final access =
          (write ? _keyRead | _keyWrite : _keyRead) |
          (view64 ? _keyWow6464Key : 0);
      final status = _regOpenKeyEx(root, name, 0, access, result);
      if (status == _errorFileNotFound) return null;
      if (status != _errorSuccess) {
        throw WindowsRegistryException('open $path', status);
      }
      return RegistryKey._(result.value);
    } finally {
      calloc.free(name);
      calloc.free(result);
    }
  }

  /// Opens a key for writing, making it (and what is missing on the way) if it
  /// does not exist.
  static RegistryKey create(int root, String path) {
    final name = path.toNativeUtf16();
    final result = calloc<IntPtr>();
    try {
      final status = _regCreateKeyEx(
        root,
        name,
        0,
        nullptr,
        0,
        _keyRead | _keyWrite,
        nullptr,
        result,
        nullptr,
      );
      if (status != _errorSuccess) {
        throw WindowsRegistryException('create $path', status);
      }
      return RegistryKey._(result.value);
    } finally {
      calloc.free(name);
      calloc.free(result);
    }
  }

  /// Deletes a key that has no subkeys; one that is not there is fine.
  static void deleteKey(int root, String path) {
    final name = path.toNativeUtf16();
    try {
      final status = _regDeleteKey(root, name);
      if (status != _errorSuccess && status != _errorFileNotFound) {
        throw WindowsRegistryException('delete $path', status);
      }
    } finally {
      calloc.free(name);
    }
  }

  /// The value: an `int` for a DWORD, a `String` for text, null when it is not
  /// there (or is of a kind this does not read).
  Object? read(String name) {
    final valueName = name.toNativeUtf16();
    final type = calloc<Uint32>();
    final size = calloc<Uint32>();
    try {
      var status = _regQueryValueEx(_handle, valueName, nullptr, type, nullptr, size);
      if (status == _errorFileNotFound) return null;
      if (status != _errorSuccess) {
        throw WindowsRegistryException('read $name', status);
      }
      // Two bytes more, zeroed: text stored without its end mark still ends.
      final data = calloc<Uint8>(size.value + 2);
      try {
        status = _regQueryValueEx(_handle, valueName, nullptr, type, data, size);
        if (status != _errorSuccess) {
          throw WindowsRegistryException('read $name', status);
        }
        return switch (type.value) {
          _regDword => data.cast<Uint32>().value,
          _regSz || _regExpandSz => data.cast<Utf16>().toDartString(),
          _ => null,
        };
      } finally {
        calloc.free(data);
      }
    } finally {
      calloc.free(valueName);
      calloc.free(type);
      calloc.free(size);
    }
  }

  void setString(String name, String value) {
    final valueName = name.toNativeUtf16();
    final text = value.toNativeUtf16();
    try {
      final status = _regSetValueEx(
        _handle,
        valueName,
        0,
        _regSz,
        text.cast<Uint8>(),
        (value.length + 1) * 2,
      );
      if (status != _errorSuccess) {
        throw WindowsRegistryException('write $name', status);
      }
    } finally {
      calloc.free(valueName);
      calloc.free(text);
    }
  }

  void setDword(String name, int value) {
    final valueName = name.toNativeUtf16();
    final data = calloc<Uint32>();
    try {
      data.value = value;
      final status = _regSetValueEx(
        _handle,
        valueName,
        0,
        _regDword,
        data.cast<Uint8>(),
        4,
      );
      if (status != _errorSuccess) {
        throw WindowsRegistryException('write $name', status);
      }
    } finally {
      calloc.free(valueName);
      calloc.free(data);
    }
  }

  /// Deletes a value; one that is not there is fine.
  void delete(String name) {
    final valueName = name.toNativeUtf16();
    try {
      final status = _regDeleteValue(_handle, valueName);
      if (status != _errorSuccess && status != _errorFileNotFound) {
        throw WindowsRegistryException('delete $name', status);
      }
    } finally {
      calloc.free(valueName);
    }
  }

  void close() => _regCloseKey(_handle);
}

/// The id Windows made for this installation (`MachineGuid`), or null when it
/// cannot be read. The basis of the HWID the panels see.
String? readMachineGuid() {
  final key = RegistryKey.open(
    RegistryKey.hklm,
    r'SOFTWARE\Microsoft\Cryptography',
    view64: true,
  );
  if (key == null) return null;
  try {
    final value = key.read('MachineGuid');
    return value is String && value.isNotEmpty ? value : null;
  } finally {
    key.close();
  }
}
