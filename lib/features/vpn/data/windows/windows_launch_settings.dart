/// How a Windows session carries the traffic (docs/windows.md).
enum WindowsConnectionMode {
  /// A virtual adapter takes all the traffic of the PC (the service needs its
  /// rights for it). The default.
  tun('tun'),

  /// No adapter: programs that follow the system proxy go through the core.
  systemProxy('system_proxy');

  const WindowsConnectionMode(this.wire);

  /// The `mode` of the service's `start`.
  final String wire;
}

/// What the Windows connection needs from the settings, and that the Pigeon
/// message of a start does not carry. The cubits behind it are read at the
/// moment of the start.
abstract interface class WindowsLaunchSettings {
  WindowsConnectionMode get mode;

  /// "Bypass LAN": the local network stays out of the tunnel (and, in the
  /// system proxy, out of the proxy).
  bool get lanBypass;
}
