import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:slipstream/core/models/vpn_server/vpn_server.dart';
import 'package:slipstream/core/service/vpn_service/vpn_service_cubit.dart';
import 'package:slipstream/features/ping/data/ping_gate.dart';
import 'package:slipstream/features/ping/data/ping_settings_store.dart';
import 'package:slipstream/features/ping/data/ping_target_resolver.dart';
import 'package:slipstream/features/ping/domain/contracts/host_resolver.dart';
import 'package:slipstream/features/ping/domain/contracts/server_pinger.dart';
import 'package:slipstream/features/ping/domain/entities/ping_attempt_result.dart';
import 'package:slipstream/features/ping/domain/entities/ping_target.dart';
import 'package:slipstream/features/ping/domain/usecases/measure_ping_use_case.dart';
import 'package:slipstream/features/ping/presentation/ping_cubit.dart';
import 'package:slipstream/features/ping/presentation/ping_entry.dart';
import 'package:slipstream/features/vpn/data/windows/windows_launch_settings.dart';

VpnServer server(String id) => VpnServer(
  id: id,
  subscriptionId: 's',
  countryCode: 'NL',
  title: id,
  configJson: '{}',
);

final connected = VpnState.connected(server('a'), connectedAt: DateTime(2026));

class _Targets extends Fake implements PingTargetResolver {
  @override
  PingTarget? resolve(VpnServer server) =>
      PingTarget(host: server.title, port: 443, probe: PingProbe.tcp);
}

class _Resolver implements HostResolver {
  @override
  Future<List<InternetAddress>> resolve(String host) async => [
    InternetAddress('10.0.0.1'),
  ];
}

/// Answers 40 ms at once until [hold] is called; from then on every answer
/// waits for [release].
class _Pinger implements ServerPinger {
  Completer<void>? _held;

  void hold() => _held = Completer<void>();
  void release() => _held?.complete();

  @override
  Future<PingAttemptResult> ping({
    required PingTarget target,
    required InternetAddress address,
    required Duration timeout,
  }) async {
    await _held?.future;
    return const PingAttemptSuccess(40);
  }
}

class _Gate implements PingGate {
  @override
  var allowed = true;
}

void main() {
  group('shouldPingServers', () {
    bool should(
      TargetPlatform platform,
      VpnState vpn, [
      WindowsConnectionMode mode = WindowsConnectionMode.tun,
    ]) => shouldPingServers(platform: platform, vpn: vpn, windowsMode: mode);

    test('on Windows a tunnel of our own would answer the handshake itself', () {
      for (final state in [
        connected,
        const VpnState.connecting(),
        const VpnState.blocked('x'),
      ]) {
        expect(should(TargetPlatform.windows, state), isFalse, reason: '$state');
      }
    });

    test('on Windows with nothing up it pings', () {
      for (final state in [
        const VpnState.disconnected(),
        const VpnState.disconnecting(),
        const VpnState.error('x'),
      ]) {
        expect(should(TargetPlatform.windows, state), isTrue, reason: '$state');
      }
    });

    test('the system proxy mode does not catch the sockets of the app', () {
      expect(
        should(
          TargetPlatform.windows,
          connected,
          WindowsConnectionMode.systemProxy,
        ),
        isTrue,
      );
    });

    test('on the phones the app is outside its own tunnel: always', () {
      expect(should(TargetPlatform.android, connected), isTrue);
      expect(should(TargetPlatform.iOS, connected), isTrue);
    });
  });

  group('PingCubit with a gate', () {
    late _Gate gate;
    late _Pinger pinger;
    late PingCubit cubit;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      gate = _Gate();
      pinger = _Pinger();
      cubit = PingCubit(
        MeasurePingUseCase(pinger, pinger, _Resolver()),
        _Targets(),
        PingSettingsStore(await SharedPreferences.getInstance()),
        gate,
      );
    });

    test('an open gate changes nothing', () async {
      await cubit.runForServers([server('a')]);
      expect(cubit.state.entries['a']?.status, PingRunStatus.measured);
      expect(cubit.state.entries['a']?.latencyMs, 40);
    });

    test('a closed gate: no run, nothing on the screen changes', () async {
      gate.allowed = false;
      await cubit.runForServers([server('a'), server('b')]);
      expect(cubit.state.entries, isEmpty);
      expect(cubit.state.isRunning, isFalse);
    });

    test('the number from before the tunnel stays', () async {
      await cubit.runForServers([server('a')]);
      gate.allowed = false;
      await cubit.runForServers([server('a')]);
      expect(cubit.state.entries['a']?.latencyMs, 40);
      expect(cubit.state.entries['a']?.status, PingRunStatus.measured);
    });

    test('after the gate opens a run starts again', () async {
      gate.allowed = false;
      await cubit.runForServers([server('a')]);
      gate.allowed = true;
      await cubit.runForServers([server('a')]);
      expect(cubit.state.entries['a']?.latencyMs, 40);
    });

    test('a tunnel that comes up mid-run drops the answers (they would be ~0 ms)', () async {
      pinger.hold();
      final run = cubit.runForServers([server('q')]);
      await Future<void>.delayed(const Duration(milliseconds: 10));
      gate.allowed = false; // the tunnel comes up while the probe is out
      pinger.release();
      await run;

      // No earlier number for `q`: nothing is shown, not a false answer, and
      // no placeholder is left pulsing.
      final entry = cubit.state.entries['q'];
      expect(entry?.latencyMs, isNull);
      expect(entry == null || entry.status == PingRunStatus.notTested, isTrue);
      expect(cubit.state.isRunning, isFalse);
    });

    test('the same mid-run for a server that had a number: the number stays', () async {
      await cubit.runForServers([server('a')]);
      expect(cubit.state.entries['a']?.latencyMs, 40);

      pinger.hold();
      final run = cubit.runForServers([server('a')]);
      await Future<void>.delayed(const Duration(milliseconds: 10));
      gate.allowed = false;
      pinger.release();
      await run;

      expect(cubit.state.entries['a']?.latencyMs, 40);
      expect(cubit.state.entries['a']?.status, PingRunStatus.measured);
      expect(cubit.state.isRunning, isFalse);
    });

    test('servers not yet reached when the tunnel comes up are left alone', () async {
      // 12 servers, 8 probes at a time: the last four wait for a slot.
      pinger.hold();
      final servers = [for (var i = 0; i < 12; i++) server('s$i')];
      final run = cubit.runForServers(servers);
      await Future<void>.delayed(const Duration(milliseconds: 10));
      gate.allowed = false;
      pinger.release();
      await run;

      for (final s in servers) {
        final entry = cubit.state.entries[s.id];
        expect(
          entry == null || entry.status == PingRunStatus.notTested,
          isTrue,
          reason: '${s.id}: ${entry?.status}',
        );
      }
      expect(cubit.state.isRunning, isFalse);
    });
  });
}
