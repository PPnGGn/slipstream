import 'package:injectable/injectable.dart';
import 'package:slipstream/features/ping/data/real_delay_client.dart';
import 'package:slipstream/features/ping/presentation/real_delay_entry.dart';
import 'package:slipstream/features/vpn/data/windows/pipe_channel.dart';
import 'package:slipstream/features/vpn/data/windows/service_client.dart';
import 'package:slipstream/features/vpn/data/windows/service_protocol.dart';
import 'package:slipstream/features/vpn/data/windows/windows_geo_importer.dart';

/// Real delay on Windows: the service starts the config in a core of its own,
/// makes the request through it and says how long that took (`measure_delay`).
/// The Android counterpart is the Pigeon bridge in `PlatformRealDelayClient`.
@lazySingleton
class WindowsRealDelay {
  WindowsRealDelay(this._service, this._geo);

  final ServiceApi _service;
  final WindowsGeoImporter _geo;

  Future<RealDelayOutcome> measure({
    required String configJson,
    required String? geoDir,
  }) async {
    try {
      // The service has its own copy of the geo files: the ones the config was
      // built for must be there before it runs.
      await _geo.offer(geoDir);
      final result = await _service.call(
        'measure_delay',
        params: {
          'configJson': configJson,
          'url': realDelayUrl,
          'timeoutMs': realDelayTimeoutMs,
        },
        // The service's own limit plus the time to start the core.
        timeout: const Duration(milliseconds: realDelayTimeoutMs + 4000),
      );
      final delay = result['delayMs'];
      if (delay is num) return RealDelayOutcome.measured(delay.toInt());
      return const RealDelayOutcome.failed(RealDelayFailure.other);
    } on ServiceException catch (e) {
      // Same reading of the core's words as on Android (core/measure.go).
      return RealDelayOutcome.failed(
        e.message.contains('timed out')
            ? RealDelayFailure.timeout
            : RealDelayFailure.other,
      );
    } on ServiceUnavailable {
      return const RealDelayOutcome.failed(RealDelayFailure.other);
    }
  }
}
