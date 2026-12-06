import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:slipstream/features/ping/data/real_delay_client.dart';
import 'package:slipstream/features/ping/data/windows_real_delay.dart';
import 'package:slipstream/features/ping/presentation/real_delay_entry.dart';
import 'package:slipstream/features/vpn/data/windows/pipe_channel.dart';
import 'package:slipstream/features/vpn/data/windows/service_client.dart';
import 'package:slipstream/features/vpn/data/windows/service_protocol.dart';
import 'package:slipstream/features/vpn/data/windows/windows_geo_importer.dart';

class _Service implements ServiceApi {
  final calls = <(String, Map<String, Object?>)>[];
  Map<String, Object?> Function(String, Map<String, Object?>) answer = (_, _) =>
      {'delayMs': 123};

  @override
  Future<Map<String, Object?>> call(
    String method, {
    Map<String, Object?> params = const {},
    Duration timeout = const Duration(seconds: 30),
  }) async {
    calls.add((method, params));
    return answer(method, params);
  }

  @override
  ServiceWatching watch() => throw UnimplementedError();
}

void main() {
  late _Service service;
  late WindowsRealDelay meter;

  setUp(() {
    service = _Service();
    meter = WindowsRealDelay(service, WindowsGeoImporter(service));
  });

  test('asks the service to time the request through the config', () async {
    final outcome = await meter.measure(configJson: '{"a":1}', geoDir: null);

    expect(outcome.latencyMs, 123);
    final (method, params) = service.calls.single;
    expect(method, 'measure_delay');
    expect(params, {
      'configJson': '{"a":1}',
      'url': realDelayUrl,
      'timeoutMs': realDelayTimeoutMs,
    });
  });

  test('the geo files the app has go to the service first', () async {
    final dir = Directory.systemTemp.createTempSync('slip-rd');
    addTearDown(() => dir.deleteSync(recursive: true));
    File('${dir.path}/geosite.dat').writeAsBytesSync([1]);
    File('${dir.path}/geoip.dat').writeAsBytesSync([2]);

    await meter.measure(configJson: '{}', geoDir: dir.path);

    expect(service.calls.map((c) => c.$1), ['import_geo', 'measure_delay']);
  });

  test('a check that ran out of time is a timeout', () async {
    service.answer = (_, _) =>
        throw const ServiceException('measure_failed', 'timed out after 8000 ms');
    final outcome = await meter.measure(configJson: '{}', geoDir: null);
    expect(outcome.failure, RealDelayFailure.timeout);
    expect(outcome.latencyMs, isNull);
  });

  test('any other refusal is a failure of another kind', () async {
    service.answer = (_, _) =>
        throw const ServiceException('measure_failed', 'connection refused');
    final outcome = await meter.measure(configJson: '{}', geoDir: null);
    expect(outcome.failure, RealDelayFailure.other);
  });

  test('a service that is not there is a failure, not a crash', () async {
    service.answer = (_, _) => throw const ServiceUnavailable(
      PipeFailure.notFound,
      'no pipe',
    );
    final outcome = await meter.measure(configJson: '{}', geoDir: null);
    expect(outcome.failure, RealDelayFailure.other);
  });

  test('an answer with no number is a failure', () async {
    service.answer = (_, _) => {};
    final outcome = await meter.measure(configJson: '{}', geoDir: null);
    expect(outcome.failure, RealDelayFailure.other);
  });
}
