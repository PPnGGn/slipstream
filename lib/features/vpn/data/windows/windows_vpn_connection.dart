import 'dart:async';

import 'package:flutter/services.dart' show BinaryMessenger;
import 'package:slipstream/features/vpn/data/vpn_api.g.dart';
import 'package:slipstream/features/vpn/data/windows/pipe_channel.dart';
import 'package:slipstream/features/vpn/data/windows/service_client.dart';
import 'package:slipstream/features/vpn/data/windows/service_protocol.dart';
import 'package:slipstream/features/vpn/data/windows/system_proxy.dart';
import 'package:slipstream/features/vpn/data/windows/windows_errors.dart';
import 'package:slipstream/features/vpn/data/windows/windows_geo_importer.dart';
import 'package:slipstream/features/vpn/data/windows/windows_launch_settings.dart';
import 'package:slipstream/l10n/gen/app_localizations.dart';

/// The version of the protocol this app speaks (`winvpn.APIVersion`).
const _apiVersion = 1;

/// [VpnConnection] for Windows: the same calls the Pigeon bridge gives on
/// Android, answered by the service over its pipe, so that the repository, the
/// cubits and the screens stay as they are. The events of the service go to
/// [events] (the same receiver the Pigeon one feeds).
///
/// It implements the interface instead of extending the class on purpose: a
/// method that Pigeon adds one day is then a compile error here, not a call
/// into a channel that does not exist.
class WindowsVpnConnection implements VpnConnection {
  WindowsVpnConnection({
    required ServiceApi service,
    required VpnEventReceiver events,
    required WindowsLaunchSettings settings,
    required SystemProxy systemProxy,
    required AppLocalizations Function() l10n,
    WindowsGeoImporter? geoImporter,
  }) : _service = service,
       _events = events,
       _settings = settings,
       _proxy = systemProxy,
       _l10n = l10n,
       _geo = geoImporter ?? WindowsGeoImporter(service);

  final ServiceApi _service;
  final VpnEventReceiver _events;
  final WindowsLaunchSettings _settings;
  final SystemProxy _proxy;
  final AppLocalizations Function() _l10n;
  final WindowsGeoImporter _geo;

  ServiceWatching? _watching;
  StreamSubscription<WatchEvent>? _subscription;

  /// The last state the service reported: what a lost connection interrupts.
  VpnStatus _lastStatus = VpnStatus.disconnected;

  // The two fields of the Pigeon class: this one has no channel. The names are
  // Pigeon's.
  @override
  // ignore: non_constant_identifier_names
  BinaryMessenger? get pigeonVar_binaryMessenger => null;

  @override
  // ignore: non_constant_identifier_names
  String get pigeonVar_messageChannelSuffix => '';

  /// Starts to follow the events of the service. Called once, when the app
  /// builds the connection.
  void listen() {
    if (_watching != null) return;
    final watching = _watching = _service.watch();
    _subscription = watching.events.listen(_onWatch);
    watching.start();
  }

  Future<void> dispose() async {
    await _subscription?.cancel();
    await _watching?.stop();
    _subscription = null;
    _watching = null;
  }

  // ---- VpnConnection ---------------------------------------------------

  @override
  Future<VpnResult> start(VpnConfigMessage config) async {
    final mode = _settings.mode;
    final bypassLan = _settings.lanBypass;
    try {
      await _importGeo(config.geoAssetDir);
      final result = await _service.call(
        'start',
        params: {
          'configJson': config.configJson,
          'mode': mode.wire,
          'killSwitch': config.killSwitch ?? false,
          'ipv6': config.ipv6 ?? false,
          'lanBypass': bypassLan,
          'hijackDns': config.hijackDns ?? false,
        },
        // A tunnel is up when the call returns: it waits for the adapter.
        timeout: const Duration(seconds: 60),
      );

      if (mode == WindowsConnectionMode.systemProxy) {
        final address = result['listenAddr'];
        try {
          if (address is! String || address.isEmpty) {
            throw StateError('the service gave no address for the proxy');
          }
          await _proxy.apply(address, bypassLan: bypassLan);
        } on Object catch (e) {
          _log('warning', 'The system proxy could not be set: $e');
          await _stopQuietly();
          return VpnResult(
            successful: false,
            error: _l10n().windowsProxyNotSet,
          );
        }
      }
      await _publishStatus();
      return VpnResult(successful: true);
    } on Object catch (e) {
      if (e is ServiceException || e is ServiceUnavailable) {
        return VpnResult(
          successful: false,
          error: serviceErrorText(_l10n(), e),
        );
      }
      rethrow;
    }
  }

  @override
  Future<VpnResult> stop() async {
    // First the proxy: programs must not be left pointing at a port that is
    // about to close.
    await _restoreProxy();
    try {
      await _service.call('stop');
      await _publishStatus();
      return VpnResult(successful: true);
    } on ServiceUnavailable {
      // No service, no session: there is nothing left to stop.
      return VpnResult(successful: true);
    } on ServiceException catch (e) {
      return VpnResult(successful: false, error: serviceErrorText(_l10n(), e));
    }
  }

  @override
  Future<VpnStatusMessage> getStatus() async {
    try {
      final result = await _service.call('status');
      final version = result['apiVersion'];
      if (version != _apiVersion) {
        return VpnStatusMessage(
          status: VpnStatus.error,
          error: _l10n().windowsServiceOtherVersion,
        );
      }
      return _statusOf(result) ?? VpnStatusMessage(status: VpnStatus.disconnected);
    } on ServiceUnavailable {
      return VpnStatusMessage(status: VpnStatus.disconnected);
    } on ServiceException {
      return VpnStatusMessage(status: VpnStatus.disconnected);
    }
  }

