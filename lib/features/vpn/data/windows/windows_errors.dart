import 'package:slipstream/features/vpn/data/windows/pipe_channel.dart';
import 'package:slipstream/features/vpn/data/windows/service_protocol.dart';
import 'package:slipstream/l10n/gen/app_localizations.dart';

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
      return message.isNotEmpty ? message : code;
    default:
      return '$error';
  }
}
