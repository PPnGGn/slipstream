import 'package:flutter_test/flutter_test.dart';
import 'package:slipstream/features/vpn/data/vpn_api.g.dart';
import 'package:slipstream/features/vpn/data/windows/service_protocol.dart';
import 'package:slipstream/features/vpn/data/windows/windows_errors.dart';

import '../../../helpers/l10n.dart';

void main() {
  group('localizeCoreReason', () {
    test('the two reasons the core gives for a dead tunnel are worded by the app', () {
      expect(
        localizeCoreReason(l10nEn, 'the TUN device stopped delivering packets'),
        l10nEn.windowsTunnelStopped,
      );
      expect(
        localizeCoreReason(l10nEn, 'the packet source stopped delivering packets'),
        l10nEn.windowsTunnelStopped,
      );
    });

    test('in the language of the app', () {
      const reason = 'the TUN device stopped delivering packets';
      expect(localizeCoreReason(l10nRu, reason), l10nRu.windowsTunnelStopped);
      expect(l10nRu.windowsTunnelStopped, isNot(l10nEn.windowsTunnelStopped));
    });

    test('a reason it does not know is shown as the core wrote it', () {
      expect(
        localizeCoreReason(l10nEn, 'xray: the config has no outbound'),
        'xray: the config has no outbound',
      );
    });

    test('the match ignores case and a trailing full stop', () {
      expect(
        localizeCoreReason(l10nEn, 'The TUN device stopped delivering packets.'),
        l10nEn.windowsTunnelStopped,
      );
    });

    test('empty stays empty', () {
      expect(localizeCoreReason(l10nEn, ''), '');
    });
  });

  group('the state the app gets from a status event', () {
    test('an error state carries the worded text', () {
      final message = VpnStatusMessage(
        status: VpnStatus.error,
        error: localizeCoreReason(
          l10nRu,
          'the TUN device stopped delivering packets',
        ),
      );
      expect(message.error, l10nRu.windowsTunnelStopped);
    });
  });

  group('serviceErrorText', () {
    test('maps forbidden from consoleUserOnly to localized access-denied text', () {
      expect(
        serviceErrorText(
          l10nRu,
          const ServiceException('forbidden', 'session mismatch'),
        ),
        l10nRu.windowsServiceDenied,
      );
    });
  });
}
