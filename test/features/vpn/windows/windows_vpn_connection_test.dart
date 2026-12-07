import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:slipstream/features/vpn/data/vpn_api.g.dart';
import 'package:slipstream/features/vpn/data/windows/pipe_channel.dart';
import 'package:slipstream/features/vpn/data/windows/service_client.dart';
import 'package:slipstream/features/vpn/data/windows/service_protocol.dart';
import 'package:slipstream/features/vpn/data/windows/system_proxy.dart';
import 'package:slipstream/features/vpn/data/windows/windows_launch_settings.dart';
import 'package:slipstream/features/vpn/data/windows/windows_vpn_connection.dart';

import '../../../helpers/l10n.dart';

class _Call {
  _Call(this.method, this.params);
  final String method;
  final Map<String, Object?> params;
}

/// What happened, service and proxy together, in order.
final timeline = <String>[];

/// The service as the connection sees it: scripted answers, recorded calls.
class FakeService implements ServiceApi, ServiceWatching {
  final calls = <_Call>[];
  final _events = StreamController<WatchEvent>.broadcast();
  var watching = false;

  /// method → answer. A function may throw.
  final answers = <String, Map<String, Object?> Function(Map<String, Object?>)>{};

  var statusState = 'disconnected';

  FakeService() {
    answers['status'] = (_) => {
      'apiVersion': 1,
      'state': statusState,
      'xrayVersion': '26.11.9',
      'commit': 'abc',
      if (statusState == 'connected') 'connectedAtEpochMs': 1700000000000,
    };
    answers['start'] = (_) => {'listenAddr': '127.0.0.1:4242'};
    answers['stop'] = (_) => {};
    answers['import_geo'] = (_) => {'files': ['geosite.dat', 'geoip.dat']};
  }

  List<String> get methods => calls.map((c) => c.method).toList();

  @override
  Future<Map<String, Object?>> call(
    String method, {
    Map<String, Object?> params = const {},
    Duration timeout = const Duration(seconds: 30),
  }) async {
    calls.add(_Call(method, params));
    timeline.add('call:$method');
    final answer = answers[method];
    if (answer == null) throw ServiceException('unknown_method', method);
    return answer(params);
  }

  @override
  ServiceWatching watch() => this;

  @override
  Stream<WatchEvent> get events => _events.stream;

  @override
  void start() => watching = true;

  @override
  Future<void> stop() async => watching = false;

  void emit(String name, Map<String, Object?> data) =>
      _events.add(WatchEventArrived(ServiceEvent(name, data)));

  void lose() => _events.add(
    const WatchLost(ServiceUnavailable(PipeFailure.other, 'gone')),
  );
}

class FakeSettings implements WindowsLaunchSettings {
  @override
  var mode = WindowsConnectionMode.tun;
  @override
  var lanBypass = false;
}

class FakeProxy implements SystemProxy {
  final log = <String>[];
  Object? applyError;

  @override
  Future<void> apply(String address, {required bool bypassLan}) async {
    log.add('apply $address lan=$bypassLan');
    if (applyError != null) throw applyError!;
  }

  @override
  Future<void> restore() async {
    log.add('restore');
    timeline.add('restore');
  }
}

class RecordingEvents implements VpnEventReceiver {
  final statuses = <VpnStatusMessage>[];
  final logs = <VpnLogMessage>[];
  final traffic = <VpnTrafficMessage>[];

  @override
  void onStatusChanged(VpnStatusMessage message) => statuses.add(message);

  @override
  void onLog(VpnLogMessage message) => logs.add(message);

  @override
  void onTraffic(VpnTrafficMessage message) => traffic.add(message);
}

