# Runs one `flutter test`, `dart test` or `flutter analyze` at a time across every session and agent on this PC
# (mutex Global\CoquinaFlutterTest), so parallel porting agents never exhaust the ~16 GB machine. It does NOT share
# the Gradle lock: a test run and a Gradle build may overlap. Output goes to build\test-<id>.log; failures and the
# tail are printed.
#
#   powershell -File tools\test-locked.ps1 flutter test test/domain/units
#   powershell -File tools\test-locked.ps1 dart test test/domain/units        (plain VM: fails if dart:ui is reachable)
#   powershell -File tools\test-locked.ps1 flutter analyze lib/domain test/domain
#
# No param() block on purpose: PowerShell would bind words like --debug / -v to its own common parameters.
$a = @($args)
if ($a.Count -lt 2 -or $a[0] -notin @('flutter', 'dart') -or $a[1] -notin @('test', 'analyze')) {
    Write-Host 'Usage: tools\test-locked.ps1 (flutter|dart) (test|analyze) [paths and options]'
    exit 2
}
$root = Split-Path -Parent $PSScriptRoot
$sdk = if ($env:FLUTTER_ROOT) { $env:FLUTTER_ROOT } else { 'C:\src\flutter' }
$exe = Join-Path $sdk ('bin\' + $a[0] + '.bat')
if (-not (Test-Path -LiteralPath $exe)) { Write-Host "Not found: $exe"; exit 1 }
$rest = @($a | Select-Object -Skip 1)

$mutex = $null
$owned = $false
$p = $null
$code = 1
try {
    $mutex = [System.Threading.Mutex]::new($false, 'Global\CoquinaFlutterTest')
    Write-Host 'Waiting for the test lock...'
    try { [void]$mutex.WaitOne(); $owned = $true }
    catch [System.Threading.AbandonedMutexException] { $owned = $true }
}
catch { Write-Host "Could not take the test lock ($($_.Exception.Message)); not running." }
if (-not $owned) { if ($mutex) { $mutex.Dispose() }; exit 1 }

try {
    $log = Join-Path $root ('build\test-' + [guid]::NewGuid().ToString('N').Substring(0, 8) + '.log')
    New-Item -ItemType Directory -Force (Split-Path $log) | Out-Null
    $argLine = ($rest | ForEach-Object { if ($_ -match '[\s&|<>^]') { '"' + $_ + '"' } else { $_ } }) -join ' '
    $p = Start-Process -FilePath 'cmd.exe' -ArgumentList "/d /c call `"$exe`" $argLine > `"$log`" 2>&1" `
        -WorkingDirectory $root -WindowStyle Hidden -PassThru
    $null = $p.Handle
    while (-not $p.WaitForExit(1000)) { }
    $code = $p.ExitCode
    if ($null -eq $code) { $code = 1 }
    # Failures first (test errors with their Expected/Actual lines, analyzer errors), then the tail.
    Select-String -Path $log -Pattern '\[E\]|Expected:|Actual:|Which:|^\s+error -|^\s+warning -|^\s+info -|Error:|Failed to load|Some tests failed' |
        Select-Object -First 80 | ForEach-Object { $_.Line }
    Write-Host '----- tail -----'
    Get-Content $log -Tail 15
    Write-Host "Full log: $log  (exit $code)"
    exit $code
}
finally {
    if ($p -and -not $p.HasExited) { & taskkill.exe /T /F /PID $p.Id 2>&1 | Out-Null }
    if ($owned) { $mutex.ReleaseMutex() }
    $mutex.Dispose()
}
