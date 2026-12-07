import 'dart:async';
import 'dart:io' as io;
import 'dart:ui' show Size;

import 'package:window_manager/window_manager.dart';
import 'package:slipstream/features/desktop_shell/presentation/desktop_shell.dart';

/// The window through the `window_manager` plugin. Only translates.
class WindowManagerPort with WindowListener implements WindowPort {
  /// [endProcess] is `dart:io`'s `exit`; only the tests pass their own.
  WindowManagerPort({void Function(int code)? endProcess})
    : _endProcess = endProcess ?? io.exit {
    windowManager.addListener(this);
  }

  final void Function(int code) _endProcess;

  final _closeRequests = StreamController<void>.broadcast();

  /// The first look of the window, and the close button turned into a request
  /// (the window stays; the shell decides what it means).
  static Future<void> prepare({required String title}) async {
    await windowManager.ensureInitialized();
    await windowManager.setPreventClose(true);
    await windowManager.waitUntilReadyToShow(
      WindowOptions(
        size: const Size(460, 820),
        minimumSize: const Size(380, 560),
        center: true,
        title: title,
      ),
      () async {
        await windowManager.show();
        await windowManager.focus();
      },
    );
  }

  @override
  Stream<void> get closeRequests => _closeRequests.stream;

  @override
  Future<void> show() async {
    if (await windowManager.isMinimized()) await windowManager.restore();
    await windowManager.show();
    await windowManager.focus();
  }

  @override
  Future<void> hide() => windowManager.hide();

  /// Ends the process, without closing the window first. `windowManager.destroy()`
  /// crashed the app on every Quit (an access violation inside the engine while
  /// the window was torn down, on Flutter 3.44.8 and 3.50.2 alike). By now there
  /// is nothing left to tear down in order: the shell has disconnected the VPN
  /// (which puts the Windows proxy back) and taken the tray icon away, and the
  /// system frees the window with the process.
  @override
  Future<void> exit() async {
    windowManager.removeListener(this);
    _endProcess(0);
  }

  @override
  void onWindowClose() => _closeRequests.add(null);
}
