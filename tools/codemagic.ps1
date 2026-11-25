# Codemagic for Coquina: list builds, show one (steps + the failing step's log), start ios-testflight.
#
#   pwsh -NoProfile -File tools\codemagic.ps1                       list the last builds
#   pwsh -NoProfile -File tools\codemagic.ps1 -Show latest          steps of the newest build; a failed step's log tail
#   pwsh -NoProfile -File tools\codemagic.ps1 -Show <buildId>
#   pwsh -NoProfile -File tools\codemagic.ps1 -Start -Confirm ios-testflight [-Branch main]
#
# Todd, 2026-11-25: Claude may start iPhone builds, but ASKS TODD FIRST which build to start, every time. Each build
# costs ~45-60 of the 500 free Mac minutes a month; never start one in a retry loop. -Confirm must repeat the workflow
# name so a start is never an accident.
#
# Token: DPAPI blob C:\Users\todd\.claude\secrets\codemagic-api-token.dpapi (stored by D:\VS_Claude\tools\
# store-secret.ps1, read with ConvertTo-SecureString). Never printed, logged or written anywhere else.
param(
    [string]$Show,
    [switch]$Start,
    [string]$Confirm,
    [string]$Branch = 'main',
    [int]$Count = 5,
    [int]$LogLines = 60
)
$ErrorActionPreference = 'Stop'

$AppId = '6b06e819f858137d0b73625c'   # Codemagic app "coquina" (github.com/Merpenduous/coquina)
$Workflow = 'ios-testflight'
$Api = 'https://api.codemagic.io'

function Get-Token {
    $path = Join-Path $env:USERPROFILE '.claude\secrets\codemagic-api-token.dpapi'
    if (-not (Test-Path -LiteralPath $path)) { throw "No token at $path (store it with D:\VS_Claude\tools\store-secret.ps1 -Name codemagic-api-token)" }
    $sec = Get-Content -LiteralPath $path -Raw | ConvertTo-SecureString
    return [Net.NetworkCredential]::new('', $sec).Password
}
$Headers = @{ 'x-auth-token' = (Get-Token) }

function Invoke-Cm([string]$Method, [string]$Path, $Body) {
    $args = @{ Method = $Method; Uri = "$Api$Path"; Headers = $Headers; TimeoutSec = 60 }
    if ($null -ne $Body) { $args.Body = ($Body | ConvertTo-Json -Compress); $args.ContentType = 'application/json' }
    return Invoke-RestMethod @args
}

function Format-Build($b) {
    $commit = if ($b.commit -and $b.commit.hash) { $b.commit.hash.Substring(0, 7) } else { '-------' }
    '{0}  #{1,-3} {2,-10} {3} {4}  started {5}' -f $b._id, $b.index, $b.status, $b.branch, $commit, $b.startedAt
}

if ($Start) {
    if ($Confirm -ne $Workflow) { Write-Host "Refused: add -Confirm $Workflow (and ask Todd first which build to start)."; exit 2 }
    $remote = (git ls-remote origin "refs/heads/$Branch" 2>$null) -split "`t" | Select-Object -First 1
    if (-not $remote) { Write-Host "Refused: branch '$Branch' not found on origin."; exit 2 }
    Write-Host "Starting $Workflow on $Branch at $($remote.Substring(0, 7)) (what GitHub has now)."
    $r = Invoke-Cm 'POST' '/builds' @{ appId = $AppId; workflowId = $Workflow; branch = $Branch }
    Write-Host "Build started: $($r.buildId)"
    Write-Host "Check it with: pwsh -NoProfile -File tools\codemagic.ps1 -Show $($r.buildId)"
    exit 2
}

if ($Show) {
    $id = $Show
    if ($Show -eq 'latest') { $id = (Invoke-Cm 'GET' "/builds?appId=$AppId").builds[0]._id }
    $b = (Invoke-Cm 'GET' "/builds/$id").build
    Write-Host (Format-Build $b)
    foreach ($a in $b.buildActions) { Write-Host ('  {0,-9} {1}' -f $a.status, $a.name) }
    $failed = $b.buildActions | Where-Object { $_.status -eq 'failed' } | Select-Object -First 1
    if ($failed) {
        Write-Host "`n----- log tail: $($failed.name) -----"
        foreach ($s in @($failed.subactions)) {
            if (-not $s.logUrl) { continue }
            $text = "$(Invoke-RestMethod -Uri $s.logUrl -Headers $Headers -TimeoutSec 60)" -replace "`r", ''
            ($text -split "`n") | Select-Object -Last $LogLines | ForEach-Object { Write-Host $_ }
        }
    }
    exit 2
}

$list = Invoke-Cm 'GET' "/builds?appId=$AppId"
$list.builds | Select-Object -First $Count | ForEach-Object { Write-Host (Format-Build $_) }
exit 2
