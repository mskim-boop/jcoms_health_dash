$ErrorActionPreference='Stop'
$project=(Resolve-Path (Join-Path $PSScriptRoot '..')).Path
Push-Location $project
try {
  & flutter build windows --release --no-pub
  if ($LASTEXITCODE) { throw 'Windows build failed' }
  $work=Join-Path ([IO.Path]::GetTempPath()) ('jcoms-pack-'+[Guid]::NewGuid().ToString('N'))
  $payload=Join-Path $work 'payload'
  [void][IO.Directory]::CreateDirectory($payload)
  Get-ChildItem -LiteralPath 'build/windows/x64/runner/Release' | Copy-Item -Destination $payload -Recurse
  $records=Join-Path $payload 'records'
  [void][IO.Directory]::CreateDirectory($records)
  Copy-Item -LiteralPath '../../patient info.xlsx','../../DATA' -Destination $records -Recurse
  $vswhere=Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio/Installer/vswhere.exe'
  $vs=& $vswhere -latest -products '*' -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath
  $crt=Get-ChildItem (Join-Path $vs 'VC/Redist/MSVC/*/x64/Microsoft.VC*.CRT') -Directory | Sort-Object FullName -Descending | Select-Object -First 1
  if (!$crt) { throw 'VC runtime missing' }
  Get-ChildItem -LiteralPath $crt.FullName -Filter '*.dll' | Copy-Item -Destination $payload
  Add-Type -AssemblyName System.IO.Compression.FileSystem
  $zip=Join-Path $work 'dashboard.zip'
  [IO.Compression.ZipFile]::CreateFromDirectory($payload,$zip)
  $compiler=Join-Path $env:WINDIR 'Microsoft.NET/Framework64/v4.0.30319/csc.exe'
  $output=Join-Path $work 'JCOMS-V2.exe'
  & $compiler /nologo /target:winexe /platform:x64 /codepage:65001 /reference:System.IO.Compression.dll /reference:System.IO.Compression.FileSystem.dll "/resource:$zip,dashboard.zip" "/out:$output" (Join-Path $PSScriptRoot 'PortableLauncher.cs')
  if ($LASTEXITCODE) { throw 'Packaging failed' }
  Copy-Item -LiteralPath $output -Destination (Join-Path $project 'JCOMS-V2.exe')
} finally {
  Pop-Location
  if ($work -and (Test-Path -LiteralPath $work)) {
    $resolved=(Resolve-Path -LiteralPath $work).Path
    if ([IO.Path]::GetDirectoryName($resolved) -eq [IO.Path]::GetTempPath().TrimEnd('\') -and [IO.Path]::GetFileName($resolved) -match '^jcoms-pack-[0-9a-f]{32}$') { Remove-Item -LiteralPath $resolved -Recurse -Force }
  }
}