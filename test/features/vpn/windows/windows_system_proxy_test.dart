import 'package:flutter_test/flutter_test.dart';
import 'package:slipstream/features/vpn/data/windows/system_proxy.dart';
import 'package:slipstream/features/vpn/data/windows/windows_system_proxy.dart';

/// The Internet Settings of the user, in memory.
class FakeInternetSettings implements InternetSettings {
  FakeInternetSettings([Map<String, Object>? initial])
    : values = {...?initial};

  final Map<String, Object> values;
  var notified = 0;
  Object? failOnWrite;

  @override
  Map<String, Object> read(List<String> names) => {
    for (final name in names)
      if (values[name] != null) name: values[name]!,
  };

  @override
  void write(Map<String, Object?> changes) {
    if (failOnWrite != null) throw failOnWrite!;
    changes.forEach((name, value) {
      if (value == null) {
        values.remove(name);
      } else {
        values[name] = value;
      }
    });
  }

  @override
  void notifyChanged() => notified++;
}

class FakeBackup implements ProxyBackupStore {
  String? content;

  @override
  String? read() => content;

  @override
  void write(String text) => content = text;

  @override
  void clear() => content = null;
}

class FakeLogon implements LogonRestore {
  var armed = false;
  Object? failOnArm;

  @override
  void arm() {
    if (failOnArm != null) throw failOnArm!;
    armed = true;
  }

  @override
  void disarm() => armed = false;
}

