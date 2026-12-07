import 'dart:async';
import 'dart:io';
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:slipstream/app/app.dart';
import 'package:slipstream/app/di/injector.dart';
import 'package:slipstream/core/platform/windows/single_instance.dart';
import 'package:slipstream/features/desktop_shell/presentation/desktop_shell_runner.dart';
import 'package:slipstream/features/auto_connect/presentation/auto_connect_runner.dart';
import 'package:slipstream/features/launch_sync/presentation/launch_sync_runner.dart';
import 'package:slipstream/features/geo/data/geo_update_service.dart';
import 'package:slipstream/features/native_prefs/presentation/native_prefs_runner.dart';
import 'package:slipstream/features/ping/presentation/ping_auto_runner.dart';
import 'package:slipstream/features/subscriptions/cubit/subscription_auto_updater.dart';
import 'package:slipstream/features/subscriptions/data/auto_update/subscription_sync_job.dart';
import 'package:slipstream/features/subscriptions/data/auto_update/sync_api.g.dart';
import 'package:slipstream/features/vpn/data/windows/restore_proxy_command.dart';

/// The title of the Windows window. The native runner gives the window the
/// same one (windows/runner/main.cpp): a second start finds the first by it.
const _windowTitle = 'Slipstream VPN';

/// Windows: the app sits in the tray, so a second start brings the first
/// window up instead of making a second one.
bool _isFirstWindowsInstance() {
  if (SingleInstance.claim(r'Local\SlipstreamVpnApp') != null) return true;
  activateWindow(_windowTitle);
  return false;
}

Future<void> main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  // Windows, `--restore-proxy` (the logon after a reboot, the uninstaller):
  // no frame is drawn, so the window of the runner never shows.
  if (Platform.isWindows && args.contains(restoreProxyFlag)) {
    try {
      await runRestoreProxyCommand().timeout(const Duration(seconds: 10));
    } catch (e) {
      debugPrint('Restoring the system proxy failed: $e');
    }
    exit(0);
  }
  if (Platform.isWindows && !_isFirstWindowsInstance()) exit(0);
  await configureDependencies();
  getIt<GeoUpdateService>().init();
  getIt<PingAutoRunner>().init();
  // Tells the VPN notification and the tile (Kotlin) which language to use.
  getIt<NativePrefsRunner>().init();
  getIt<SubscriptionAutoUpdater>().init();
  // Not awaited: it waits for the subscriptions and the VPN status, the first
  // frame must not.
  unawaited(getIt<AutoConnectRunner>().init());
  // Keeps the tile's saved launch in step with the settings (Android). Same
  // reason not to await: it waits for the subscriptions and the VPN status.
  unawaited(getIt<LaunchSyncRunner>().init());
  // Windows: the window options and the tray (the close button hides the
  // window to the tray).
  if (Platform.isWindows) {
    await getIt<DesktopShellRunner>().init(title: _windowTitle);
  }
  runApp(const MainApp());
}

/// Entry point of the headless engine the Android background job starts
/// (SubscriptionSyncWorker.kt) while the UI is not running: refreshes the
/// subscriptions that are due, reports back and lets the engine go.
@pragma('vm:entry-point')
Future<void> subscriptionSyncMain() async {
  WidgetsFlutterBinding.ensureInitialized();
  DartPluginRegistrant.ensureInitialized();
  var ok = false;
  try {
    await configureDependencies();
    ok = await getIt<SubscriptionSyncJob>().run();
  } catch (e, st) {
    debugPrint('Sync: background run failed: $e\n$st');
  } finally {
    await BackgroundTaskHost().finished(ok);
  }
}
