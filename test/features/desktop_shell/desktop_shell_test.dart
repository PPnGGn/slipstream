import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:slipstream/core/models/vpn_server/vpn_server.dart';
import 'package:slipstream/core/service/vpn_service/vpn_service_cubit.dart';
import 'package:slipstream/features/desktop_shell/data/tray_view.dart';
import 'package:slipstream/features/desktop_shell/presentation/desktop_shell.dart';

import '../../helpers/l10n.dart';

VpnServer server() => const VpnServer(
  id: 'a',
  subscriptionId: 's',
  countryCode: 'NL',
  title: 'Amsterdam',
  configJson: '{}',
);

class FakeVpn implements ShellVpn {
  FakeVpn(this.state, [this.selectedServer]);

  @override
  VpnState state;
  @override
  VpnServer? selectedServer;

  final _states = StreamController<VpnState>.broadcast();
  final _selected = StreamController<VpnServer?>.broadcast();
  final calls = <String>[];

  /// What a disconnect leads to.
  VpnState afterDisconnect = const VpnState.disconnected();
  var disconnectEnds = true;

  @override
  Stream<VpnState> get states => _states.stream;
  @override
  Stream<VpnServer?> get selectedServers => _selected.stream;

  void emit(VpnState next) {
    state = next;
    _states.add(next);
  }

  void select(VpnServer? next) {
    selectedServer = next;
    _selected.add(next);
  }

  @override
  Future<void> connect(VpnServer server) async => calls.add('connect ${server.id}');

  @override
  Future<void> disconnect() async {
    calls.add('disconnect');
    if (disconnectEnds) emit(afterDisconnect);
  }
}

class FakeTray implements TrayPort {
  final shown = <TrayView>[];
  final _menu = StreamController<String>.broadcast();
  final _icon = StreamController<void>.broadcast();

  @override
  Future<void> show(TrayView view) async => shown.add(view);

  @override
  Stream<String> get menuClicks => _menu.stream;
  @override
  Stream<void> get iconClicks => _icon.stream;

  var removed = 0;

  @override
  Future<void> remove() async => removed++;

  void clickMenu(String id) => _menu.add(id);
  void clickIcon() => _icon.add(null);
}

class FakeWindow implements WindowPort {
  final calls = <String>[];
  final _close = StreamController<void>.broadcast();

  @override
  Future<void> show() async => calls.add('show');
  @override
  Future<void> hide() async => calls.add('hide');
  @override
  Future<void> exit() async => calls.add('exit');
  @override
  Stream<void> get closeRequests => _close.stream;

  void askToClose() => _close.add(null);
}

