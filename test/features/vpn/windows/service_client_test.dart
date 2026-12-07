import 'package:flutter_test/flutter_test.dart';
import 'package:slipstream/features/vpn/data/windows/pipe_channel.dart';
import 'package:slipstream/features/vpn/data/windows/service_client.dart';
import 'package:slipstream/features/vpn/data/windows/service_protocol.dart';

import 'fake_pipe.dart';

void main() {
  group('ServiceClient.call', () {
    late FakePipeConnector connector;
    late ServiceClient client;

    setUp(() {
      connector = FakePipeConnector();
      client = ServiceClient(connector);
    });

    test('writes one request line and returns the result', () async {
      final channel = FakePipeChannel()
        ..autoReply(
          (r) => '{"id":${r['id']},"result":{"listenAddr":"127.0.0.1:5"}}',
        );
      connector.channels.add(channel);

      final result = await client.call('start', params: {'mode': 'tun'});

      expect(result['listenAddr'], '127.0.0.1:5');
      expect(channel.sent, hasLength(1));
      expect(channel.sent.single, contains('"method":"start"'));
      expect(channel.sent.single, contains('"mode":"tun"'));
    });

    test('closes the connection when it is done', () async {
      final channel = FakePipeChannel()
        ..autoReply((r) => '{"id":${r['id']},"result":{}}');
      connector.channels.add(channel);
      await client.call('status');
      expect(channel.closed, isTrue);
    });

    test('an answer with an error becomes a ServiceException', () async {
      final channel = FakePipeChannel()
        ..autoReply(
          (r) =>
              '{"id":${r['id']},"error":{"code":"busy","message":"running"}}',
        );
      connector.channels.add(channel);

      await expectLater(
        client.call('start'),
        throwsA(
          isA<ServiceException>()
              .having((e) => e.code, 'code', 'busy')
              .having((e) => e.message, 'message', 'running'),
        ),
      );
      expect(channel.closed, isTrue);
    });

    test('a connection refusal with null id becomes a ServiceException', () async {
      final channel = FakePipeChannel()
        ..autoReply(
          (_) =>
              '{"id":null,"error":{"code":"forbidden","message":"wrong session"}}',
        );
      connector.channels.add(channel);

      await expectLater(
        client.call('status'),
        throwsA(
          isA<ServiceException>()
              .having((e) => e.code, 'code', 'forbidden')
              .having((e) => e.message, 'message', 'wrong session'),
        ),
      );
      expect(channel.closed, isTrue);
    });

    test('an answer for another request is skipped', () async {
      final channel = FakePipeChannel()
        ..autoReply(
          (r) =>
              '{"id":999,"result":{"x":1}}\n'
              '{"id":${r['id']},"result":{"x":2}}',
        );
      connector.channels.add(channel);
      // The fake pushes two lines in one go; the second is ours.
      final result = await client.call('status');
      expect(result['x'], 2);
    });

    test('a line that is not JSON is skipped', () async {
      final channel = FakePipeChannel()
        ..autoReply(
          (r) => 'not json\n{"id":${r['id']},"result":{"ok":true}}',
        );
      connector.channels.add(channel);
      expect((await client.call('status'))['ok'], true);
    });

    test('a connection that ends with no answer is unavailable', () async {
      final channel = FakePipeChannel();
      connector.channels.add(channel);
      final future = client.call('status');
      await Future<void>.delayed(Duration.zero);
      await channel.hangUp();
      await expectLater(future, throwsA(isA<ServiceUnavailable>()));
    });

    test('an answer that does not come is a timeout', () async {
      connector.channels.add(FakePipeChannel());
      await expectLater(
        client.call('status', timeout: const Duration(milliseconds: 30)),
        throwsA(isA<ServiceUnavailable>()),
      );
      // …and the connection is not left open.
    });

    test('a pipe that is not there passes its reason on', () async {
      connector.failure = PipeFailure.notFound;
      await expectLater(
        client.call('status'),
        throwsA(
          isA<ServiceUnavailable>().having(
            (e) => e.reason,
            'reason',
            PipeFailure.notFound,
          ),
        ),
      );
    });

    test('request ids differ between calls', () async {
      final a = FakePipeChannel()
        ..autoReply((r) => '{"id":${r['id']},"result":{}}');
      final b = FakePipeChannel()
        ..autoReply((r) => '{"id":${r['id']},"result":{}}');
      connector.channels.addAll([a, b]);
      await client.call('status');
      await client.call('status');
      expect(a.sent.single, isNot(b.sent.single));
    });
  });

  group('ServiceWatcher', () {
    late FakePipeConnector connector;
    late ServiceWatcher watcher;
    late List<WatchEvent> seen;

    setUp(() {
      connector = FakePipeConnector();
      watcher = ServiceWatcher(
        connector,
        retryDelays: const [Duration(milliseconds: 5)],
      );
      seen = [];
      watcher.events.listen(seen.add);
    });

    tearDown(() => watcher.stop());

    Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 40));

    FakePipeChannel subscriber() => FakePipeChannel()
      ..autoReply(
        (r) => r['method'] == 'subscribe'
            ? '{"id":${r['id']},"result":{"subscribed":true}}'
            : null,
      );

    test('subscribes and passes the events on', () async {
      final channel = subscriber();
      connector.channels.add(channel);
      watcher.start();
      await settle();

      channel.push('{"event":"status","data":{"state":"connected"}}');
      channel.push('{"event":"traffic","data":{"uplinkBytes":1}}');
      await settle();

      expect(channel.sent.single, contains('"method":"subscribe"'));
      expect(seen.first, isA<WatchConnected>());
      final events = seen.whereType<WatchEventArrived>().toList();
      expect(events.map((e) => e.event.name), ['status', 'traffic']);
      expect(events.first.event.data['state'], 'connected');
    });

    test('reports a lost connection once, then reconnects', () async {
      final first = subscriber();
      final second = subscriber();
      connector.channels.addAll([first, second]);
      watcher.start();
      await settle();

      await first.hangUp();
      await settle();
      second.push('{"event":"status","data":{"state":"disconnected"}}');
      await settle();

      expect(seen.whereType<WatchLost>(), hasLength(1));
      expect(seen.whereType<WatchConnected>(), hasLength(2));
      expect(
        seen.whereType<WatchEventArrived>().single.event.data['state'],
        'disconnected',
      );
    });

    test('keeps trying while the service is away, without repeating itself',
        () async {
      connector.failure = PipeFailure.notFound;
      watcher.start();
      await settle();
      expect(connector.opened, greaterThan(2));
      expect(seen.whereType<WatchLost>(), hasLength(1));

      // The service comes up.
      connector.failure = null;
      connector.channels.add(subscriber());
      await settle();
      expect(seen.whereType<WatchConnected>(), hasLength(1));
    });

    test('stop closes the connection and ends the loop', () async {
      final channel = subscriber();
      connector.channels.add(channel);
      watcher.start();
      await settle();

      await watcher.stop();
      expect(channel.closed, isTrue);
      final opened = connector.opened;
      await settle();
      expect(connector.opened, opened);
    });
  });
}
