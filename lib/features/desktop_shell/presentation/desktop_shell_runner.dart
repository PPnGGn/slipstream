import 'dart:async';

import 'package:injectable/injectable.dart';
import 'package:slipstream/core/models/vpn_server/vpn_server.dart';
import 'package:slipstream/core/service/vpn_service/vpn_service_cubit.dart';
import 'package:slipstream/features/desktop_shell/data/tray_manager_port.dart';
import 'package:slipstream/features/desktop_shell/data/window_manager_port.dart';
import 'package:slipstream/features/desktop_shell/presentation/desktop_shell.dart';
import 'package:slipstream/features/language/cubit/language_cubit.dart';
import 'package:slipstream/features/language/data/current_l10n.dart';
import 'package:slipstream/features/subscriptions/cubit/subscriptions_cubit.dart';

/// Starts the window and the tray of the Windows app (see [DesktopShell]) and
/// keeps the tray in the language of the app. Windows only: nothing calls it
/// elsewhere.
@lazySingleton
class DesktopShellRunner {
  DesktopShellRunner(
    this._vpn,
    this._subscriptions,
    this._language,
    this._l10n,
  );

  final VpnServiceCubit _vpn;
  final SubscriptionsCubit _subscriptions;
  final LanguageCubit _language;
  final CurrentL10n _l10n;

  DesktopShell? _shell;
  StreamSubscription<Object?>? _languageSubscription;

  Future<void> init({required String title}) async {
    if (_shell != null) return;
    await WindowManagerPort.prepare(title: title);
    final shell = _shell = DesktopShell(
      vpn: CubitShellVpn(_vpn, _subscriptions),
      tray: TrayManagerPort(),
      window: WindowManagerPort(),
      l10n: () => _l10n.value,
    );
    await shell.init();
    _languageSubscription = _language.stream.listen((_) => shell.refresh());
  }

  @disposeMethod
  Future<void> dispose() async {
    await _languageSubscription?.cancel();
    await _shell?.dispose();
  }
}

/// [ShellVpn] from the cubits of the app.
class CubitShellVpn implements ShellVpn {
  CubitShellVpn(this._vpn, this._subscriptions);

  final VpnServiceCubit _vpn;
  final SubscriptionsCubit _subscriptions;

  @override
  VpnState get state => _vpn.state;

  @override
  Stream<VpnState> get states => _vpn.stream;

  @override
  VpnServer? get selectedServer => _subscriptions.state.selectedServer;

  @override
  Stream<VpnServer?> get selectedServers =>
      _subscriptions.stream.map((state) => state.selectedServer).distinct();

  @override
  Future<void> connect(VpnServer server) => _vpn.connect(server);

  @override
  Future<void> disconnect() => _vpn.disconnect();
}
