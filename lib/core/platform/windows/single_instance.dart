import 'dart:ffi';

import 'package:ffi/ffi.dart';
import 'package:slipstream/core/platform/windows/kernel32.dart';

/// The app lives in the tray, so a second start (a double click on the icon of
/// the exe) must not make a second window and a second tray icon: it finds the
/// first one, brings it up and ends.
///
/// The claim is a named mutex of the current session of the user. The system
/// drops it with the process, however it ends. (Two starts at the very same
/// moment can both win; the cost is a second window, not harm.)

const _synchronize = 0x00100000;

final _openMutex = DynamicLibrary.open('kernel32.dll')
    .lookupFunction<
      IntPtr Function(Uint32, Int32, Pointer<Utf16>),
      int Function(int, int, Pointer<Utf16>)
    >('OpenMutexW', isLeaf: true);

final _createMutex = DynamicLibrary.open('kernel32.dll')
    .lookupFunction<
      IntPtr Function(Pointer<Void>, Int32, Pointer<Utf16>),
      int Function(Pointer<Void>, int, Pointer<Utf16>)
    >('CreateMutexW', isLeaf: true);

final _user32 = DynamicLibrary.open('user32.dll');

final _findWindow = _user32
    .lookupFunction<
      IntPtr Function(Pointer<Utf16>, Pointer<Utf16>),
      int Function(Pointer<Utf16>, Pointer<Utf16>)
    >('FindWindowW');

final _showWindow = _user32
    .lookupFunction<Int32 Function(IntPtr, Int32), int Function(int, int)>(
      'ShowWindow',
    );

final _setForegroundWindow = _user32
    .lookupFunction<Int32 Function(IntPtr), int Function(int)>(
      'SetForegroundWindow',
    );

final _isIconic = _user32
    .lookupFunction<Int32 Function(IntPtr), int Function(int)>('IsIconic');

const _swShow = 5;
const _swRestore = 9;

class SingleInstance {
  SingleInstance._(this._handle);

  final int _handle;

  /// Takes [name], or returns null when another process (or an earlier claim)
  /// holds it.
  static SingleInstance? claim(String name) {
    resolveKernel32();
    final text = name.toNativeUtf16();
    try {
      // Is there one already? Asked by opening it, not by the error code of
      // CreateMutex (ERROR_ALREADY_EXISTS): that code can be lost on the way,
      // see kernel32.dart.
      final existing = _openMutex(_synchronize, 0, text);
      if (existing != 0) {
        closeHandle(existing);
        return null;
      }
      final handle = _createMutex(nullptr, 1, text);
      return handle == 0 ? null : SingleInstance._(handle);
    } finally {
      calloc.free(text);
    }
  }

  void release() => closeHandle(_handle);
}

/// Brings the window with this title to the front, also from the tray (a
/// hidden window is shown). False when there is none.
bool activateWindow(String title) {
  final text = title.toNativeUtf16();
  try {
    final window = _findWindow(nullptr, text);
    if (window == 0) return false;
    _showWindow(window, _isIconic(window) != 0 ? _swRestore : _swShow);
    _setForegroundWindow(window);
    return true;
  } finally {
    calloc.free(text);
  }
}