void main() {
  late FakeService service;
  late FakeSettings settings;
  late FakeProxy proxy;
  late RecordingEvents events;
  late WindowsVpnConnection connection;
  var guardHeld = false;
  var releaseOk = true;
  var releases = 0;

  setUp(() {
    timeline.clear();
    service = FakeService();
    settings = FakeSettings();
    proxy = FakeProxy();
    events = RecordingEvents();
    guardHeld = false;
    releaseOk = true;
    releases = 0;
    connection = WindowsVpnConnection(
      service: service,
      events: events,
      settings: settings,
      systemProxy: proxy,
      l10n: () => l10nEn,
      guardHeld: () => guardHeld,
      releaseGuard: () async {
        releases++;
        if (!releaseOk) return false;
        guardHeld = false;
        return true;
      },
    );
  });

  tearDown(() => connection.dispose());

  Future<void> tick() => Future<void>.delayed(const Duration(milliseconds: 10));

  VpnConfigMessage config({
    String? geoDir,
    bool? killSwitch,
    bool? ipv6,
    bool? hijackDns,
  }) => VpnConfigMessage(
    configJson: '{"outbounds":[]}',
    geoAssetDir: geoDir,
    killSwitch: killSwitch,
    ipv6: ipv6,
    hijackDns: hijackDns,
  );

  group('start', () {
    test('asks the service for a tunnel with the switches of the message', () async {
      settings.lanBypass = true;
      final result = await connection.start(
        config(killSwitch: true, ipv6: true, hijackDns: true),
      );

      expect(result.successful, isTrue);
      final start = service.calls.firstWhere((c) => c.method == 'start');
      expect(start.params, {
        'configJson': '{"outbounds":[]}',
        'mode': 'tun',
        'killSwitch': true,
        'ipv6': true,
        'lanBypass': true,
        'hijackDns': true,
      });
      expect(proxy.log, isEmpty, reason: 'a tunnel needs no system proxy');
    });

    test('absent killSwitch is omitted so the service defaults it on in TUN', () async {
      await connection.start(config());
      final start = service.calls.firstWhere((c) => c.method == 'start');
      expect(start.params.containsKey('killSwitch'), isFalse);
      expect(start.params['ipv6'], false);
      expect(start.params['hijackDns'], false);
    });

    test('tells the app the state the service is in after the start', () async {
      service.statusState = 'connected';
      await connection.start(config());
      expect(events.statuses.last.status, VpnStatus.connected);
      expect(events.statuses.last.connectedAtEpochMs, 1700000000000);
    });

    test('System Proxy mode points Windows at the address it gets', () async {
      settings
        ..mode = WindowsConnectionMode.systemProxy
        ..lanBypass = true;
      final result = await connection.start(config());

      expect(result.successful, isTrue);
      expect(
        service.calls.firstWhere((c) => c.method == 'start').params['mode'],
        'system_proxy',
      );
      expect(proxy.log, ['apply 127.0.0.1:4242 lan=true']);
    });

    test('a proxy that cannot be set stops the session again', () async {
      settings.mode = WindowsConnectionMode.systemProxy;
      proxy.applyError = StateError('registry is read only');

      final result = await connection.start(config());

      expect(result.successful, isFalse);
      expect(result.error, l10nEn.windowsProxyNotSet);
      expect(service.methods, contains('stop'));
      expect(proxy.log.last, 'restore');
    });

    group('geo files', () {
      late Directory dir;
      setUp(() => dir = Directory.systemTemp.createTempSync('slip-geo'));
      tearDown(() => dir.deleteSync(recursive: true));

      test('are handed to the service from the folder of the app', () async {
        File('${dir.path}/geosite.dat').writeAsBytesSync([1, 2, 3]);
        File('${dir.path}/geoip.dat').writeAsBytesSync([4, 5]);

        await connection.start(config(geoDir: dir.path));

        final import = service.calls.firstWhere((c) => c.method == 'import_geo');
        expect(import.params, {'dir': dir.path});
        expect(
          service.methods.indexOf('import_geo'),
          lessThan(service.methods.indexOf('start')),
        );
      });

      test('are not handed over again while they stay the same', () async {
        File('${dir.path}/geosite.dat').writeAsBytesSync([1, 2, 3]);
        File('${dir.path}/geoip.dat').writeAsBytesSync([4, 5]);

        await connection.start(config(geoDir: dir.path));
        await connection.start(config(geoDir: dir.path));

        expect(service.methods.where((m) => m == 'import_geo'), hasLength(1));
      });

      test('are handed over again after they changed', () async {
        File('${dir.path}/geosite.dat').writeAsBytesSync([1, 2, 3]);
        File('${dir.path}/geoip.dat').writeAsBytesSync([4, 5]);
        await connection.start(config(geoDir: dir.path));

        File('${dir.path}/geoip.dat').writeAsBytesSync([4, 5, 6, 7]);
        await connection.start(config(geoDir: dir.path));

        expect(service.methods.where((m) => m == 'import_geo'), hasLength(2));
      });

      test('a folder without them is not offered', () async {
        await connection.start(config(geoDir: dir.path));
        expect(service.methods, isNot(contains('import_geo')));
      });

      test('a refusal does not stop the connection', () async {
        File('${dir.path}/geosite.dat').writeAsBytesSync([1]);
        File('${dir.path}/geoip.dat').writeAsBytesSync([1]);
        service.answers['import_geo'] = (_) =>
            throw const ServiceException('geo_failed', 'not a geo file');

        final result = await connection.start(config(geoDir: dir.path));

        expect(result.successful, isTrue);
        expect(service.methods, contains('start'));
      });
    });

    group('failures become the text of the error', () {
      test('the service is not there', () async {
        service.answers['status'] = (_) => throw const ServiceUnavailable(
          PipeFailure.notFound,
          'no pipe',
        );
        service.answers['start'] = service.answers['status']!;
        final result = await connection.start(config());
        expect(result.successful, isFalse);
        expect(result.error, l10nEn.windowsServiceNotRunning);
      });

      test('a session is running already', () async {
        service.answers['start'] = (_) =>
            throw const ServiceException('busy', 'a session is already running');
        final result = await connection.start(config());
        expect(result.error, l10nEn.windowsBusy);
      });

      test('the core refuses: its own words are shown', () async {
        service.answers['start'] = (_) => throw const ServiceException(
          'start_failed',
          'the config has no outbound',
        );
        final result = await connection.start(config());
        expect(result.successful, isFalse);
        expect(result.error, 'the config has no outbound');
      });

      test('the error is in the language of the app', () async {
        final russian = WindowsVpnConnection(
          service: service,
          events: events,
          settings: settings,
          systemProxy: proxy,
          l10n: () => l10nRu,
        );
        addTearDown(russian.dispose);
        service.answers['start'] = (_) =>
            throw const ServiceException('busy', 'x');
        final result = await russian.start(config());
        expect(result.error, l10nRu.windowsBusy);
      });
    });
  });

  group('stop', () {
    test('takes the proxy back before it stops the service', () async {
      settings.mode = WindowsConnectionMode.systemProxy;
      await connection.start(config());
      proxy.log.clear();
      timeline.clear();

      final result = await connection.stop();

      expect(result.successful, isTrue);
      // The order is the point: programs must not be left pointing at a port
      // that is about to close.
      expect(timeline.take(2), ['restore', 'call:stop']);
    });

    test('with the service gone and no persistent guard it emits disconnected', () async {
      service.answers['stop'] = (_) => throw const ServiceUnavailable(
        PipeFailure.notFound,
        'gone',
      );
      final result = await connection.stop();
      expect(result.successful, isTrue);
      expect(proxy.log, ['restore']);
      expect(events.statuses.last.status, VpnStatus.disconnected);
    });

    test('with the service gone under the guard the stop releases it', () async {
      service.statusState = 'connected';
      service.answers['status'] = (_) => {
        'apiVersion': 1,
        'state': 'connected',
        'mode': 'tun',
        'killSwitch': true,
      };
      await connection.start(config(killSwitch: true));
      guardHeld = true;
      events.statuses.clear();

      service.answers['stop'] = (_) => throw const ServiceUnavailable(
        PipeFailure.notFound,
        'gone',
      );
      final result = await connection.stop();
      expect(result.successful, isTrue);
      expect(releases, 1);
      expect(guardHeld, isFalse);
      expect(events.statuses.last.status, VpnStatus.disconnected);
    });

    test('a refused release stays blocked with the app\'s own text', () async {
      service.statusState = 'connected';
      service.answers['status'] = (_) => {
        'apiVersion': 1,
        'state': 'connected',
        'mode': 'tun',
        'killSwitch': true,
      };
      await connection.start(config(killSwitch: true));
      guardHeld = true;
      releaseOk = false;
      events.statuses.clear();

      service.answers['stop'] = (_) => throw const ServiceUnavailable(
        PipeFailure.notFound,
        'gone',
      );
      final result = await connection.stop();
      expect(result.successful, isFalse);
      expect(result.error, l10nEn.windowsGuardReleaseFailed);
      expect(events.statuses, isEmpty);
    });

    test('a guard on disk is enough to stop the app from claiming stopped', () async {
      guardHeld = true;
      service.answers['stop'] = (_) => throw const ServiceUnavailable(
        PipeFailure.notFound,
        'gone',
      );
      final result = await connection.stop();
      expect(result.successful, isTrue);
      expect(releases, 1);
      expect(events.statuses.last.status, VpnStatus.disconnected);
    });

    test('a refusal of the service is an error', () async {
      service.answers['stop'] = (_) =>
          throw const ServiceException('stop_failed', 'adapter is busy');
      final result = await connection.stop();
      expect(result.successful, isFalse);
      expect(result.error, 'adapter is busy');
    });
  });

  group('the answers that need no service', () {
    test('nothing of the Android bridge applies', () async {
      expect(await connection.geoAssetDir(), isNull);
      expect(await connection.localProxy(), isNull);
      expect(await connection.privateDnsStrict(), isFalse);
      await connection.saveLaunch(config()); // does nothing, does not throw
      expect(service.calls, isEmpty);
    });

    test('the version of xray is the one the service reports', () async {
      expect(await connection.xrayCoreVersion(), '26.11.9');
    });

    test('no version while the service is away', () async {
      service.answers['status'] = (_) => throw const ServiceUnavailable(
        PipeFailure.notFound,
        'gone',
      );
      expect(await connection.xrayCoreVersion(), '');
    });

    test('the permission is the service answering', () async {
      expect(await connection.vpnPermissionGranted(), isTrue);
      service.answers['status'] = (_) => throw const ServiceUnavailable(
        PipeFailure.accessDenied,
        'no',
      );
      expect(await connection.vpnPermissionGranted(), isFalse);
    });
  });

  group('getStatus', () {
    test('maps the state of the service', () async {
      service.statusState = 'connected';
      final status = await connection.getStatus();
      expect(status.status, VpnStatus.connected);
      expect(status.connectedAtEpochMs, 1700000000000);
    });

    test('knows every state the service has', () async {
      for (final entry in {
        'disconnected': VpnStatus.disconnected,
        'connecting': VpnStatus.connecting,
        'connected': VpnStatus.connected,
        'disconnecting': VpnStatus.disconnecting,
        'error': VpnStatus.error,
        'blocked': VpnStatus.blocked,
      }.entries) {
        service.statusState = entry.key;
        expect((await connection.getStatus()).status, entry.value);
      }
    });

    test('a service that is not there is just disconnected', () async {
      service.answers['status'] = (_) => throw const ServiceUnavailable(
        PipeFailure.notFound,
        'gone',
      );
      expect((await connection.getStatus()).status, VpnStatus.disconnected);
    });

    test('a service gone under the guard is blocked, not idle', () async {
      guardHeld = true;
      service.answers['status'] = (_) => throw const ServiceUnavailable(
        PipeFailure.notFound,
        'gone',
      );
      final status = await connection.getStatus();
      expect(status.status, VpnStatus.blocked);
      expect(status.error, l10nEn.statusBlockedService);
    });

    test('a failure that leaves the block up is blocked, not failed', () async {
      // A start or a stop that failed with the kill switch's rules in place:
      // only "blocked" offers the way out (the ring, the tray, Quit).
      service.answers['status'] = (_) => {
        'apiVersion': 1,
        'state': 'error',
        'mode': 'tun',
        'killSwitch': true,
        'error': 'the server did not answer',
      };
      final status = await connection.getStatus();
      expect(status.status, VpnStatus.blocked);
      expect(status.error, 'the server did not answer');
    });

    test('a service of another protocol version is an error', () async {
      service.answers['status'] = (_) => {'apiVersion': 7, 'state': 'disconnected'};
      final status = await connection.getStatus();
      expect(status.status, VpnStatus.error);
      expect(status.error, l10nEn.windowsServiceOtherVersion);
    });
  });

  group('events of the service', () {
    setUp(() async {
      connection.listen();
      await tick();
    });

    test('are watched once listen is called', () {
      expect(service.watching, isTrue);
    });

    test('status goes to the app', () async {
      service.emit('status', {
        'state': 'connected',
        'connectedAtEpochMs': 5,
        'error': '',
      });
      await tick();
      expect(events.statuses.single.status, VpnStatus.connected);
      expect(events.statuses.single.connectedAtEpochMs, 5);
    });

    test('an error state carries its text', () async {
      service.emit('status', {'state': 'error', 'error': 'wintun is missing'});
      await tick();
      expect(events.statuses.single.status, VpnStatus.error);
      expect(events.statuses.single.error, 'wintun is missing');
    });

    test('an error that holds the block arrives as blocked', () async {
      service.emit('status', {
        'state': 'error',
        'mode': 'tun',
        'killSwitch': true,
        'error': 'the server did not answer',
      });
      await tick();
      expect(events.statuses.single.status, VpnStatus.blocked);
      expect(events.statuses.single.error, 'the server did not answer');
    });

    test('the core\'s words for a dead tunnel come out in the app language', () async {
      for (final state in ['error', 'blocked']) {
        events.statuses.clear();
        service.emit('status', {
          'state': state,
          'error': 'the TUN device stopped delivering packets',
        });
        await tick();
        expect(events.statuses.single.error, l10nEn.windowsTunnelStopped, reason: state);
      }
    });

    test('so does the status that is asked for', () async {
      service.answers['status'] = (_) => {
        'apiVersion': 1,
        'state': 'error',
        'error': 'the packet source stopped delivering packets',
      };
      final status = await connection.getStatus();
      expect(status.error, l10nEn.windowsTunnelStopped);
    });

    test('a lost pipe under the guard says blocked, not failed', () async {
      service.emit('status', {
        'state': 'connected',
        'mode': 'tun',
        'killSwitch': true,
      });
      await tick();
      events.statuses.clear();
      guardHeld = true;
      service.lose();
      await tick();
      expect(events.statuses.single.status, VpnStatus.blocked);
      expect(events.statuses.single.error, l10nEn.windowsServiceLost);
    });

    test('log and traffic go to the app', () async {
      service.emit('log', {
        'level': 'info',
        'message': 'hello',
        'source': 'xray',
        'timestampMs': 9,
      });
      service.emit('traffic', {
        'uplinkBytes': 10,
        'downlinkBytes': 20,
        'memoryBytes': 30,
      });
      await tick();
      expect(events.logs.single.message, 'hello');
      expect(events.logs.single.timestampMs, 9);
      expect(events.traffic.single.downlinkBytes, 20);
      expect(events.traffic.single.memoryBytes, 30);
    });

    test('a traffic event with no memory number has none', () async {
      service.emit('traffic', {'uplinkBytes': 1, 'downlinkBytes': 2});
      await tick();
      expect(events.traffic.single.memoryBytes, isNull);
    });

    test('a lost tunnel is written to the log of the core', () async {
      service.emit('tunnel_lost', {'reason': 'adapter removed'});
      await tick();
      expect(events.logs.single.message, contains('adapter removed'));
      expect(events.logs.single.level, 'warning');
    });

    test('things it does not know are ignored', () async {
      service.emit('something_new', {'a': 1});
      service.emit('status', {'state': 'on_fire'});
      service.emit('traffic', {'uplinkBytes': 'many'});
      await tick();
      expect(events.statuses, isEmpty);
      expect(events.traffic, isEmpty);
    });

    test('the proxy is taken back when the session is over', () async {
      for (final state in ['disconnected', 'error', 'blocked']) {
        proxy.log.clear();
        service.emit('status', {'state': state});
        await tick();
        expect(proxy.log, ['restore'], reason: state);
      }
    });

    test('the proxy stays while the session is up', () async {
      service.emit('status', {'state': 'connected'});
      service.emit('status', {'state': 'connecting'});
      await tick();
      expect(proxy.log, isEmpty);
    });

    test('losing the service while connected without kill switch is an error and frees the proxy', () async {
      service.emit('status', {'state': 'connected'});
      await tick();
      events.statuses.clear();

      service.lose();
      await tick();

      expect(events.statuses.single.status, VpnStatus.error);
      expect(events.statuses.single.error, l10nEn.windowsServiceLost);
      expect(proxy.log, ['restore']);
    });

    test('losing the service under a protected TUN session reports blocked while the WFP guard holds traffic', () async {
      service.emit('status', {
        'state': 'connected',
        'mode': 'tun',
        'killSwitch': true,
      });
      await tick();
      events.statuses.clear();

      service.lose();
      await tick();

      expect(events.statuses.single.status, VpnStatus.blocked);
      expect(events.statuses.single.error, l10nEn.windowsServiceLost);
    });

    test('losing the service while disconnected says nothing', () async {
      service.emit('status', {'state': 'disconnected'});
      await tick();
      events.statuses.clear();
      proxy.log.clear();

      service.lose();
      await tick();

      expect(events.statuses, isEmpty);
    });

    test('a service that came back tells its state again', () async {
      service.emit('status', {'state': 'connected'});
      service.lose();
      await tick();
      service.emit('status', {'state': 'connected', 'connectedAtEpochMs': 8});
      await tick();
      expect(events.statuses.last.status, VpnStatus.connected);
    });
  });

  group('after the app was killed in System Proxy mode', () {
    test('the proxy is put back if the service is not there', () async {
      service.answers['status'] = (_) => throw const ServiceUnavailable(
        PipeFailure.notFound,
        'gone',
      );
      await connection.recoverProxy();
      expect(proxy.log, ['restore']);
    });

    test('the proxy is put back if no session runs', () async {
      await connection.recoverProxy();
      expect(proxy.log, ['restore']);
    });

    test('the proxy stays if its session still runs', () async {
      service.statusState = 'connected';
      service.answers['status'] = (_) => {
        'apiVersion': 1,
        'state': 'connected',
        'mode': 'system_proxy',
      };
      await connection.recoverProxy();
      expect(proxy.log, isEmpty);
    });

    test('a tunnel session has nothing to do with the proxy', () async {
      service.answers['status'] = (_) => {
        'apiVersion': 1,
        'state': 'connected',
        'mode': 'tun',
      };
      await connection.recoverProxy();
      expect(proxy.log, ['restore']);
    });
  });
}
