# One Android release: bump, goldens, analyze, tests, commit, push, build (with Dart symbols), copy, upload to Play
# INTERNAL. Stops at the first failure. Play internal needs no ask (HANDOVER.md "Permissions"); any other track does.
#
#   pwsh -NoProfile -File tools\release.ps1 -Ver 1.0.12 -Code 112 -Message "1.0.12 (112): ..."
#
# Symbols (from 1.0.12): --split-debug-info writes app.android-<abi>.symbols to Recipe\Outputs\releases\symbols\<ver>\.
# They match THIS build only (a rebuild without them is a different binary), so they are made at release time and
# kept. To read an ANR or crash from Play: `flutter symbolize -d <that folder>\app.android-arm64.symbols -i trace.txt`,
# or llvm-symbolizer (Android NDK) with `--obj=<symbols file> 0x<abs pc>` for Play's "abs" addresses.
# Before 1.0.12 no symbols were kept; HANDOVER.md "Reading a Play ANR" says how 1.0.11's were recovered.
param([Parameter(Mandatory)][string]$Ver, [Parameter(Mandatory)][int]$Code, [Parameter(Mandatory)][string]$Message,
      [switch]$SkipBump, [switch]$SkipTests)
$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent $PSScriptRoot
$rel = [IO.Path]::GetFullPath((Join-Path $repo '..\..\Outputs\releases'))
$symbols = Join-Path $rel "symbols\$Ver"
Set-Location $repo
function Step($name, [scriptblock]$b) { Write-Host "=== $name"; & $b; if ($LASTEXITCODE -ne 0) { throw "$name failed ($LASTEXITCODE)" } }
if (-not $SkipBump) {
  $p = Get-Content pubspec.yaml -Raw
  $p = [regex]::Replace($p, '(?m)^version:\s*\S+', "version: $Ver+$Code")
  [IO.File]::WriteAllText("$repo\pubspec.yaml", $p)
  $a = Get-Content lib\app_version.dart -Raw
  $a = [regex]::Replace($a, "defaultValue: '[^']*'", "defaultValue: '$Ver ($Code)'")
  [IO.File]::WriteAllText("$repo\lib\app_version.dart", $a)
  Step 'goldens' { powershell -File tools\test-locked.ps1 flutter test --update-goldens test/features/account/photo_backup_settings_test.dart test/features/account/delete_account_test.dart }
}
if (-not $SkipTests) {
  Step 'analyze' { powershell -File tools\test-locked.ps1 flutter analyze }
  Step 'flutter test' { powershell -File tools\test-locked.ps1 flutter test }
  Step 'dart test domain' { powershell -File tools\test-locked.ps1 dart test test/domain }
}
Step 'git add' { git add -A }
Step 'git commit' { git commit -q -m "$Message`n`nCo-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>" }
$pushed = $false
foreach ($i in 1..4) { git push -q origin main; if ($LASTEXITCODE -eq 0) { $pushed = $true; break }; Start-Sleep -Seconds (2 * $i) }
if (-not $pushed) { throw 'push failed' }
New-Item -ItemType Directory -Force $symbols | Out-Null
Step 'build' { powershell -NoProfile -File tools\flutter-locked.ps1 build appbundle --release --dart-define-from-file=android-dart-defines.json "--split-debug-info=$symbols" }
if (-not (Test-Path (Join-Path $symbols 'app.android-arm64.symbols'))) { throw "no arm64 symbols in $symbols" }
$dest = Join-Path $rel "coquina-$Ver-$Code.aab"
Copy-Item build\app\outputs\bundle\release\app-release.aab $dest -Force
Step 'publish' { pwsh -NoProfile -File tools\publish-internal.ps1 -Aab $dest -Confirm $Ver }
Write-Host "RELEASED $Ver ($Code) at $(git rev-parse --short HEAD); symbols in $symbols"
