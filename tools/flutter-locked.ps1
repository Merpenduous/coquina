# Runs one Gradle-backed `flutter build` under the SAME machine-wide mutex as the Kotlin app's
# Claude\android\tools\gradle-locked.ps1, so a Flutter Android build and a Kotlin Gradle build never run at once
# (this PC has ~16 GB, often ~2.5 GB free; two Gradle builds exhaust it). Output goes to a log file and the
# errors plus the tail are printed, so the build is never killed by a closed pipe.
#
#   powershell -File tools\flutter-locked.ps1 build apk --debug
#   powershell -File tools\flutter-locked.ps1 build apk --profile
#   powershell -File tools\flutter-locked.ps1 build appbundle        (release: needs the upload key)
#
# Only `flutter build` belongs here. `flutter test`, `analyze` and `pub get` run no Gradle: run them directly.
# Refused on purpose (see HANDOVER.md "Rules"):
#   install          uninstalls the installed app first, even before an APK exists: on a phone with Coquina from
#                    Play that deletes recipe.db, settings and photos. Use `adb install -r <apk>` (fails safely).
#   run / drive      stay resident (would hold the machine-wide lock for hours) and, for --release, fall back to
#                    uninstalling the Play copy when the install fails. Build here, `adb install -r`, then
#                    `flutter attach` directly for hot reload.
#   attach           resident and needs no Gradle; run it directly.
# Never start this script from gradle-locked.ps1 (or the other way round): both wait forever for the same mutex.
#
# Deliberately no param() block: with one, PowerShell binds `--debug` to its own -Debug switch and drops it, so
# `build apk --debug` silently became a release build (seen 2026-11-24). Plain $args passes every word through.
$FlutterArgs = @($args)

if ($FlutterArgs.Count -eq 0) {
    Write-Host 'Usage: tools\flutter-locked.ps1 build apk --debug   (or another `flutter build` command)'
    exit 2
}

# The flutter command is the first word that is not an option (global options such as -v may come first).
$command = @($FlutterArgs | Where-Object { $_ -notlike '-*' } | Select-Object -First 1)
$command = if ($command.Count -gt 0) { $command[0].ToLowerInvariant() } else { '' }
if ($command -in @('install', 'run', 'drive', 'attach')) {
    Write-Host "Refusing 'flutter $command' through the build lock:"
    switch ($command) {
        'install' { Write-Host '  it uninstalls the app first, deleting its data (the Play copy cannot be updated by a local build).' }
        'attach'  { Write-Host '  it stays resident and runs no Gradle; run it directly.' }
        default   { Write-Host '  it stays resident (holding the lock), and with --release it can uninstall the Play copy.' }
    }
    Write-Host '  Build with: tools\flutter-locked.ps1 build apk --debug'
    Write-Host '  Install:    adb install -r build\app\outputs\flutter-apk\app-debug.apk   (keeps data; fails safely)'
    Write-Host '  Hot reload: start the app on the phone, then run `flutter attach` directly.'
    exit 2
}
if ($command -ne 'build') {
    Write-Host "Only 'flutter build ...' needs the Gradle lock; run 'flutter $command' directly."
    exit 2
}

$root = Split-Path -Parent $PSScriptRoot
$flutter = if ($env:FLUTTER_ROOT) { Join-Path $env:FLUTTER_ROOT 'bin\flutter.bat' } else { 'C:\src\flutter\bin\flutter.bat' }
if (-not (Test-Path -LiteralPath $flutter)) { Write-Host "flutter not found at $flutter (set FLUTTER_ROOT)"; exit 1 }

function Wait-ForOrphanBuild {
    # An abandoned mutex means the last holder's PowerShell died, but its hidden build usually keeps running.
    # Wait until no Gradle wrapper for either Recipe project is alive before building beside it.
    while ($true) {
        $orphans = @(Get-CimInstance Win32_Process -Filter "Name='java.exe'" -ErrorAction SilentlyContinue |
            Where-Object { $_.CommandLine -match 'GradleWrapperMain' -and $_.CommandLine -match 'Recipe\\Claude\\(android|coquina_flutter)' })
        if ($orphans.Count -eq 0) { return }
        Write-Host "A previous build is still running (PID $($orphans[0].ProcessId)); waiting for it to finish..."
        Start-Sleep -Seconds 5
    }
}

# Take the lock, or do not build at all (fail closed).
$mutex = $null
$owned = $false
$p = $null
$code = 1
$prevEap = $ErrorActionPreference
$ErrorActionPreference = 'Stop'
try {
    # Same name, character for character: kernel object names are case-sensitive.
    $mutex = [System.Threading.Mutex]::new($false, 'Global\RecipeAndroidGradle')
    Write-Host 'Waiting for the Gradle lock (shared with the Kotlin app)...'
    try {
        [void]$mutex.WaitOne()
        $owned = $true
    }
    catch [System.Threading.AbandonedMutexException] {
        $owned = $true   # Windows hands an abandoned mutex to the waiter.
        Write-Host 'The previous lock holder exited without releasing the lock.'
        Wait-ForOrphanBuild
    }
}
catch {
    Write-Host "Could not take the Gradle lock ($($_.Exception.Message)); not building."
}
finally {
    $ErrorActionPreference = $prevEap
}
if (-not $owned) {
    if ($mutex) { $mutex.Dispose() }
    exit 1
}

try {
    $log = Join-Path $root ('build\flutter-' + [guid]::NewGuid().ToString('N').Substring(0, 8) + '.log')
    New-Item -ItemType Directory -Force (Split-Path $log) | Out-Null
    $argLine = (@($FlutterArgs) | ForEach-Object { if ($_ -match '[\s&|<>^]') { '"' + $_ + '"' } else { $_ } }) -join ' '
    $ErrorActionPreference = 'Continue'
    # Run through cmd so stderr reaches the log as plain text (under Windows PowerShell 5 with
    # $ErrorActionPreference = 'Stop', `*>` turns the first stderr line into a terminating error).
    # `call "<flutter.bat>"`: a full path, so NoDefaultCurrentDirectoryInExePath never matters, and the line does not
    # start with a quote, so cmd /c keeps the quotes intact.
    # Start-Process with an explicit working directory and a hidden window, and not -Wait: a Gradle daemon started by
    # the build would keep -Wait (and an inherited console) hanging for hours.
    $p = Start-Process -FilePath 'cmd.exe' -ArgumentList "/d /c call `"$flutter`" $argLine > `"$log`" 2>&1" `
        -WorkingDirectory $root -WindowStyle Hidden -PassThru
    $null = $p.Handle
    # Poll instead of one blocking wait, so Ctrl+C reaches PowerShell and the finally block can stop the build.
    while (-not $p.WaitForExit(1000)) { }
    $code = $p.ExitCode
    if ($null -eq $code) { $code = 1 }
    $ErrorActionPreference = $prevEap
    # Errors first (Gradle failures, Dart/Kotlin compile errors), then the tail.
    Select-String -Path $log -Pattern 'FAILURE|What went wrong|BUILD FAILED|Gradle task .* failed|^e: |Error: |error:|\[!\]' |
        ForEach-Object { $_.Line }
    Write-Host '----- tail -----'
    Get-Content $log -Tail 25
    Write-Host "Full log: $log  (exit $code)"
    exit $code
}
finally {
    # Interrupted (Ctrl+C)? Stop the hidden build tree too, so nothing keeps building after the lock is released.
    if ($p -and -not $p.HasExited) { & taskkill.exe /T /F /PID $p.Id 2>&1 | Out-Null }
    if ($owned) { $mutex.ReleaseMutex() }
    $mutex.Dispose()
}
