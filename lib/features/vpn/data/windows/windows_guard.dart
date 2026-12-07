import 'dart:io';

/// The file the service keeps while a TUN session with the persistent WFP
/// kill-switch guard is up: `session.dat` next to its logs. It is encrypted for
/// LocalSystem (DPAPI), so reading it tells nothing, but its presence does: the
/// guard is in the kernel, and traffic stays blocked while the service is away.
const _sessionFile = r'C:\ProgramData\Slipstream\session.dat';

const _serviceKey = r'HKLM\SYSTEM\CurrentControlSet\Services\SlipstreamCore';

/// Whether the persistent guard of a dead session is holding the traffic.
///
/// The service deletes the file when it takes the guard down, so a file that is
/// there while the pipe does not answer means the PC is cut off.
bool windowsGuardHeld() {
  try {
    return File(_sessionFile).existsSync();
  } on Object {
    return false;
  }
}

/// Takes the guard down by running `slipstream-service.exe release` elevated.
///
/// The command asks for the administrator's consent (UAC) and removes the guard
/// and the kept session. Returns whether it did: a cancelled prompt and a
/// `release` that failed are a no.
Future<bool> releaseWindowsGuard() async {
  final exe = _serviceExe();
  if (exe == null) return false;
  try {
    final result = await Process.run(
      r'C:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe',
      [
        '-NoProfile',
        '-WindowStyle',
        'Hidden',
        '-Command',
        releaseScript(exe),
      ],
    ).timeout(const Duration(minutes: 2));
    return result.exitCode == 0;
  } on Object {
    return false;
  }
}

/// The PowerShell that runs `release` and ends with its exit code.
/// `Start-Process` is what can ask for elevation, and without `-PassThru` it
/// says nothing about how the program ended. [elevate] is off only in the
/// tests, which must not raise a UAC prompt.
String releaseScript(String exe, {bool elevate = true}) {
  final path = exe.replaceAll("'", "''");
  final verb = elevate ? ' -Verb RunAs' : '';
  return "try { \$p = Start-Process -FilePath '$path' -ArgumentList 'release'"
      '$verb -WindowStyle Hidden -Wait -PassThru -ErrorAction Stop; '
      'exit \$p.ExitCode } catch { exit 1 }';
}

/// The path of the service program: the one its registry key names, or the one
/// next to the app (the dev layout has no registry key).
String? _serviceExe() {
  try {
    final result = Process.runSync('reg', [
      'query',
      _serviceKey,
      '/v',
      'ImagePath',
    ]);
    if (result.exitCode == 0) {
      final match = RegExp(
        r'ImagePath\s+REG_(?:EXPAND_)?SZ\s+(.+)$',
        multiLine: true,
      ).firstMatch('${result.stdout}');
      final raw = match?.group(1)?.trim();
      if (raw != null && raw.isNotEmpty) {
        var path = raw;
        if (path.startsWith('"')) {
          final end = path.indexOf('"', 1);
          if (end > 0) path = path.substring(1, end);
        } else {
          final exe = path.toLowerCase().indexOf('.exe');
          if (exe > 0) path = path.substring(0, exe + 4);
        }
        if (File(path).existsSync()) return path;
      }
    }
  } on Object {
    // No registry: try the folder of the app.
  }
  final beside = File(
    '${File(Platform.resolvedExecutable).parent.path}'
    '${Platform.pathSeparator}slipstream-service.exe',
  );
  return beside.existsSync() ? beside.path : null;
}
