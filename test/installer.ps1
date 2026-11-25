# Installer checks in a temporary USERPROFILE; your real Cursor hooks are not touched.
#   powershell -NoProfile -ExecutionPolicy Bypass -File .\test\installer.ps1
$ErrorActionPreference = 'Stop'
$Root = Split-Path -Parent $PSScriptRoot
$T = Join-Path ([IO.Path]::GetTempPath()) ("sgr-test-" + [Guid]::NewGuid().ToString('N'))
$RealProfile = $env:USERPROFILE
$env:USERPROFILE = Join-Path $T 'home'
$F = Join-Path $env:USERPROFILE '.cursor\hooks.json'
$S = Join-Path $env:USERPROFILE '.cursor\hooks\secguardrail.ps1'
[void](New-Item -ItemType Directory -Force -Path (Split-Path $F))
$Out = Join-Path $T 'out.txt'

function Pass([string]$m) { Write-Host "PASS  $m" }
function Die([string]$m) { Write-Host "FAIL  $m"; if (Test-Path $Out) { Get-Content $Out | Write-Host }; $env:USERPROFILE = $RealProfile; Remove-Item -Recurse -Force $T; exit 1 }
function Sha([string]$p) { (Get-FileHash -Algorithm SHA256 -LiteralPath $p).Hash }
function Run([string]$name, [string[]]$argv) {
  $ErrorActionPreference = 'Continue'
  & powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $Root $name) @argv *> $Out
  return $LASTEXITCODE
}
function Has([string]$text) { return ((Get-Content -Raw $Out) -replace '\s+', ' ').Contains($text) }
function Read-Json([string]$p) { [IO.File]::ReadAllText($p) | ConvertFrom-Json }
function Write-Raw([string]$p, [string]$s) { [IO.File]::WriteAllBytes($p, [Text.Encoding]::UTF8.GetBytes($s)) }

