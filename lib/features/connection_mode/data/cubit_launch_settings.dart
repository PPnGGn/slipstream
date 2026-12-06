import 'package:injectable/injectable.dart';
import 'package:slipstream/features/connection_mode/cubit/connection_mode_cubit.dart';
import 'package:slipstream/features/routing/cubit/lan_bypass_cubit.dart';
import 'package:slipstream/features/vpn/data/windows/windows_launch_settings.dart';

/// [WindowsLaunchSettings] from the cubits that hold the settings.
@LazySingleton(as: WindowsLaunchSettings)
class CubitLaunchSettings implements WindowsLaunchSettings {
  CubitLaunchSettings(this._mode, this._lan);

  final ConnectionModeCubit _mode;
  final LanBypassCubit _lan;

  @override
  WindowsConnectionMode get mode => _mode.state;

  @override
  bool get lanBypass => _lan.state;
}
