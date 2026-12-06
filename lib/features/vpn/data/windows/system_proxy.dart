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