try {
  # 1. An existing hooks.json with a BOM, tabs, CRLF and a hook on an event SecGuardRail does not use
  $seed = "{`r`n`t`"version`": 1,`r`n`t`"hooks`": {`r`n`t`t`"afterAgentResponse`": [ { `"command`": `"./hooks/log.ps1`" } ],`r`n`t`t`"stop`": []`r`n`t}`r`n}`r`n"
  [IO.File]::WriteAllBytes($F, [byte[]](@(0xEF, 0xBB, 0xBF) + [Text.Encoding]::UTF8.GetBytes($seed)))
  $orig = Sha $F

  if ((Run 'install.ps1' @('-Scope', 'user')) -ne 0) { Die 'install on an existing file' }
  if (-not (Test-Path "$F.secguardrail-backup") -or (Sha "$F.secguardrail-backup") -ne $orig) { Die 'backup missing or different' }
  if (-not (Test-Path $S)) { Die 'hook script was not written' }
  if ((Sha $S) -ne (Sha (Join-Path $Root 'hooks\secguardrail.ps1'))) { Die 'installed hook script differs from hooks\secguardrail.ps1' }
  $c = Read-Json $F
  if ($c.version -ne 1 -or $c.hooks.afterAgentResponse[0].command -ne './hooks/log.ps1') { Die 'existing hooks were not kept' }
  $cmd = "powershell -NoProfile -ExecutionPolicy Bypass -File `"$S`""
  $closed = [ordered]@{ beforeShellExecution = $true; beforeMCPExecution = $true; beforeReadFile = $false; preToolUse = $true; beforeSubmitPrompt = $false
    afterFileEdit = $false; postToolUse = $false; afterMCPExecution = $false; afterShellExecution = $false; stop = $false; sessionStart = $false; sessionEnd = $false }
  foreach ($ev in $closed.Keys) {
    $h = @($c.hooks.$ev)
    if ($h.Count -ne 1 -or $h[0].command -ne $cmd -or $h[0].failClosed -ne $closed[$ev] -or $h[0].timeout -ne 10) { Die "hook $ev is wrong" }
  }
  if ($c.hooks.preToolUse[0].matcher -ne '^(Write|Delete)$') { Die 'preToolUse matcher' }
  Pass 'install merges into existing hooks, copies the script and writes a byte-identical backup'

  $after = Sha $F
  if ((Run 'install.ps1' @('-Scope', 'user')) -ne 0) { Die 'second install' }
  if ((Sha $F) -ne $after -or (Sha "$F.secguardrail-backup") -ne $orig) { Die 'second install changed something' }
  Pass 'running install again changes nothing'

  if ((Run 'uninstall.ps1' @('-Scope', 'user')) -ne 0) { Die 'uninstall' }
  if ((Sha $F) -ne $orig) { Die 'uninstall did not restore the original bytes' }
  if ((Test-Path "$F.secguardrail-backup") -or (Test-Path $S)) { Die 'backup or hook script left behind' }
  Pass 'uninstall restores the original byte for byte (BOM and CRLF included) and removes the script'

  Write-Raw $F '{ "version": 1, "hooks": { '
  $bad = Sha $F
  if ((Run 'install.ps1' @('-Scope', 'user')) -eq 0) { Die 'invalid JSON was accepted' }
  if (-not (Has 'not valid JSON')) { Die 'no clear message for invalid JSON' }
  if ((Sha $F) -ne $bad -or (Test-Path "$F.secguardrail-backup") -or (Test-Path $S)) { Die 'invalid JSON case changed something' }
  Pass 'refuses a file that is not valid JSON, changes nothing'

  Write-Raw $F '{"version":1,"hooks":{"beforeShellExecution":[{"command":"./hooks/my-check.ps1"}]}}'
  $bad = Sha $F
  if ((Run 'install.ps1' @('-Scope', 'user')) -eq 0) { Die 'conflicting beforeShellExecution hook was accepted' }
  if (-not (Has 'already has a beforeShellExecution hook')) { Die 'no clear message for a conflicting hook' }
  if ((Sha $F) -ne $bad -or (Test-Path "$F.secguardrail-backup") -or (Test-Path $S)) { Die 'conflict case changed something' }
  Pass 'refuses an existing hook on the same event, changes nothing'

  Write-Raw $F '{"version":2,"hooks":{}}'
  if ((Run 'install.ps1' @('-Scope', 'user')) -eq 0) { Die 'version 2 was accepted' }
  Pass 'refuses an unknown hooks.json version'

  Remove-Item $F
  if ((Run 'install.ps1' @('-Scope', 'user')) -ne 0) { Die 'install with no hooks.json' }
  if ((Run 'uninstall.ps1' @('-Scope', 'user')) -ne 0) { Die 'uninstall of a new file' }
  if ((Test-Path $F) -or (Test-Path "$F.secguardrail-absent") -or (Test-Path $S)) { Die 'new file not removed' }
  Pass 'a hooks.json the installer created is removed again'

  $repo = Join-Path $T 'repo'
  [void](New-Item -ItemType Directory -Force -Path $repo)
  if ((Run 'install.ps1' @('-Scope', 'project', '-ProjectDir', $repo)) -ne 0) { Die 'project install' }
  $pc = Read-Json (Join-Path $repo '.cursor\hooks.json')
  if ($pc.hooks.beforeShellExecution[0].command -ne 'powershell -NoProfile -ExecutionPolicy Bypass -File .cursor/hooks/secguardrail.ps1') { Die 'project command is not relative to the project root' }
  if ((Run 'uninstall.ps1' @('-Scope', 'project', '-ProjectDir', $repo)) -ne 0) { Die 'project uninstall' }
  if ((Test-Path (Join-Path $repo '.cursor\hooks.json')) -or (Test-Path (Join-Path $repo '.cursor\hooks\secguardrail.ps1'))) { Die 'project files not removed' }
  Pass 'project scope writes and removes .cursor\hooks.json'
  Write-Host 'All installer checks passed.'
} finally {
  $env:USERPROFILE = $RealProfile
  if (Test-Path $T) { Remove-Item -Recurse -Force $T }
}
exit 0
