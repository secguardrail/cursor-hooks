# Runs hooks\secguardrail.ps1 the way Cursor does for beforeReadFile on .env and checks
# that SecGuardRail denies it (the default "Block .env file access" policy).
#   $env:SECGUARDRAIL_HOOK_KEY = "grcc_..."; powershell -NoProfile -ExecutionPolicy Bypass -File .\test\blocked-action.ps1
$ErrorActionPreference = 'Continue'
$Root = Split-Path -Parent $PSScriptRoot
if (-not $env:SECGUARDRAIL_HOOK_KEY) { [Console]::Error.WriteLine('Set SECGUARDRAIL_HOOK_KEY to your Cursor agent key.'); exit 2 }
$payload = '{"conversation_id":"secguardrail-test","generation_id":"secguardrail-test","hook_event_name":"beforeReadFile","workspace_roots":["C:\\secguardrail-test"],"file_path":"C:\\secguardrail-test\\.env","content":""}'
$out = $payload | & powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $Root 'hooks\secguardrail.ps1')
if ($LASTEXITCODE -ne 0) { Write-Host 'FAIL  the hook script exited non-zero (a refused key or no connection); Cursor would apply failClosed.'; exit 1 }
$text = ($out | Out-String).Trim()
try { $reply = $text | ConvertFrom-Json } catch { $reply = $null }
if ($reply -and $reply.permission -eq 'deny') { Write-Host "PASS  beforeReadFile .env was denied: $text"; exit 0 }
Write-Host "FAIL  expected a deny, got: $text"
exit 1
