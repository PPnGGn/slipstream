# Builds the Windows installer of Slipstream VPN: the Flutter app, the service
# (slipstream-core) and wintun.dll, wrapped by Inno Setup (windows\installer\slipstream.iss).
#
#   powershell -ExecutionPolicy Bypass -File tool\build_windows.ps1 -Version 2.3.0 -Build 1
#
# Needs: Flutter, Go, Inno Setup 6 (ISCC.exe), and the repository slipstream-core
# next to this one (or -CoreDir). The result:
#   build\windows\installer\slipstream-windows-<Version>-setup.exe
#
# Not signed: signing the setup and the exes is a separate decision (see
# docs/windows.md); the line is marked below where it would go.
param(
  [string]$Version = '2.3.0',
  [int]$Build = 1,
  [string]$CoreDir = (Join-Path $PSScriptRoot '..\..\slipstream-core'),
  [string]$Wintun = '',
  [switch]$SkipApp,
  [switch]$SkipService
)

$ErrorActionPreference = 'Stop'
$root = Resolve-Path (Join-Path $PSScriptRoot '..')
$core = Resolve-Path $CoreDir
if (-not $Wintun) { $Wintun = Join-Path $core 'bin\wintun.dll' }

function Find-Tool([string]$name, [string[]]$extra) {
  $found = Get-Command $name -ErrorAction SilentlyContinue
  if ($found) { return $found.Source }
  foreach ($path in $extra) { if (Test-Path $path) { return $path } }
  throw "$name was not found. Install it first (see the top of this script)."
}

# 1. The app.
$release = Join-Path $root 'build\windows\x64\runner\Release'
if (-not $SkipApp) {
  Push-Location $root
  try {
    flutter build windows --release --build-name $Version --build-number $Build
    if ($LASTEXITCODE -ne 0) { throw 'flutter build windows failed' }
  } finally { Pop-Location }
}
if (-not (Test-Path (Join-Path $release 'slipstream.exe'))) { throw "no app in $release" }

# 2. The Visual C++ runtime next to the exe, so that a PC without it starts the
#    app (it is not part of Windows). Copied from the machine that builds.
foreach ($dll in 'msvcp140.dll', 'vcruntime140.dll', 'vcruntime140_1.dll') {
  $target = Join-Path $release $dll
  if (-not (Test-Path $target)) {
    $source = Join-Path $env:SystemRoot "System32\$dll"
    if (-not (Test-Path $source)) { throw "$dll is missing on this machine" }
    Copy-Item $source $target
  }
}

# 3. The service (the same flags as `make build-windows` in slipstream-core).
$service = Join-Path $core 'bin\slipstream-service.exe'
if (-not $SkipService) {
  Push-Location $core
  try {
    $commit = (git rev-parse --short=12 HEAD 2>$null)
    if (-not $commit) { $commit = 'unknown' }
    if (git status --porcelain 2>$null) { $commit = "$commit-dirty" }
    $env:GOOS = 'windows'; $env:GOARCH = 'amd64'; $env:CGO_ENABLED = '0'
    go build "-ldflags=-checklinkname=0 -s -w -X slipstream-core/core.buildCommit=$commit" -trimpath -o $service ./desktop
    if ($LASTEXITCODE -ne 0) { throw 'go build of the service failed' }
  } finally {
    Remove-Item Env:GOOS, Env:GOARCH, Env:CGO_ENABLED -ErrorAction SilentlyContinue
    Pop-Location
  }
}
if (-not (Test-Path $service)) { throw "no service exe at $service" }

# 4. wintun.dll: only the file signed by its authors goes into the installer.
if (-not (Test-Path $Wintun)) { throw "no wintun.dll at $Wintun (download it from wintun.net)" }
$signature = Get-AuthenticodeSignature $Wintun
if ($signature.Status -ne 'Valid' -or $signature.SignerCertificate.Subject -notmatch 'WireGuard') {
  throw "wintun.dll is not validly signed by WireGuard LLC (status: $($signature.Status))"
}

# 5. The installer.
$iscc = Find-Tool 'ISCC.exe' @(
  "${env:ProgramFiles(x86)}\Inno Setup 6\ISCC.exe",
  "$env:ProgramFiles\Inno Setup 6\ISCC.exe",
  "$env:LOCALAPPDATA\Programs\Inno Setup 6\ISCC.exe")
$out = Join-Path $root 'build\windows\installer'
New-Item -ItemType Directory -Force -Path $out | Out-Null
& $iscc "/DAppVersion=$Version" "/DBuildDir=$release" "/DServiceExe=$service" `
  "/DWintunDll=$Wintun" "/DOutputDir=$out" (Join-Path $root 'windows\installer\slipstream.iss')
if ($LASTEXITCODE -ne 0) { throw 'Inno Setup failed' }

# <- signing of the exes and the setup would go here (signtool), once there is a certificate.
Get-ChildItem $out -Filter '*-setup.exe' | ForEach-Object { "built $($_.FullName)" }