void main() {
  late FakeVpn vpn;
  late FakeTray tray;
  late FakeWindow window;
  late DesktopShell shell;

  Future<void> start({VpnState? state, VpnServer? selected}) async {
    vpn = FakeVpn(state ?? const VpnState.disconnected(), selected);
    tray = FakeTray();
    window = FakeWindow();
    shell = DesktopShell(
      vpn: vpn,
      tray: tray,
      window: window,
      l10n: () => l10nEn,
      quitWait: const Duration(milliseconds: 50),
    );
    await shell.init();
  }

  tearDown(() => shell.dispose());

  Future<void> tick() => Future<void>.delayed(const Duration(milliseconds: 10));

  test('init shows the tray for the state it finds', () async {
    await start(state: VpnState.connected(server(), connectedAt: DateTime(2026)));
    expect(tray.shown, hasLength(1));
    expect(tray.shown.single.icon, TrayIcon.on);
  });

  test('the tray follows the connection', () async {
    await start();
    vpn.emit(const VpnState.connecting());
    await tick();
    expect(tray.shown.last.icon, TrayIcon.busy);
    vpn.emit(const VpnState.error('x'));
    await tick();
    expect(tray.shown.last.icon, TrayIcon.error);
  });

  test('the tray is not touched when nothing on it changed', () async {
    await start();
    vpn.emit(const VpnState.disconnected()); // the same again
    vpn.emit(const VpnState.disconnected());
    await tick();
    expect(tray.shown, hasLength(1));
  });

  test('picking a server turns Connect on', () async {
    await start();
    TrayItem toggle(TrayView v) =>
        v.menu.whereType<TrayItem>().firstWhere((e) => e.id == TrayItem.toggle);
    expect(toggle(tray.shown.last).enabled, isFalse);
    vpn.select(server());
    await tick();
    expect(toggle(tray.shown.last).enabled, isTrue);
  });

  test('refresh redraws in the language of the moment', () async {
    var l10n = l10nEn;
    vpn = FakeVpn(const VpnState.disconnected(), server());
    tray = FakeTray();
    window = FakeWindow();
    shell = DesktopShell(
      vpn: vpn,
      tray: tray,
      window: window,
      l10n: () => l10n,
    );
    await shell.init();
    l10n = l10nRu;
    await shell.refresh();
    final toggle = tray.shown.last.menu
        .whereType<TrayItem>()
        .firstWhere((e) => e.id == TrayItem.toggle);
    expect(toggle.label, l10nRu.trayConnect);
  });

  group('the window', () {
    test('closing it hides it: the VPN goes on', () async {
      await start(state: VpnState.connected(server(), connectedAt: DateTime(2026)));
      window.askToClose();
      await tick();
      expect(window.calls, ['hide']);
      expect(vpn.calls, isEmpty);
    });

    test('a click on the icon brings it back', () async {
      await start();
      tray.clickIcon();
      await tick();
      expect(window.calls, ['show']);
    });

    test('so does "Open" in the menu', () async {
      await start();
      tray.clickMenu(TrayItem.open);
      await tick();
      expect(window.calls, ['show']);
    });
  });

  group('the switch in the menu', () {
    test('connects the selected server', () async {
      await start(selected: server());
      tray.clickMenu(TrayItem.toggle);
      await tick();
      expect(vpn.calls, ['connect a']);
    });

    test('with no server picked it does nothing', () async {
      await start();
      tray.clickMenu(TrayItem.toggle);
      await tick();
      expect(vpn.calls, isEmpty);
    });

    test('disconnects what runs', () async {
      await start(
        state: VpnState.connected(server(), connectedAt: DateTime(2026)),
        selected: server(),
      );
      tray.clickMenu(TrayItem.toggle);
      await tick();
      expect(vpn.calls, ['disconnect']);
    });

    test('while it disconnects a click does nothing', () async {
      await start(state: const VpnState.disconnecting(), selected: server());
      tray.clickMenu(TrayItem.toggle);
      await tick();
      expect(vpn.calls, isEmpty);
    });
  });

  group('quit', () {
    test('ends the app at once when nothing runs', () async {
      await start();
      tray.clickMenu(TrayItem.quit);
      await tick();
      expect(vpn.calls, isEmpty);
      expect(window.calls, ['exit']);
      expect(tray.removed, 1, reason: 'no icon is left behind in the tray');
    });

    test('a second Quit while the first waits does nothing more', () async {
      await start();
      tray.clickMenu(TrayItem.quit);
      tray.clickMenu(TrayItem.quit);
      await tick();
      expect(window.calls, ['exit']);
    });

    test('disconnects first, then ends the app', () async {
      await start(state: VpnState.connected(server(), connectedAt: DateTime(2026)));
      tray.clickMenu(TrayItem.quit);
      await tick();
      expect(vpn.calls, ['disconnect']);
      expect(window.calls, ['exit']);
    });

    test('does not wait for ever for a disconnect that does not end', () async {
      await start(state: VpnState.connected(server(), connectedAt: DateTime(2026)));
      vpn.disconnectEnds = false;
      tray.clickMenu(TrayItem.quit);
      await Future<void>.delayed(const Duration(milliseconds: 150));
      expect(window.calls, ['exit']);
    });

    test('a failed disconnect still ends the app', () async {
      await start(state: VpnState.connected(server(), connectedAt: DateTime(2026)));
      vpn.afterDisconnect = const VpnState.error('adapter busy');
      tray.clickMenu(TrayItem.quit);
      await tick();
      expect(window.calls, ['exit']);
    });
  });
}
