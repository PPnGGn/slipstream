import 'package:flutter_test/flutter_test.dart';
import 'package:slipstream/features/vpn/data/windows/pipe_channel.dart';
import 'package:slipstream/features/vpn/data/windows/restore_proxy_command.dart';
import 'package:slipstream/features/vpn/data/windows/service_client.dart';
import 'package:slipstream/features/vpn/data/windows/system_proxy.dart';

class _Service implements ServiceApi {
  _Service(this.answer);

  final Future<Map<String, Object?>> Function() answer;

  @override
  Future<Map<String, Object?>> call(
    String method, {
    Map<String, Object?> params = const {},
    Duration timeout = const Duration(seconds: 30),
  }) => answer();

  @override
  ServiceWatching watch() => throw UnimplementedError();
}

class _Proxy implements SystemProxy {
  var restores = 0;

  @override
  Future<void> apply(String address, {required bool bypassLan}) =>
      throw UnimplementedError();

  @override
  Future<void> restore() async => restores++;
}

class _Logon implements LogonRestore {
  var arms = 0;

  @override
  void arm() => arms++;

  @override
  void disarm() {}
}

void main() {
  late _Proxy proxy;
  late _Logon logon;

  setUp(() {
    proxy = _Proxy();
    logon = _Logon();
  });

  Future<void> run(Future<Map<String, Object?>> Function() answer) =>
      restoreLeftoverProxy(
        service: _Service(answer),
        proxy: proxy,
        logon: logon,
      );

  test('puts the proxy back when the service is not there', () async {
    await run(
      () async => throw const ServiceUnavailable(PipeFailure.notFound, 'gone'),
    );
    expect(proxy.restores, 1);
  });

  test('puts the proxy back when no session runs', () async {
    await run(() async => {'state': 'disconnected'});
    expect(proxy.restores, 1);
  });

  test('leaves a running session its proxy, and asks to be run again', () async {
    // A logoff does not end the session of the service. Windows forgets the
    // entry before it runs it, so it is asked for once more.
    await run(() async => {'state': 'connected', 'mode': 'system_proxy'});
    expect(proxy.restores, 0);
    expect(logon.arms, 1);
  });

  test('the command line of the entry carries the flag', () {
    expect(
      restoreProxyCommandLine(r'C:\Program Files\Slipstream\slipstream.exe'),
      r'"C:\Program Files\Slipstream\slipstream.exe" --restore-proxy',
    );
  });
}
