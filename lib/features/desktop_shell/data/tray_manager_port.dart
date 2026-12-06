import 'dart:async';

import 'package:tray_manager/tray_manager.dart';
import 'package:slipstream/features/desktop_shell/data/tray_view.dart';
import 'package:slipstream/features/desktop_shell/presentation/desktop_shell.dart';

/// The tray icon through the `tray_manager` plugin. Only translates: the
/// decisions are the shell's.
class TrayManagerPort with TrayListener implements TrayPort {
  TrayManagerPort() {
    trayManager.addListener(this);
  }

  /// The icons are files of the app (`assets/tray/<phase>.ico`), the logo with
  /// a small dot of the colour of the phase.
  static String assetOf(TrayIcon icon) => 'assets/tray/${icon.name}.ico';

  final _menuClicks = StreamController<String>.broadcast();
  final _iconClicks = StreamController<void>.broadcast();
  TrayIcon? _icon;

  @override
  Stream<String> get menuClicks => _menuClicks.stream;

  @override
  Stream<void> get iconClicks => _iconClicks.stream;

  @override
  Future<void> show(TrayView view) async {
    if (view.icon != _icon) {
      await trayManager.setIcon(assetOf(view.icon));
      _icon = view.icon;
    }
    // The tooltip goes after the icon: the plugin keeps it with the icon.
    await trayManager.setToolTip(view.tooltip);
    await trayManager.setContextMenu(
      Menu(
        items: [
          for (final entry in view.menu)
            switch (entry) {
              TraySeparator() => MenuItem.separator(),
              TrayItem() => MenuItem(
                key: entry.id,
                label: entry.label,
                disabled: !entry.enabled,
              ),
            },
        ],
      ),
    );
  }

  @override
  Future<void> remove() async {
    trayManager.removeListener(this);
    await trayManager.destroy();
  }

  @override
  void onTrayIconMouseDown() => _iconClicks.add(null);

  @override
  void onTrayIconRightMouseDown() => trayManager.popUpContextMenu();

  @override
  void onTrayMenuItemClick(MenuItem menuItem) {
    final key = menuItem.key;
    if (key != null) _menuClicks.add(key);
  }
}
