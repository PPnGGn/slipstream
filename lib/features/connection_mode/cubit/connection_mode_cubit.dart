import 'package:bloc/bloc.dart';
import 'package:injectable/injectable.dart';
import 'package:slipstream/features/connection_mode/data/connection_mode_store.dart';
import 'package:slipstream/features/vpn/data/windows/windows_launch_settings.dart';

/// State: how the next Windows session carries the traffic. Read at connect
/// time; a change takes effect on the next connection, not while one runs.
@LazySingleton()
class ConnectionModeCubit extends Cubit<WindowsConnectionMode> {
  ConnectionModeCubit({required ConnectionModeStore store})
    : _store = store,
      super(store.load());

  final ConnectionModeStore _store;

  Future<void> setMode(WindowsConnectionMode mode) async {
    if (mode == state) return;
    emit(mode);
    await _store.save(mode);
  }
}
