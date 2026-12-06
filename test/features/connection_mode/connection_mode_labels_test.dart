import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:slipstream/features/connection_mode/ui/connection_mode_labels.dart';
import 'package:slipstream/features/security/data/security_support.dart';
import 'package:slipstream/features/vpn/data/windows/windows_launch_settings.dart';

import '../../helpers/l10n.dart';

void main() {
  group('connection mode labels', () {
    test('name the two ways', () {
      expect(connectionModeLabel(l10nEn, WindowsConnectionMode.tun), 'Tunnel');
      expect(
        connectionModeLabel(l10nEn, WindowsConnectionMode.systemProxy),
        'System proxy',
      );
    });

    test('say what each one means', () {
      final tun = connectionModeHint(l10nEn, WindowsConnectionMode.tun);
      final proxy = connectionModeHint(
        l10nEn,
        WindowsConnectionMode.systemProxy,
      );
      expect(tun, isNot(proxy));
      expect(tun, contains('all'));
      expect(proxy.toLowerCase(), contains('proxy'));
    });

    test('are in the language they are asked in', () {
      expect(
        connectionModeLabel(l10nRu, WindowsConnectionMode.tun),
        isNot(connectionModeLabel(l10nEn, WindowsConnectionMode.tun)),
      );
    });
  });

  group('security page', () {
    test('is for Android and Windows (kill switch and IPv6 of the service)', () {
      expect(isSecuritySupported(TargetPlatform.android), isTrue);
      expect(isSecuritySupported(TargetPlatform.windows), isTrue);
      expect(isSecuritySupported(TargetPlatform.iOS), isFalse);
    });
  });

  group('tunnel switches', () {
    test('have meaning only when the tunnel carries the traffic', () {
      expect(tunnelSwitchesApply(TargetPlatform.android, null), isTrue);
      expect(
        tunnelSwitchesApply(TargetPlatform.windows, WindowsConnectionMode.tun),
        isTrue,
      );
      expect(
        tunnelSwitchesApply(
          TargetPlatform.windows,
          WindowsConnectionMode.systemProxy,
        ),
        isFalse,
      );
    });
  });
}
