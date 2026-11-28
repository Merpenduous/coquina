# Runs ONE command as the coquina-deployer service account (project recipe-14bb2 only).
#   powershell -NoProfile -File D:\VS_Claude\BluegrassDigital\Recipe\Claude\firebase\tools\with-deployer.ps1 firebase deploy --only functions --project recipe-14bb2
# The key is decrypted from the DPAPI store (coquina-deployer, this Windows user only) into a temp file that only the
# child command sees through GOOGLE_APPLICATION_CREDENTIALS, and the temp file is deleted afterwards. Never prints the key.
# Refuses any command line that mentions another project id.
param([Parameter(Mandatory = $true, ValueFromRemainingArguments = $true)][string[]]$Command)
$ErrorActionPreference = 'Stop'
$line = $Command -join ' '
if ($line -match 'life-ring' -or ($line -match '--project[ =](\S+)' -and $Matches[1] -ne 'recipe-14bb2')) {
    Write-Host "Refusing: with-deployer only runs commands for project recipe-14bb2." -ForegroundColor Red; exit 1
}
$blob = Join-Path $env:USERPROFILE '.claude\secrets\coquina-deployer.dpapi'
if (-not (Test-Path -LiteralPath $blob)) { Write-Host "No DPAPI secret coquina-deployer found." -ForegroundColor Red; exit 1 }
$tmp = Join-Path $env:TEMP ("cqd-" + [guid]::NewGuid().ToString('N') + ".json")
$prev = $env:GOOGLE_APPLICATION_CREDENTIALS
# An empty, throw-away config dir hides the firebase CLI login (configstore lives under XDG_CONFIG_HOME), so the
# child can only authenticate with the service-account key.
$cfg = Join-Path $env:TEMP ("cqd-cfg-" + [guid]::NewGuid().ToString('N'))
$prevXdg = $env:XDG_CONFIG_HOME
$code = 1
try {
    $s = Get-Content -LiteralPath $blob -Raw | ConvertTo-SecureString
    $b = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($s)
    try { [IO.File]::WriteAllText($tmp, [Runtime.InteropServices.Marshal]::PtrToStringBSTR($b)) } finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($b) }
    $env:GOOGLE_APPLICATION_CREDENTIALS = $tmp
    New-Item -ItemType Directory -Force $cfg | Out-Null
    $env:XDG_CONFIG_HOME = $cfg
    $exe = $Command[0]
    $rest = @($Command | Select-Object -Skip 1)
    & $exe @rest
    $code = $LASTEXITCODE
} finally {
    if ($null -eq $prev) { Remove-Item Env:GOOGLE_APPLICATION_CREDENTIALS -ErrorAction SilentlyContinue } else { $env:GOOGLE_APPLICATION_CREDENTIALS = $prev }
    Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
    if ($null -eq $prevXdg) { Remove-Item Env:XDG_CONFIG_HOME -ErrorAction SilentlyContinue } else { $env:XDG_CONFIG_HOME = $prevXdg }
    Remove-Item -LiteralPath $cfg -Recurse -Force -ErrorAction SilentlyContinue
}
exit $code
