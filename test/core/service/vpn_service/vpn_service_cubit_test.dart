import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:slipstream/core/models/result.dart';
import 'package:slipstream/core/models/vpn_server/vpn_server.dart';
import 'package:slipstream/core/service/vpn_service/vpn_service_cubit.dart';
import 'package:slipstream/features/vpn/data/vpn_api.g.dart';
import 'package:slipstream/features/vpn/data/vpn_repository.dart';
import 'package:slipstream/features/vpn/data/vpn_session_store.dart';
import 'package:talker_flutter/talker_flutter.dart';

import '../../../features/subscriptions/reality_fixtures.dart';

/// Only what the cubit calls. A Fake throws on anything else, so a new
/// dependency of the cubit shows up here instead of passing unnoticed.
class _FakeRepository extends Fake implements VpnRepository {
  final statusController = StreamController<VpnStatusMessage>.broadcast();
  var startCalls = 0;
  var stopCalls = 0;

  @override
  Stream<VpnStatusMessage> get status => statusController.stream;

  @override
  Stream<VpnTrafficMessage> get traffic => const Stream.empty();

  /// What getStatus answers; a test swaps it to hold or break the first read.
  Future<VpnStatusMessage> Function() onGetStatus = () async =>
      VpnStatusMessage(status: VpnStatus.disconnected);

  @override
  Future<VpnStatusMessage> getStatus() => onGetStatus();

  /// What start answers; a test swaps it to fail, or to let the native side
  /// speak before the answer arrives.
  Future<Result<void>> Function() onStart = () async => const Success(null);

  @override
  Future<Result<void>> start(VpnServer server) {
    startCalls++;
    return onStart();
  }

  Result<void> stopResult = const Success(null);