  /// The geo files are the service's own; see [_importGeo].
  @override
  Future<String?> geoAssetDir() async => null;

  @override
  Future<String> xrayCoreVersion() async {
    try {
      final result = await _service.call('status');
      return '${result['xrayVersion'] ?? ''}';
    } on Object {
      return '';
    }
  }

  /// The app's own requests are not excluded from the tunnel on Windows, so
  /// they need no proxy of the core.
  @override
  Future<LocalProxyMessage?> localProxy() async => null;

  @override
  Future<bool> privateDnsStrict() async => false;

  /// There is no permission dialog on Windows; what could stop a connect is a
  /// service that does not answer.
  @override
  Future<bool> vpnPermissionGranted() async {
    try {
      await _service.call('status');
      return true;
    } on Object {
      return false;
    }
  }

  @override
  Future<void> saveLaunch(VpnConfigMessage config) async {}

  // ---- the proxy after a crash ------------------------------------------

  /// Puts the Windows proxy back if the app left it pointing at a session that
  /// is not there any more (the app was killed, the PC lost power). Called at
  /// the start of the app. A session of the System Proxy mode that still runs
  /// keeps its proxy.
  Future<void> recoverProxy() async {
    try {
      final result = await _service.call('status');
      final state = result['state'];
      final alive =
          result['mode'] == WindowsConnectionMode.systemProxy.wire &&
          (state == 'connected' || state == 'connecting');
      if (alive) return;
    } on Object {
      // The service is not there: no session can be.
    }
    await _restoreProxy();
  }

  // ---- events -----------------------------------------------------------

  void _onWatch(WatchEvent event) {
    switch (event) {
      case WatchConnected():
        break; // the status follows by itself
      case WatchLost():
        _onLost();
      case WatchEventArrived(:final event):
        _onEvent(event);
    }
  }

  void _onEvent(ServiceEvent event) {
    switch (event.name) {
      case 'status':
        final status = _statusOf(event.data);
        if (status == null) return;
        _lastStatus = status.status;
        _events.onStatusChanged(status);
        if (_sessionOver(status.status)) unawaited(_restoreProxy());
      case 'log':
        final data = event.data;
        final message = data['message'];
        if (message is! String) return;
        _events.onLog(
          VpnLogMessage(
            level: '${data['level'] ?? 'info'}',
            message: message,
            source: '${data['source'] ?? 'core'}',
            timestampMs: _int(data['timestampMs']) ?? _nowMs(),
          ),
        );
      case 'traffic':
        final up = _int(event.data['uplinkBytes']);
        final down = _int(event.data['downlinkBytes']);
        if (up == null || down == null) return;
        _events.onTraffic(
          VpnTrafficMessage(
            uplinkBytes: up,
            downlinkBytes: down,
            memoryBytes: _int(event.data['memoryBytes']),
          ),
        );
      case 'tunnel_lost':
        // The status event that follows carries the state; this is for the log.
        _log('warning', 'Tunnel lost: ${event.data['reason'] ?? 'unknown'}');
    }
  }

  /// The connection to the service is gone. A session that was up or on its
  /// way is over with it (the service ends it when it dies); one that was not
  /// is none of the app's business.
  void _onLost() {
    final interrupted =
        _lastStatus == VpnStatus.connected ||
        _lastStatus == VpnStatus.connecting ||
        _lastStatus == VpnStatus.disconnecting ||
        _lastStatus == VpnStatus.blocked;
    if (!interrupted) return;
    _lastStatus = VpnStatus.error;
    _events.onStatusChanged(
      VpnStatusMessage(status: VpnStatus.error, error: _l10n().windowsServiceLost),
    );
    unawaited(_restoreProxy());
  }

  bool _sessionOver(VpnStatus status) =>
      status == VpnStatus.disconnected ||
      status == VpnStatus.error ||
      status == VpnStatus.blocked;

  // ---- helpers ----------------------------------------------------------

  /// A refusal of the geo files is not the end of the connection: the config is
  /// built for the files the app has, and the service falls back to what it
  /// holds.
  Future<void> _importGeo(String? dir) => _geo.offer(
    dir,
    onRefused: (why) => _log('warning', 'The geo files were not accepted: $why'),
  );

  Future<void> _publishStatus() async {
    try {
      final result = await _service.call('status');
      final status = _statusOf(result);
      if (status == null) return;
      _lastStatus = status.status;
      _events.onStatusChanged(status);
    } on Object {
      // The events of the subscription will tell.
    }
  }

  Future<void> _stopQuietly() async {
    try {
      await _service.call('stop');
    } on Object {
      // Nothing more can be done about it here.
    }
    await _restoreProxy();
  }

  Future<void> _restoreProxy() async {
    try {
      await _proxy.restore();
    } on Object catch (e) {
      _log('warning', 'The system proxy could not be put back: $e');
    }
  }

  VpnStatusMessage? _statusOf(Map<String, Object?> data) {
    final status = VpnStatus.values.asNameMap()[data['state']];
    if (status == null) return null;
    final error = data['error'];
    final connectedAt = _int(data['connectedAtEpochMs']);
    return VpnStatusMessage(
      status: status,
      error: error is String && error.isNotEmpty
          ? localizeCoreReason(_l10n(), error)
          : null,
      connectedAtEpochMs: connectedAt != null && connectedAt > 0
          ? connectedAt
          : null,
    );
  }

  void _log(String level, String message) => _events.onLog(
    VpnLogMessage(
      level: level,
      message: message,
      source: 'app',
      timestampMs: _nowMs(),
    ),
  );

  static int _nowMs() => DateTime.now().millisecondsSinceEpoch;

  static int? _int(Object? value) => value is num ? value.toInt() : null;
}
