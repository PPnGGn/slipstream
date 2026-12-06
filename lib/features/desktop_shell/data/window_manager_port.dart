import 'dart:async';
import 'dart:ui' show Size;

import 'package:window_manager/window_manager.dart';
import 'package:slipstream/features/desktop_shell/presentation/desktop_shell.dart';

/// The window through the `window_manager` plugin. Only translates.
class WindowManagerPort with WindowListener implements WindowPort {
  WindowManagerPort() {
    windowManager.addListener(this);
  }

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

  @override
  Future<void> exit() async {
    windowManager.removeListener(this);
    await windowManager.setPreventClose(false);
    await windowManager.destroy();
  }

  @override
  void onWindowClose() => _closeRequests.add(null);
}
