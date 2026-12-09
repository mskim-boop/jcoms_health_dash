import 'dart:io';

/// A dashboard build kept on the MedicalRadar hub (`GET /api/dashboard`).
/// The development PC uploads it (tool/publish_update.py); every dashboard
/// PC downloads and installs it itself.
class DashboardRelease {
  const DashboardRelease({
    required this.version,
    required this.sha256,
    required this.size,
    this.signature,
    this.uploaded,
    this.note,
  });

  /// Build name (the development PC's commit), as in version.txt.
  final String version;
  final String sha256;
  final int size;

  /// Base64 RSA signature of the zip by the development PC's key; the
  /// installer refuses a build without a valid one.
  final String? signature;

  /// When it reached the hub (`YYYY-MM-DD HH:MM:SS`).
  final String? uploaded;
  final String? note;

  /// Null when the hub has no build ({}).
  static DashboardRelease? fromJson(Map<String, dynamic> json) {
    final version = json['version'];
    final sha = json['sha256'];
    final size = json['size'];
    if (version is! String || sha is! String || size is! int) return null;
    final note = json['note'];
    final signature = json['signature'];
    return DashboardRelease(
      version: version,
      sha256: sha,
      size: size,
      signature: signature is String && signature.isNotEmpty ? signature : null,
      uploaded: json['uploaded'] as String?,
      note: note is String && note.isNotEmpty ? note : null,
    );
  }
}

/// Installs a downloaded dashboard build over this one and starts it again.
///
/// The work is done by a PowerShell script that runs after this program
/// exits (Windows keeps a running exe's files locked): it checks the zip's
/// SHA-256 and its signature against [AppUpdater.signingKeyXml] (the
/// development PC's public key), unpacks it, backs the current program up (records/ stays where
/// it is, untouched), copies the new files over and starts the dashboard. If
/// copying fails it puts the backup back and starts the old dashboard.
class AppUpdater {
  AppUpdater({String? installDir})
    : installDir = installDir ?? File(Platform.resolvedExecutable).parent.path;

  final String installDir;

  static const exeName = 'rhc_monitor_v2.exe';

  /// Public half of the development PC's signing key (the private key is
  /// %USERPROFILE%\.medicalradar\dashboard-signing-key.pem there; the same
  /// key as PUBLIC_N in MedicalRadar's server/dashboard_store.py).
  static const signingKeyXml =
      '<RSAKeyValue><Modulus>'
      'tf/p0P7hWtFoTFWaQn4MdAMgbdY+8mB9tfrvbKyvnKp+1RMYr6uMOvTH4vbVD5Dgx8Y7eXi30SwW8NkncZ1h5geiunrseNRK680LQKYI1pOpaaRYgFTzMYApIpbbEUvO'
      'CbbzfLZ9Kktmv+yPC43R6fsErNLq8vkgajLwSB2lbF3giwY6NWZylPfXDLRSqgxHoeho51g2BnAARFUYGoeC3VFvCcTLMSXb6UH8f+nQ1lQiCw+ysJNAgv87HlRLULeT'
      'lpUPhY+txOzW+zMXxMlEacJzZP/6NwYyCfaiwNkhZL6p9CIXP7WRsj0qyutJjXvvL3aBdigSYoI9DhZtYGK4P5THdcu8imXxAmq781A5PpE8EoyzBq9jC+iKs4uSDqHt'
      '3Bz7FZEzDGp0AbNZdeeZj0yjCnJ4pm37QxwSR5leYCZA/EuaJLr4rSaXb+8loB5cpcyD8c1UDG6ClcTvhg2/368kwCQBeAEYjHu5Rsa94J9g/+HGP9SoD+eW4BhoG/sD'
      '</Modulus><Exponent>AQAB</Exponent></RSAKeyValue>';

  /// The build name in version.txt next to the exe; null when there is none
  /// (a development run, or an install made before network updates).
  String? get localVersion {
    final file = File('$installDir\\version.txt');
    if (!file.existsSync()) return null;
    final text = file.readAsStringSync().trim();
    return text.isEmpty ? null : text;
  }

  /// Whether [release] should be offered: a different build than this one,
  /// and this is an installed dashboard (it has version.txt and its exe).
  bool offers(DashboardRelease? release) {
    final local = localVersion;
    return release != null &&
        release.signature != null &&
        local != null &&
        release.version != local &&
        File('$installDir\\$exeName').existsSync();
  }

  /// Where a download goes before it is installed.
  File downloadTarget(DashboardRelease release) => File(
    '${Directory.systemTemp.path}\\rhc_update\\dashboard-${release.version}.zip',
  );

