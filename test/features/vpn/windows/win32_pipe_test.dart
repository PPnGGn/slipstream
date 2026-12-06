@TestOn('windows')
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:slipstream/features/vpn/data/windows/pipe_channel.dart';
import 'package:slipstream/features/vpn/data/windows/service_client.dart';
import 'package:slipstream/features/vpn/data/windows/service_protocol.dart';
import 'package:slipstream/features/vpn/data/windows/win32_pipe.dart';

// Talks to a real `slipstream-service.exe serve` (no administrator rights, own
// pipe name, own data folder): it proves the handles, the flags and the
// isolate of the transport, which the fakes cannot. Skipped when the exe has
// not been built (`go build -ldflags=-checklinkname=0 -o bin/slipstream-service.exe
// ./desktop` in slipstream-core). It starts no tunnel and no proxy.
void main() {
  final exe = File(
    Platform.environment['SLIPSTREAM_SERVICE_EXE'] ??
        '../slipstream-core/bin/slipstream-service.exe',
  );
  final skip = exe.existsSync()
      ? null
      : 'slipstream-service.exe is not built (see the comment above)';

  late Process service;
  late Directory data;
  late String pipeName;
  late Win32PipeConnector connector;

  setUpAll(() async {
    if (skip != null) return;
    pipeName = 'SlipstreamTest$pid';
    data = await Directory.systemTemp.createTemp('slip-pipe-test');
    service = await Process.start(exe.absolute.path, [
      'serve',
      '-pipe',
      pipeName,
      '-data',
      data.path,
    ]);
    // Nothing reads the output otherwise and a full buffer would stop it.
    unawaited(service.stdout.drain<void>());
    unawaited(service.stderr.drain<void>());

    connector = Win32PipeConnector(pipeName: pipeName);
    final deadline = DateTime.now().add(const Duration(seconds: 15));
    while (true) {
      try {
        // Ready is when it answers, not when the pipe exists.
        await ServiceClient(connector).call('status');
        break;
      } on ServiceUnavailable {
        if (DateTime.now().isAfter(deadline)) rethrow;
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
    }
  });

  tearDownAll(() async {
    if (skip != null) return;
    service.kill();
    await service.exitCode.timeout(
      const Duration(seconds: 5),
      onTimeout: () => -1,
    );
    try {
      await data.delete(recursive: true);
    } on FileSystemException {
      // The folder of a process that was just killed; the temp dir cleans it.
    }
  });

  test('status answers with the version of the protocol', () async {
    final result = await ServiceClient(connector).call('status');
    expect(result['apiVersion'], 1);
    expect(result['state'], 'disconnected');
  }, skip: skip);

  test('an error answer comes as a ServiceException', () async {
    await expectLater(
      ServiceClient(connector).call('no_such_method'),
      throwsA(
        isA<ServiceException>().having((e) => e.code, 'code', 'unknown_method'),
      ),
    );
  }, skip: skip);

  test('import_geo works for the user who asked (impersonation level)', () async {
    // An empty folder: the service must open it as this user and find nothing.
    // `geo_failed` and not `internal` or an access error means the client
    // handle carries the impersonation flags the service needs.
    final empty = await Directory.systemTemp.createTemp('slip-geo-empty');
    addTearDown(() => empty.delete(recursive: true));
    await expectLater(
      ServiceClient(connector).call('import_geo', params: {'dir': empty.path}),
      throwsA(
        isA<ServiceException>().having((e) => e.code, 'code', 'geo_failed'),
      ),
    );
  }, skip: skip);

  test('a subscriber gets the status first', () async {
    final watcher = ServiceClient(connector).watch();
    addTearDown(watcher.stop);
    final first = watcher.events
        .whereType<WatchEventArrived>()
        .first
        .timeout(const Duration(seconds: 5));
    watcher.start();
    final arrived = await first;
    expect(arrived.event.name, 'status');
    expect(arrived.event.data['state'], 'disconnected');
  }, skip: skip);

  test('several requests in a row each get their own connection', () async {
    final client = ServiceClient(connector);
    for (var i = 0; i < 20; i++) {
      expect((await client.call('status'))['apiVersion'], 1);
    }
  }, skip: skip);

  test('a pipe that does not exist is notFound', () async {
    await expectLater(
      Win32PipeConnector(pipeName: 'SlipstreamNobodyHome$pid').open(),
      throwsA(
        isA<ServiceUnavailable>().having(
          (e) => e.reason,
          'reason',
          PipeFailure.notFound,
        ),
      ),
    );
  });

  test('closing a channel that waits for lines does not hang', () async {
    final channel = await connector.open();
    final sub = channel.lines.listen((_) {});
    await channel.close().timeout(const Duration(seconds: 5));
    await sub.cancel();
  }, skip: skip);
}

extension on Stream<WatchEvent> {
  Stream<T> whereType<T extends WatchEvent>() =>
      where((e) => e is T).cast<T>();
}
