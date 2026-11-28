# Coquina only (project recipe-14bb2). Todd runs this himself:
#   powershell -NoProfile -File D:\VS_Claude\BluegrassDigital\Recipe\Claude\firebase\tools\grant-temp-admin.ps1
# Grants coquina-deployer extra roles that EXPIRE 2026-11-30 18:00 UTC, makes sure it has a JSON key, and stores
# the key in the DPAPI secret store (coquina-deployer). Safe to re-run: roles already bound with this condition are
# skipped, an existing key file is reused. Never touches any other project. Key contents are never printed.
$ErrorActionPreference = 'Stop'
$project = 'recipe-14bb2'
$account = 'todd@bluegrass.digital'
$sa      = 'coquina-deployer@recipe-14bb2.iam.gserviceaccount.com'
$member  = "serviceAccount:$sa"
$title   = 'temp-admin-7d'
$expr    = 'request.time < timestamp("2026-11-30T18:00:00Z")'
$roles = 'roles/run.admin','roles/storage.admin','roles/secretmanager.admin','roles/serviceusage.serviceUsageAdmin',
         'roles/oauthconfig.editor','roles/logging.viewer','roles/cloudscheduler.admin','roles/artifactregistry.admin'

# The condition goes in a YAML file: Windows PowerShell 5.1 strips the double quotes inside a --condition argument,
# which made gcloud reject the expression (INVALID_ARGUMENT).
$condFile = Join-Path $env:TEMP ("coquina-cond-" + [guid]::NewGuid().ToString('N').Substring(0, 8) + ".yaml")
$yaml = "expression: 'request.time < timestamp(""2026-11-30T18:00:00Z"")'`ntitle: $title`ndescription: Coquina temp admin, expires Nov 30 2026`n"
[IO.File]::WriteAllText($condFile, $yaml)
try {
    $policy = gcloud projects get-iam-policy $project --format=json --account $account | Out-String | ConvertFrom-Json
    foreach ($r in $roles) {
        $have = @($policy.bindings | Where-Object {
            $_.role -eq $r -and ($_.members -contains $member) -and $_.condition -and $_.condition.title -eq $title
        }).Count -gt 0
        if ($have) { Write-Host "Already granted (with expiry): $r"; continue }
        Write-Host "Granting $r (until 2026-11-30 18:00 UTC)..."
        gcloud projects add-iam-policy-binding $project --member=$member --role=$r --condition-from-file=$condFile --account $account --format=none
        if ($LASTEXITCODE -ne 0) { throw "Grant failed for $r" }
    }
} finally {
    Remove-Item -LiteralPath $condFile -ErrorAction SilentlyContinue
}

$keyFile = 'C:\Users\todd\keys\coquina-deployer.json'
if (Test-Path $keyFile) {
    Write-Host "Using the existing key file $keyFile (no new key created)."
} else {
    gcloud iam service-accounts keys create $keyFile --iam-account=$sa --project $project --account $account
    if ($LASTEXITCODE -ne 0) { throw "Key creation failed" }
}
$raw = Get-Content -LiteralPath $keyFile -Raw
if ((($raw | ConvertFrom-Json).client_email) -ne $sa) { throw "$keyFile is not a coquina-deployer key; not storing it." }
$blob = Join-Path $env:USERPROFILE '.claude\secrets\coquina-deployer.dpapi'
Set-Content -LiteralPath $blob -Value (ConvertFrom-SecureString (ConvertTo-SecureString $raw -AsPlainText -Force)) -NoNewline
$s = Get-Content -LiteralPath $blob -Raw | ConvertTo-SecureString
$b = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($s)
try { $ok = ([Runtime.InteropServices.Marshal]::PtrToStringBSTR($b) -ceq $raw) } finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($b) }
$raw = $null
Write-Host "Key stored in DPAPI (coquina-deployer): round trip $ok. Plain file kept at $keyFile until you say delete."
Write-Host "Done. Tell Claude 'deployer done' so it can verify the roles and key ID."
