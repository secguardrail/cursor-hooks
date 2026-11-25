# SecGuardRail hook for Cursor: forwards the hook JSON and prints the decision.
# Any failure exits 1, so failClosed in hooks.json decides.
$ErrorActionPreference = "Stop"
$body = [Console]::In.ReadToEnd()
try {
  $r = Invoke-WebRequest -Uri 'https://secguardrail.com/api/hooks/cursor' -Method Post -UseBasicParsing -TimeoutSec 8 `
    -ContentType "application/json" -Body ([Text.Encoding]::UTF8.GetBytes($body)) `
    -Headers @{ Authorization = "Bearer $env:SECGUARDRAIL_HOOK_KEY" }
  [Console]::Out.Write($r.Content)
} catch { exit 1 }