  /// Start the installer script for [zip] and leave this program: the
  /// caller exits right after (the script waits for that).
  Future<void> launchInstaller(
    File zip,
    DashboardRelease release, {
    String keyXml = signingKeyXml,
    int? waitPid,
  }) async {
    final script = File('${zip.parent.path}\\install-update.ps1');
    // The public key goes into the script, not the command line: cmd.exe
    // below would read its < and > as redirections.
    await script.writeAsString(
      installerScript.replaceFirst('__KEY_XML__', keyXml),
      flush: true,
    );
    // Through `cmd /c start`: a console program started with Dart's
    // detached mode gets no console, and powershell.exe then quits before
    // running the script (the 2026-12-09 update of 7d8b3c2 died that way).
    // `start` gives it a console of its own that outlives this program.
    await Process.start('cmd.exe', [
      '/c',
      'start',
      '""',
      '/min',
      'powershell.exe',
      '-NoProfile',
      '-ExecutionPolicy',
      'Bypass',
      '-WindowStyle',
      'Hidden',
      '-File',
      script.path,
      '-WaitPid',
      '${waitPid ?? pid}',
      '-Zip',
      zip.path,
      '-Sha256',
      release.sha256,
      '-Dir',
      installDir,
      '-Signature',
      release.signature ?? '-',
    ], mode: ProcessStartMode.detached);
  }

  /// The installer (written next to the download each time).
  static const installerScript = r'''
param([int]$WaitPid, [string]$Zip, [string]$Sha256, [string]$Dir, [string]$Signature)
$ErrorActionPreference = 'Stop'
$KeyXml = '__KEY_XML__'
$log = Join-Path (Split-Path $Zip) 'install-update.log'
function Log($text) { Add-Content -Path $log -Value ((Get-Date -Format 'yyyy-MM-dd HH:mm:ss') + ' ' + $text) -Encoding UTF8 }
$exe = Join-Path $Dir 'rhc_monitor_v2.exe'
$stage = Join-Path (Split-Path $Zip) 'stage'
$backup = $null
try {
  Log "update $Zip -> $Dir"
  try { Wait-Process -Id $WaitPid -Timeout 60 -ErrorAction SilentlyContinue } catch {}
  Start-Sleep -Milliseconds 500
  if ((Get-FileHash -Algorithm SHA256 -Path $Zip).Hash -ne $Sha256.ToUpper()) { throw 'SHA-256 does not match the hub' }
  if (-not $Signature -or $Signature -eq '-') { throw 'unsigned update' }
  $rsa = New-Object System.Security.Cryptography.RSACryptoServiceProvider
  $rsa.FromXmlString($KeyXml)
  $digest = [System.Security.Cryptography.SHA256]::Create().ComputeHash([System.IO.File]::ReadAllBytes($Zip))
  $oid = [System.Security.Cryptography.CryptoConfig]::MapNameToOID('SHA256')
  if (-not $rsa.VerifyHash($digest, $oid, [Convert]::FromBase64String($Signature))) { throw 'signature does not match the development PC key' }
  Log 'signature ok'
  if (Test-Path $stage) { Remove-Item -Recurse -Force $stage }
  Add-Type -AssemblyName System.IO.Compression.FileSystem
  [System.IO.Compression.ZipFile]::ExtractToDirectory($Zip, $stage)
  if (-not (Test-Path (Join-Path $stage 'rhc_monitor_v2.exe'))) { throw 'rhc_monitor_v2.exe missing in the update' }
  if (Test-Path (Join-Path $stage 'records')) { throw 'the update holds records/' }
  $old = 'unknown'
  if (Test-Path (Join-Path $Dir 'version.txt')) { $old = (Get-Content (Join-Path $Dir 'version.txt') -Raw).Trim() }
  $backup = $Dir + '_update_backup_' + $old
  if (Test-Path $backup) { $backup = $backup + '_' + (Get-Date -Format 'yyyyMMddHHmmss') }
  robocopy $Dir $backup /E /XD (Join-Path $Dir 'records') /R:2 /W:1 /NFL /NDL /NJH /NJS /NP | Out-Null
  if ($LASTEXITCODE -ge 8) { throw "backup failed ($LASTEXITCODE)" }
  Log "backup $backup"
  robocopy $stage $Dir /E /R:5 /W:2 /NFL /NDL /NJH /NJS /NP | Out-Null
  if ($LASTEXITCODE -ge 8) { throw "copy failed ($LASTEXITCODE)" }
  Log 'installed'
  Get-ChildItem -Path (Split-Path $Dir) -Directory -Filter ((Split-Path $Dir -Leaf) + '_update_backup_*') |
    Sort-Object LastWriteTime -Descending | Select-Object -Skip 2 | Remove-Item -Recurse -Force -ErrorAction SilentlyContinue
} catch {
  Log ("failed: " + $_)
  if ($backup -and (Test-Path (Join-Path $backup 'rhc_monitor_v2.exe'))) {
    robocopy $backup $Dir /E /R:5 /W:2 /NFL /NDL /NJH /NJS /NP | Out-Null
    Log "restored $backup"
  }
}
try { if (Test-Path $stage) { Remove-Item -Recurse -Force $stage } } catch {}
Start-Process -FilePath $exe -WorkingDirectory $Dir
Log 'started'
''';
}
