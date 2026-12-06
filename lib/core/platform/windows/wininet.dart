import 'dart:ffi';

/// What programs that already run need to hear when the proxy settings change.
final _internetSetOption = DynamicLibrary.open('wininet.dll')
    .lookupFunction<
      Int32 Function(Pointer<Void>, Uint32, Pointer<Void>, Uint32),
      int Function(Pointer<Void>, int, Pointer<Void>, int)
    >('InternetSetOptionW');

const _internetOptionSettingsChanged = 39;
const _internetOptionRefresh = 37;

/// Tells WinINET (and so the programs that use it: Edge, Chrome, Windows
/// itself) that the proxy settings in the registry changed, and to read them
/// again. Without it a program picks them up only when it is restarted.
void notifyInternetSettingsChanged() {
  _internetSetOption(nullptr, _internetOptionSettingsChanged, nullptr, 0);
  _internetSetOption(nullptr, _internetOptionRefresh, nullptr, 0);
}