  @override
  Future<Result<void>> stop() async {
    stopCalls++;
    return stopResult;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const amsterdam = VpnServer(
    id: 'ams',
    subscriptionId: 'nebula',
    countryCode: 'NL',
    title: 'Amsterdam',
    configJson: '{}',
  );

  late _FakeRepository repository;
  late VpnServiceCubit cubit;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    repository = _FakeRepository();
    cubit = VpnServiceCubit(
      repository: repository,
      sessionStore: VpnSessionStore(await SharedPreferences.getInstance()),
      talker: Talker(),
    );
    addTearDown(cubit.close);
    await Future<void>.delayed(Duration.zero);
  });

  Future<void> native(VpnStatus status, {String? error}) async {
    repository.statusController.add(
      VpnStatusMessage(status: status, error: error),
    );
    await Future<void>.delayed(Duration.zero);
  }

  group('a server that cannot connect', () {
    // The core would refuse its config. Refusing it here, before anything is
    // stopped, keeps a working tunnel (or the kill switch's hold) untouched.
    test('is not started', () async {
      await cubit.connect(realityServerWithoutKey());

      expect(repository.startCalls, 0);
      expect(cubit.state, const VpnState.disconnected());
    });

    test('does not stop the tunnel that runs', () async {
      repository.statusController.add(
        VpnStatusMessage(status: VpnStatus.blocked, error: 'x'),
      );
      await Future<void>.delayed(Duration.zero);

      await cubit.connect(realityServerWithoutKey());

      expect(repository.stopCalls, 0);
      expect(repository.startCalls, 0);
      expect(cubit.state, const VpnState.blocked('x'));
    });

    test('does not take part in switching the server', () async {
      repository.statusController.add(
        VpnStatusMessage(status: VpnStatus.blocked, error: 'x'),
      );
      await Future<void>.delayed(Duration.zero);

      cubit.switchServerIfActive(realityServerWithoutKey());
      await Future<void>.delayed(Duration.zero);

      expect(repository.startCalls, 0);
    });
  });

  group('firstSync', () {
    // A cubit whose first status read the test controls.
    Future<VpnServiceCubit> built(_FakeRepository repo) async {
      final c = VpnServiceCubit(
        repository: repo,
        sessionStore: VpnSessionStore(await SharedPreferences.getInstance()),
        talker: Talker(),
      );
      addTearDown(c.close);
      return c;
    }

    test('is not done until the first native status is read', () async {
      final gate = Completer<VpnStatusMessage>();
      final repo = _FakeRepository()..onGetStatus = () => gate.future;
      final c = await built(repo);

      var done = false;
      unawaited(c.firstSync.then((_) => done = true));
      await Future<void>.delayed(Duration.zero);
      expect(done, isFalse, reason: 'the state is still the initial guess');

      gate.complete(VpnStatusMessage(status: VpnStatus.blocked, error: 'x'));
      await c.firstSync;

      expect(c.state, const VpnState.blocked('x'));
    });

    test('is done even when the status cannot be read', () async {
      final repo = _FakeRepository()
        ..onGetStatus = () async => throw StateError('no bridge');
      final c = await built(repo);

      await c.firstSync.timeout(const Duration(seconds: 2));

      expect(c.state, const VpnState.disconnected());
    });

    test('later reads do not make it a different future', () async {
      final c = await built(_FakeRepository());
      await c.firstSync;

      // Coming back to the app reads the status again.
      await c.firstSync;

      expect(c.state, const VpnState.disconnected());
    });
  });

  group('blocked', () {
    test('the native blocked status becomes the blocked state', () async {
      await native(VpnStatus.blocked, error: 'Connection lost');

      expect(cubit.state, const VpnState.blocked('Connection lost'));
    });

    test('a blocked status without a reason still says something', () async {
      await native(VpnStatus.blocked);

      expect(
        cubit.state,
        isA<VpnState>().having(
          (s) => s.maybeWhen(blocked: (m) => m, orElse: () => null),
          'message',
          isNotEmpty,
        ),
      );
    });

    test('toggle while blocked turns the VPN off', () async {
      await native(VpnStatus.blocked, error: 'x');

      await cubit.toggle(amsterdam);

      expect(repository.stopCalls, 1);
      expect(repository.startCalls, 0);
      expect(cubit.state, const VpnState.disconnecting());
    });

    test('connect while blocked starts at once, without a stop', () async {
      await native(VpnStatus.blocked, error: 'x');

      await cubit.connect(amsterdam);

      // A stop first would drop the blocking interface and open the traffic.
      expect(repository.stopCalls, 0);
      expect(repository.startCalls, 1);
      expect(cubit.state, const VpnState.connecting());
    });

    test('switching the server counts blocked as active', () async {
      await native(VpnStatus.blocked, error: 'x');

      cubit.switchServerIfActive(amsterdam);
      await Future<void>.delayed(Duration.zero);

      expect(repository.startCalls, 1);
    });

    test('turning the VPN off from blocked ends in disconnected', () async {
      await native(VpnStatus.blocked, error: 'x');
      await cubit.disconnect();

      await native(VpnStatus.disconnected);

      expect(cubit.state, const VpnState.disconnected());
    });

    test('a stop failure while blocked stays blocked so the user can retry releasing the guard', () async {
      await native(VpnStatus.blocked, error: 'Connection lost');
      repository.stopResult = const Failure('Service is restarting');

      await cubit.disconnect();

      expect(cubit.state, const VpnState.blocked('Service is restarting'));
    });

    // On Windows the "blocked" event and the answer to start travel on two
    // connections of the pipe, so the event can win the race.
    Future<Result<void>> blockedThenFailure() async {
      await native(VpnStatus.blocked, error: 'the server did not answer');
      return const Failure('start failed');
    }

    test('a failed start does not paint over the block reported meanwhile', () async {
      repository.onStart = blockedThenFailure;

      await cubit.connect(amsterdam);

      expect(
        cubit.state,
        const VpnState.blocked('the server did not answer'),
      );
      await cubit.toggle(amsterdam);
      expect(repository.stopCalls, 1);
    });

    test('nor does a failed reconnect from the block', () async {
      await native(VpnStatus.blocked, error: 'Connection lost');
      repository.onStart = blockedThenFailure;

      await cubit.connect(amsterdam);

      expect(
        cubit.state,
        const VpnState.blocked('the server did not answer'),
      );
    });

    test('a working tunnel after blocked is connected', () async {
      await native(VpnStatus.blocked, error: 'x');
      await cubit.connect(amsterdam);

      await native(VpnStatus.connected);

      expect(
        cubit.state,
        isA<VpnState>().having(
          (s) =>
              s.maybeWhen(connected: (_, _, _, _) => true, orElse: () => false),
          'connected',
          isTrue,
        ),
      );
    });

    test('connect timeout after blocked keeps the blocking hold instead of stopping', () async {
      final prefs = await SharedPreferences.getInstance();
      fakeAsync((async) {
        final c = VpnServiceCubit(
          repository: repository,
          sessionStore: VpnSessionStore(prefs),
          talker: Talker(settings: TalkerSettings(useConsoleLogs: false)),
        );
        async.flushMicrotasks();

        repository.statusController.add(
          VpnStatusMessage(status: VpnStatus.blocked, error: 'Connection lost'),
        );
        async.flushMicrotasks();
        expect(c.state, const VpnState.blocked('Connection lost'));

        unawaited(c.connect(amsterdam));
        async.flushMicrotasks();
        expect(c.state, const VpnState.connecting());

        // Elapsed past _connectTimeout (15s): must NOT call repository.stop()
        // because stopping would tear down the kill switch's blocking interface.
        async.elapse(const Duration(seconds: 16));

        expect(repository.stopCalls, 0);
        expect(c.state, const VpnState.blocked('Connection lost'));
        unawaited(c.close());
        async.flushMicrotasks();
      });
    });

    test('connect timeout from cold still stops and emits error', () async {
      final prefs = await SharedPreferences.getInstance();
      fakeAsync((async) {
        final c = VpnServiceCubit(
          repository: repository,
          sessionStore: VpnSessionStore(prefs),
          talker: Talker(settings: TalkerSettings(useConsoleLogs: false)),
        );
        async.flushMicrotasks();

        unawaited(c.connect(amsterdam));
        async.flushMicrotasks();
        expect(c.state, const VpnState.connecting());

        async.elapse(const Duration(seconds: 16));

        expect(repository.stopCalls, 1);
        expect(
          c.state,
          const VpnState.error('Tunnel did not come up in time'),
        );
        unawaited(c.close());
        async.flushMicrotasks();
      });
    });
  });

  group('log hygiene', () {
    // Server IDs for Trojan, Hysteria2, and VLESS embed the password/auth/UUID
    // (`host:port:secret:#index`). Logging `server.id` exposes credentials in
    // the in-app log history and console output.
    test('never writes server.id into talker logs', () async {
      final talker = Talker(settings: TalkerSettings(useConsoleLogs: false));
      final c = VpnServiceCubit(
        repository: repository,
        sessionStore: VpnSessionStore(await SharedPreferences.getInstance()),
        talker: talker,
      );
      addTearDown(c.close);
      await c.firstSync;

      const first = VpnServer(
        id: 'nl.example.com:443:super-secret-password-1:#0',
        subscriptionId: 'sub',
        countryCode: 'NL',
        title: 'Netherlands #1',
        configJson: '{}',
      );
      const second = VpnServer(
        id: 'de.example.com:443:super-secret-password-2:#1',
        subscriptionId: 'sub',
        countryCode: 'DE',
        title: 'Germany #2',
        configJson: '{}',
      );

      await c.connect(first);
      await native(VpnStatus.connected);
      // Same server again (ignored)
      await c.connect(first);
      // Switch to second server
      await c.connect(second);
      // Queue another switch while disconnecting
      await c.connect(first);

      final broken = realityServerWithoutKey().copyWith(
        id: 'broken.example.com:443:secret-uuid-broken:#2',
      );
      await c.connect(broken);

      final allLogs = talker.history.map((e) => e.generateTextMessage()).join('\n');
      expect(allLogs, isNot(contains('super-secret-password-1')));
      expect(allLogs, isNot(contains('super-secret-password-2')));
      expect(allLogs, isNot(contains('secret-uuid-broken')));
    });
  });
}
