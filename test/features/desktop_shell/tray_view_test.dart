import 'package:flutter_test/flutter_test.dart';
import 'package:slipstream/core/models/vpn_server/vpn_server.dart';
import 'package:slipstream/core/service/vpn_service/vpn_service_cubit.dart';
import 'package:slipstream/features/desktop_shell/data/tray_view.dart';

import '../../helpers/l10n.dart';

VpnServer server([String title = 'Amsterdam']) => VpnServer(
  id: 'a',
  subscriptionId: 's',
  countryCode: 'NL',
  title: title,
  configJson: '{}',
);

void main() {
  TrayView view(VpnState state, {bool canConnect = true}) =>
      trayViewOf(l10nEn, state, canConnect: canConnect);

  TrayItem entry(TrayView v, String id) =>
      v.menu.whereType<TrayItem>().firstWhere((e) => e.id == id);

  group('icon', () {
    test('follows the connection', () {
      expect(view(const VpnState.disconnected()).icon, TrayIcon.off);
      expect(view(const VpnState.connecting()).icon, TrayIcon.busy);
      expect(view(const VpnState.disconnecting()).icon, TrayIcon.busy);
      expect(
        view(VpnState.connected(server(), connectedAt: DateTime(2026))).icon,
        TrayIcon.on,
      );
      expect(view(const VpnState.error('x')).icon, TrayIcon.error);
      expect(view(const VpnState.blocked('x')).icon, TrayIcon.error);
    });
  });

  group('tooltip', () {
    test('names the app and what it is doing', () {
      expect(
        view(const VpnState.connecting()).tooltip,
        contains('Slipstream'),
      );
      expect(
        view(VpnState.connected(server(), connectedAt: DateTime(2026))).tooltip,
        allOf(contains('Connected'), contains('Amsterdam')),
      );
    });

    test('stays within what the tray shows (127 characters)', () {
      final tooltip = view(
        VpnState.connected(server('x' * 400), connectedAt: DateTime(2026)),
      ).tooltip;
      expect(tooltip.length, lessThanOrEqualTo(127));
    });
  });

  group('menu', () {
    test('is: open, the switch, quit', () {
      final ids = view(const VpnState.disconnected()).menu
          .whereType<TrayItem>()
          .map((e) => e.id);
      expect(ids, [TrayItem.open, TrayItem.toggle, TrayItem.quit]);
    });

    test('offers Connect when nothing runs', () {
      final toggle = entry(view(const VpnState.disconnected()), TrayItem.toggle);
      expect(toggle.label, 'Connect');
      expect(toggle.enabled, isTrue);
    });

    test('without a server there is nothing to connect to', () {
      final toggle = entry(
        view(const VpnState.disconnected(), canConnect: false),
        TrayItem.toggle,
      );
      expect(toggle.enabled, isFalse);
    });

    test('offers Disconnect while it connects, runs or holds the traffic', () {
      for (final state in [
        const VpnState.connecting(),
        VpnState.connected(server(), connectedAt: DateTime(2026)),
        const VpnState.blocked('x'),
      ]) {
        final toggle = entry(view(state, canConnect: false), TrayItem.toggle);
        expect(toggle.label, 'Disconnect', reason: '$state');
        expect(toggle.enabled, isTrue, reason: '$state');
      }
    });

    test('while it disconnects the switch waits', () {
      final toggle = entry(view(const VpnState.disconnecting()), TrayItem.toggle);
      expect(toggle.label, 'Disconnecting…');
      expect(toggle.enabled, isFalse);
    });

    test('after a failure it offers Connect again', () {
      final toggle = entry(view(const VpnState.error('x')), TrayItem.toggle);
      expect(toggle.label, 'Connect');
    });

    test('quit and open are always there', () {
      for (final state in [
        const VpnState.disconnected(),
        const VpnState.disconnecting(),
        const VpnState.error('x'),
      ]) {
        expect(entry(view(state), TrayItem.quit).enabled, isTrue);
        expect(entry(view(state), TrayItem.open).enabled, isTrue);
      }
    });

    test('speaks the language it is given', () {
      final toggle = trayViewOf(
        l10nRu,
        const VpnState.disconnected(),
        canConnect: true,
      ).menu.whereType<TrayItem>().firstWhere((e) => e.id == TrayItem.toggle);
      expect(toggle.label, l10nRu.trayConnect);
    });
  });
}
