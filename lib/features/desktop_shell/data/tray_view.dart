import 'package:slipstream/core/service/vpn_service/vpn_service_cubit.dart';
import 'package:slipstream/features/subscriptions/data/vpn_server_display.dart';
import 'package:slipstream/features/vpn/presentation/connection_status_view.dart';
import 'package:slipstream/l10n/gen/app_localizations.dart';

/// Which icon the tray shows (the same four phases the home screen has).
enum TrayIcon { off, busy, on, error }

/// A line of the tray menu.
sealed class TrayEntry {
  const TrayEntry();
}

class TraySeparator extends TrayEntry {
  const TraySeparator();
}

class TrayItem extends TrayEntry {
  const TrayItem(this.id, this.label, {this.enabled = true});

  /// What a click on the item is called to the shell.
  final String id;
  final String label;
  final bool enabled;

  static const open = 'open';
  static const toggle = 'toggle';
  static const quit = 'quit';
}

/// What the tray shows: the icon, the tooltip and the menu. A value, so the
/// shell can compare it with the last one and touch the tray only on a change.
class TrayView {
  const TrayView({
    required this.icon,
    required this.tooltip,
    required this.menu,
  });

  final TrayIcon icon;
  final String tooltip;
  final List<TrayEntry> menu;

  /// Two views with the same signature look the same.
  String get signature => [
    icon.name,
    tooltip,
    for (final entry in menu)
      switch (entry) {
        TraySeparator() => '-',
        TrayItem() => '${entry.id}|${entry.label}|${entry.enabled}',
      },
  ].join('\n');
}

/// The longest tooltip of a tray icon Windows shows (127 characters and the
/// end mark).
const _tooltipLimit = 127;

/// The tray for [state]. [canConnect]: a server is selected, so "Connect" has
/// something to connect to.
TrayView trayViewOf(
  AppLocalizations l10n,
  VpnState state, {
  required bool canConnect,
}) {
  final phase = connectionPhaseOf(state);
  final icon = switch (phase) {
    ConnectionPhase.off => TrayIcon.off,
    ConnectionPhase.busy => TrayIcon.busy,
    ConnectionPhase.on => TrayIcon.on,
    ConnectionPhase.error => TrayIcon.error,
  };

  final status = state.when(
    disconnected: () => l10n.statusCompactOff,
    connecting: () => l10n.statusConnectingTitle,
    connected: (server, _, _, _) =>
        '${l10n.statusConnectedTitle} · ${server.displayTitle}',
    disconnecting: () => l10n.statusDisconnectingTitle,
    error: (_) => l10n.statusFailedTitle,
    blocked: (_) => l10n.statusBlockedTitle,
  );
  var tooltip = 'Slipstream · $status';
  if (tooltip.length > _tooltipLimit) {
    tooltip = '${tooltip.substring(0, _tooltipLimit - 1)}…';
  }

  final toggle = state.when(
    disconnected: () =>
        TrayItem(TrayItem.toggle, l10n.trayConnect, enabled: canConnect),
    error: (_) =>
        TrayItem(TrayItem.toggle, l10n.trayConnect, enabled: canConnect),
    connecting: () => TrayItem(TrayItem.toggle, l10n.trayDisconnect),
    connected: (_, _, _, _) => TrayItem(TrayItem.toggle, l10n.trayDisconnect),
    blocked: (_) => TrayItem(TrayItem.toggle, l10n.trayDisconnect),
    disconnecting: () =>
        TrayItem(TrayItem.toggle, l10n.trayDisconnecting, enabled: false),
  );

  return TrayView(
    icon: icon,
    tooltip: tooltip,
    menu: [
      TrayItem(TrayItem.open, l10n.trayOpen),
      const TraySeparator(),
      toggle,
      const TraySeparator(),
      TrayItem(TrayItem.quit, l10n.trayQuit),
    ],
  );
}
