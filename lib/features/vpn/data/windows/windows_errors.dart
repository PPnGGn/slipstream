import 'package:slipstream/features/vpn/data/windows/pipe_channel.dart';
import 'package:slipstream/features/vpn/data/windows/service_protocol.dart';
import 'package:slipstream/l10n/gen/app_localizations.dart';

/// What the core says when the tunnel dies under a session
/// (`core/tunnel.go`), in the lower case and without the full stop that
/// [localizeCoreReason] compares.
const _coreTunnelReasons = {
  'the tun device stopped delivering packets',
  'the packet source stopped delivering packets',
};

/// The reason in a status of the service, for a person. The core's words stay as
/// they are for the log (`docs/l10n.md`), but the two reasons a tunnel dies for
/// are what a person reads on the screen, so those get the app's own text. Any
/// other reason is shown as the core wrote it.
String localizeCoreReason(AppLocalizations l10n, String reason) {
  var key = reason.trim().toLowerCase();
  if (key.endsWith('.')) key = key.substring(0, key.length - 1);
  return _coreTunnelReasons.contains(key) ? l10n.windowsTunnelStopped : reason;
}

/// The text a person reads when talking to the service failed. The service's
/// own messages (English, from the core, like Android's) pass through as they
/// are; what is the app's to say, [l10n] says.
String serviceErrorText(AppLocalizations l10n, Object error) {
  switch (error) {
    case ServiceUnavailable(:final reason):
      return switch (reason) {
        PipeFailure.notFound => l10n.windowsServiceNotRunning,
        PipeFailure.accessDenied => l10n.windowsServiceDenied,
        PipeFailure.other => l10n.windowsServiceNoAnswer,
      };
    case ServiceException(:final code, :final message):
      if (code == 'busy') return l10n.windowsBusy;
      if (code == 'forbidden') return l10n.windowsServiceDenied;
      return message.isNotEmpty ? message : code;
    default:
      return '$error';
  }
}
