/// Why the app cannot talk to the service. The text for the user is made from
/// this, see `windows_errors.dart`.
enum PipeFailure {
  /// The pipe does not exist: the service is not installed or not running.
  notFound,

  /// The pipe exists, but this user may not open it.
  accessDenied,

  /// Anything else: the connection broke, the service did not answer.
  other,
}

/// The service cannot be reached (or went away while it was talked to).
class ServiceUnavailable implements Exception {
  const ServiceUnavailable(this.reason, this.detail);

  final PipeFailure reason;

  /// For the log; never shown to the user.
  final String detail;

  @override
  String toString() => 'ServiceUnavailable(${reason.name}): $detail';
}

/// One open connection to the service: lines in, lines out. An interface, so
/// the logic above it is tested with a fake and only the Windows code knows
/// about handles.
abstract interface class PipeChannel {
  /// The lines the service sends. Ends when the service hangs up or [close]
  /// is called.
  Stream<String> get lines;

  /// Writes one line (the newline is part of it).
  Future<void> send(String line);

  /// Hangs up. Safe to call twice, and after the service hung up.
  Future<void> close();
}

/// Opens connections to the service.
abstract interface class PipeConnector {
  /// Throws [ServiceUnavailable] when there is nobody to connect to.
  Future<PipeChannel> open();
}
