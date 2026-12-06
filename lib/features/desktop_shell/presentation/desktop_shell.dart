import 'dart:async';

import 'package:slipstream/core/models/vpn_server/vpn_server.dart';
import 'package:slipstream/core/service/vpn_service/vpn_service_cubit.dart';
import 'package:slipstream/features/desktop_shell/data/tray_view.dart';
import 'package:slipstream/l10n/gen/app_localizations.dart';

/// What the shell needs of the VPN: its state, the server picked in the list,
/// and the two things the tray can ask for.
abstract interface class ShellVpn {
  VpnState get state;
  Stream<VpnState> get states;

  VpnServer? get selectedServer;
  Stream<VpnServer?> get selectedServers;

  Future<void> connect(VpnServer server);
  Future<void> disconnect();
}

/// The tray icon of the app (the real one is the `tray_manager` plugin).
abstract interface class TrayPort {
  /// Shows [view]: the icon, the tooltip and the menu.
  Future<void> show(TrayView view);

  /// The `id` of the menu item that was clicked.
  Stream<String> get menuClicks;

  /// A click on the icon itself.
  Stream<void> get iconClicks;

  /// Takes the icon off the tray. Windows leaves the icon of a process that
  /// ended until the mouse passes over it.
  Future<void> remove();
}

/// The window of the app (the real one is the `window_manager` plugin).
abstract interface class WindowPort {
  /// Brings the window up: shown, not minimised, in front.
  Future<void> show();

  Future<void> hide();

  /// The user pressed the close button. The window does not close by itself.
  Stream<void> get closeRequests;

  /// Ends the app.
  Future<void> exit();
}

/// The window and the tray of the Windows app, as one piece of logic: the X
/// button hides the window to the tray and the VPN keeps running; the tray
/// shows the connection and can switch it; Quit disconnects and ends the app.
/// Widgets are not involved; the plugins are behind [TrayPort] and
/// [WindowPort].
class DesktopShell {
  DesktopShell({
    required ShellVpn vpn,
    required TrayPort tray,
    required WindowPort window,
    required AppLocalizations Function() l10n,
    this.quitWait = const Duration(seconds: 8),
  }) : _vpn = vpn,
       _tray = tray,
       _window = window,
       _l10n = l10n;

  final ShellVpn _vpn;
  final TrayPort _tray;
  final WindowPort _window;
  final AppLocalizations Function() _l10n;

  /// How long Quit waits for the VPN to come down before it ends the app
  /// anyway.
  final Duration quitWait;

  final _subscriptions = <StreamSubscription<Object?>>[];
  String? _shown;
  var _quitting = false;

  Future<void> init() async {
    _subscriptions
      ..add(_vpn.states.listen((_) => refresh()))
      ..add(_vpn.selectedServers.listen((_) => refresh()))
      ..add(_tray.menuClicks.listen(_onMenu))
      ..add(_tray.iconClicks.listen((_) => _window.show()))
      ..add(_window.closeRequests.listen((_) => _window.hide()));
    await refresh();
  }

  /// Draws the tray again if something on it is different now (the state, the
  /// picked server, the language).
  Future<void> refresh() async {
    final view = trayViewOf(
      _l10n(),
      _vpn.state,
      canConnect: _vpn.selectedServer != null,
    );
    if (view.signature == _shown) return;
    _shown = view.signature;
    await _tray.show(view);
  }

  void _onMenu(String id) {
    switch (id) {
      case TrayItem.open:
        unawaited(_window.show());
      case TrayItem.toggle:
        unawaited(_toggle());
      case TrayItem.quit:
        unawaited(_quit());
    }
  }

  Future<void> _toggle() async {
    if (_isActive(_vpn.state)) {
      await _vpn.disconnect();
      return;
    }
    if (_isDisconnecting(_vpn.state)) return;
    final server = _vpn.selectedServer;
    if (server != null) await _vpn.connect(server);
  }

  Future<void> _quit() async {
    if (_quitting) return;
    _quitting = true;
    if (_isActive(_vpn.state) || _isDisconnecting(_vpn.state)) {
      // Listen before asking: the answer may come at once.
      final settled = _vpn.states
          .firstWhere(_isSettled)
          .then<void>((_) {})
          .timeout(quitWait, onTimeout: () {});
      if (_isActive(_vpn.state)) await _vpn.disconnect();
      if (!_isSettled(_vpn.state)) await settled;
    }
    await _tray.remove();
    await _window.exit();
  }

  Future<void> dispose() async {
    for (final subscription in _subscriptions) {
      await subscription.cancel();
    }
    _subscriptions.clear();
  }

  /// A session is up, on its way, or held by the kill switch: what Disconnect
  /// ends.
  static bool _isActive(VpnState state) => state.maybeWhen(
    connecting: () => true,
    connected: (_, _, _, _) => true,
    blocked: (_) => true,
    orElse: () => false,
  );

  static bool _isDisconnecting(VpnState state) =>
      state.maybeWhen(disconnecting: () => true, orElse: () => false);

  static bool _isSettled(VpnState state) => state.maybeWhen(
    disconnected: () => true,
    error: (_) => true,
    orElse: () => false,
  );
}
