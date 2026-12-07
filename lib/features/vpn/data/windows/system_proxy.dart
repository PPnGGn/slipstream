/// The proxy settings of Windows ("Settings → Network → Proxy"), which the
/// System Proxy mode points at the core for the time of a session.
abstract interface class SystemProxy {
  /// Points Windows at the proxy at [address] (`127.0.0.1:port`), keeping what
  /// was set before. [bypassLan]: the local network is not sent to it.
  /// Throws when the settings cannot be changed.
  Future<void> apply(String address, {required bool bypassLan});

  /// Puts back what [apply] replaced. Does nothing when nothing is applied, so
  /// it can be called whenever it is unclear whether a session is still there.
  Future<void> restore();
}

/// Asks Windows to put the proxy back at the next logon: a reboot takes the app
/// away while the proxy still points at it, and nobody may start the app again.
abstract interface class LogonRestore {
  void arm();

  void disarm();
}