void main() {
  late FakeInternetSettings settings;
  late FakeBackup backup;
  late FakeLogon logon;
  late WindowsSystemProxy proxy;

  void build(Map<String, Object> initial) {
    settings = FakeInternetSettings(initial);
    backup = FakeBackup();
    logon = FakeLogon();
    proxy = WindowsSystemProxy(settings, backup, logon: logon);
  }

  setUp(() => build({}));

  // A reboot takes the app away with the proxy still set: Windows is asked to
  // run the restore at the next logon for as long as the proxy is ours.
  group('the restore at the next logon', () {
    test('is asked for while the proxy is ours', () async {
      await proxy.apply('127.0.0.1:1', bypassLan: false);
      expect(logon.armed, isTrue);
    });

    test('is called off once the settings are back', () async {
      await proxy.apply('127.0.0.1:1', bypassLan: false);
      await proxy.restore();
      expect(logon.armed, isFalse);
    });

    test('is called off when there is nothing to put back', () async {
      logon.armed = true;
      await proxy.restore();
      expect(logon.armed, isFalse);
    });

    test('is not left behind when the proxy could not be set', () async {
      settings.failOnWrite = StateError('access denied');
      await expectLater(
        proxy.apply('127.0.0.1:1', bypassLan: false),
        throwsStateError,
      );
      expect(logon.armed, isFalse);
    });

    test('stays when the settings could not be put back', () async {
      await proxy.apply('127.0.0.1:1', bypassLan: false);
      settings.failOnWrite = StateError('access denied');
      await expectLater(proxy.restore(), throwsStateError);
      expect(logon.armed, isTrue);
    });

    test('that cannot be asked for does not stop the connection', () async {
      logon.failOnArm = StateError('policy forbids it');
      await proxy.apply('127.0.0.1:1', bypassLan: false);
      expect(settings.values['ProxyServer'], '127.0.0.1:1');
    });
  });

  group('apply', () {
    test('turns the proxy on at the address', () async {
      await proxy.apply('127.0.0.1:4242', bypassLan: false);
      expect(settings.values['ProxyEnable'], 1);
      expect(settings.values['ProxyServer'], '127.0.0.1:4242');
    });

    test('tells the system that the settings changed', () async {
      await proxy.apply('127.0.0.1:4242', bypassLan: false);
      expect(settings.notified, 1);
    });

    test('loopback never goes through the proxy', () async {
      await proxy.apply('127.0.0.1:4242', bypassLan: false);
      final override = settings.values['ProxyOverride'] as String;
      expect(override.split(';'), containsAll(['localhost', '127.*']));
      expect(override, isNot(contains('192.168')));
    });

    test('with "bypass LAN" the private ranges stay out of it too', () async {
      await proxy.apply('127.0.0.1:4242', bypassLan: true);
      final parts = (settings.values['ProxyOverride'] as String).split(';');
      expect(
        parts,
        containsAll(['localhost', '127.*', '10.*', '192.168.*', '<local>']),
      );
      // All of 172.16.0.0/12.
      for (var i = 16; i <= 31; i++) {
        expect(parts, contains('172.$i.*'));
      }
    });

    test('a setup script would override the proxy, so it is switched off', () async {
      build({'AutoConfigURL': 'http://corp/proxy.pac'});
      await proxy.apply('127.0.0.1:1', bypassLan: false);
      expect(settings.values.containsKey('AutoConfigURL'), isFalse);
    });

    test('keeps what was there, on disk, before it changes anything', () async {
      build({
        'ProxyEnable': 1,
        'ProxyServer': 'corp:8080',
        'ProxyOverride': '*.corp',
      });
      await proxy.apply('127.0.0.1:1', bypassLan: false);
      expect(backup.content, isNotNull);
      expect(backup.content, contains('corp:8080'));
    });

    test('does not leave the backup behind if the settings cannot be written', () async {
      settings.failOnWrite = StateError('access denied');
      await expectLater(
        proxy.apply('127.0.0.1:1', bypassLan: false),
        throwsStateError,
      );
      expect(backup.content, isNull);
    });
  });

  group('restore', () {
    test('puts back the proxy the user had', () async {
      build({
        'ProxyEnable': 1,
        'ProxyServer': 'corp:8080',
        'ProxyOverride': '*.corp',
        'AutoConfigURL': 'http://corp/proxy.pac',
      });
      await proxy.apply('127.0.0.1:1', bypassLan: true);
      await proxy.restore();

      expect(settings.values, {
        'ProxyEnable': 1,
        'ProxyServer': 'corp:8080',
        'ProxyOverride': '*.corp',
        'AutoConfigURL': 'http://corp/proxy.pac',
      });
      expect(backup.content, isNull);
    });

    test('removes what the user did not have', () async {
      await proxy.apply('127.0.0.1:1', bypassLan: true);
      await proxy.restore();
      expect(settings.values, isEmpty);
    });

    test('tells the system that the settings changed back', () async {
      await proxy.apply('127.0.0.1:1', bypassLan: false);
      settings.notified = 0;
      await proxy.restore();
      expect(settings.notified, 1);
    });

    test('does nothing when nothing was applied', () async {
      build({'ProxyEnable': 1, 'ProxyServer': 'corp:8080'});
      await proxy.restore();
      expect(settings.values, {'ProxyEnable': 1, 'ProxyServer': 'corp:8080'});
      expect(settings.notified, 0);
    });

    test('a second call changes nothing', () async {
      await proxy.apply('127.0.0.1:1', bypassLan: false);
      await proxy.restore();
      settings.notified = 0;
      await proxy.restore();
      expect(settings.notified, 0);
    });

    test('does not undo a change the user made while the session ran', () async {
      build({'ProxyEnable': 0});
      await proxy.apply('127.0.0.1:1', bypassLan: false);
      // The user opens the Windows settings and types their own proxy.
      settings.values['ProxyServer'] = 'mine:3128';

      await proxy.restore();

      expect(settings.values['ProxyServer'], 'mine:3128');
      expect(backup.content, isNull, reason: 'nothing left to put back');
    });

    test('works after the app was restarted: the backup is on disk', () async {
      build({'ProxyEnable': 0, 'ProxyServer': 'old:1'});
      await proxy.apply('127.0.0.1:1', bypassLan: false);

      // A new run of the app, the same registry and the same backup file.
      final next = WindowsSystemProxy(settings, backup);
      await next.restore();

      expect(settings.values, {'ProxyEnable': 0, 'ProxyServer': 'old:1'});
    });

    test('a damaged backup is dropped and changes nothing', () async {
      build({'ProxyEnable': 1, 'ProxyServer': '127.0.0.1:1'});
      backup.content = '{not json';
      await proxy.restore();
      expect(settings.values['ProxyServer'], '127.0.0.1:1');
      expect(backup.content, isNull);
    });
  });

  group('apply after an apply that was never undone', () {
    test('keeps the settings of the user, not the leftovers of the last run', () async {
      build({'ProxyEnable': 1, 'ProxyServer': 'corp:8080'});
      await proxy.apply('127.0.0.1:1', bypassLan: false); // the app is killed here
      await proxy.apply('127.0.0.1:2', bypassLan: false); // and started again
      await proxy.restore();

      expect(settings.values, {'ProxyEnable': 1, 'ProxyServer': 'corp:8080'});
    });
  });
}
