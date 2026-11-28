# Copies the RevenueCat webhook Authorization value to the clipboard, without showing it, for pasting into
# app.revenuecat.com > Coquina > Project settings > Integrations > Webhooks > (the webhook) > Authorization header.
#
#   pwsh -NoProfile -File D:\VS_Claude\BluegrassDigital\Recipe\Claude\firebase\tools\copy-revenuecat-secret.ps1
#
# The value is the bare secret (no "Bearer "): revenueCatWebhook compares the whole Authorization header with the
# Secret Manager secret REVENUECAT_WEBHOOK_AUTH byte for byte. The PC copy is the DPAPI blob
# %USERPROFILE%\.claude\secrets\coquina-revenuecat-webhook.dpapi (store-secret.ps1 format; this Windows user and
# machine only). Nothing is printed except a confirmation. Clear the clipboard afterwards (copy anything else).
$ErrorActionPreference = 'Stop'
$blob = Join-Path $env:USERPROFILE '.claude\secrets\coquina-revenuecat-webhook.dpapi'
if (-not (Test-Path $blob)) { throw "No stored secret at $blob" }
$value = [Net.NetworkCredential]::new('', (Get-Content -Raw $blob | ConvertTo-SecureString)).Password
Set-Clipboard -Value $value
Write-Host "Copied the RevenueCat webhook Authorization value ($($value.Length) characters) to the clipboard."
