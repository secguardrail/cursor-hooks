# SecGuardRail for Cursor: adds the SecGuardRail hooks to Cursor.
#
#   powershell -NoProfile -ExecutionPolicy Bypass -File .\install.ps1 [-Scope user|project|enterprise] [-ProjectDir DIR]
#
#   -Scope user        %USERPROFILE%\.cursor\hooks.json (default)
#   -Scope project     DIR\.cursor\hooks.json (DIR is the current folder unless set)
#   -Scope enterprise  C:\ProgramData\Cursor\hooks.json (run as administrator)
#
# What it does:
#   - Writes the hook script to DIR/hooks/secguardrail.ps1 (the same script
#     as hooks/ in this repository).
#   - Keeps every hook you already have and adds the SecGuardRail hooks (the
#     settings shown in hooks.example.json, failClosed set per tool class).
#   - Saves hooks.json as hooks.json.secguardrail-backup before it writes, so
#     the uninstaller can put the original back byte for byte.
#   - Changes nothing and exits 1 when hooks.json is not valid JSON, has a
#     version other than 1, or one of these events already has a hook that is
#     not from SecGuardRail.
#   - Running it again changes nothing.
# The key is not written anywhere: the script reads it from SECGUARDRAIL_HOOK_KEY.
param(
  [ValidateSet('user', 'project', 'enterprise')][string]$Scope = 'user',
  [string]$ProjectDir = (Get-Location).Path
)
$UserHome = if ($env:USERPROFILE) { $env:USERPROFILE } else { $HOME }
$Dir = switch ($Scope) {
  'user' { Join-Path $UserHome '.cursor' }
  'project' { Join-Path $ProjectDir '.cursor' }
  'enterprise' { Join-Path $env:ProgramData 'Cursor' }
}
$File = Join-Path $Dir 'hooks.json'
# Project hooks run from the project root; user and enterprise hooks get the full path
$Command = if ($Scope -eq 'project') { 'powershell -NoProfile -ExecutionPolicy Bypass -File .cursor/hooks/secguardrail.ps1' } else { "powershell -NoProfile -ExecutionPolicy Bypass -File `"$(Join-Path (Join-Path $Dir 'hooks') 'secguardrail.ps1')`"" }
if ($Command.Split('"').Count -gt 3) { [Console]::Error.WriteLine("SecGuardRail: $Dir has a quote in it; install with -Scope project instead. Nothing was changed."); exit 1 }
# The hooks.json and hook script the SecGuardRail dashboard generates (Integrations > Cursor)
$HooksJson = @'
{
  "version": 1,
  "hooks": {
    "beforeShellExecution": [
      {
        "command": "__SECGUARDRAIL_COMMAND__",
        "timeout": 10,
        "failClosed": true
      }
    ],
    "beforeMCPExecution": [
      {
        "command": "__SECGUARDRAIL_COMMAND__",
        "timeout": 10,
        "failClosed": true
      }
    ],
    "beforeReadFile": [
      {
        "command": "__SECGUARDRAIL_COMMAND__",
        "timeout": 10,
        "failClosed": false
      }
    ],
    "preToolUse": [
      {
        "command": "__SECGUARDRAIL_COMMAND__",
        "timeout": 10,
        "failClosed": true,
        "matcher": "^(Write|Delete)$"
      }
    ],
    "beforeSubmitPrompt": [
      {
        "command": "__SECGUARDRAIL_COMMAND__",
        "timeout": 10,
        "failClosed": false
      }
    ],
    "afterFileEdit": [
      {
        "command": "__SECGUARDRAIL_COMMAND__",
        "timeout": 10,
        "failClosed": false
      }
    ],
    "postToolUse": [
      {
        "command": "__SECGUARDRAIL_COMMAND__",
        "timeout": 10,
        "failClosed": false
      }
    ],
    "afterMCPExecution": [
      {
        "command": "__SECGUARDRAIL_COMMAND__",
        "timeout": 10,
        "failClosed": false
      }
    ],
    "afterShellExecution": [
      {
        "command": "__SECGUARDRAIL_COMMAND__",
        "timeout": 10,
        "failClosed": false
      }
    ],
    "stop": [
      {
        "command": "__SECGUARDRAIL_COMMAND__",
        "timeout": 10,
        "failClosed": false
      }
    ],
    "sessionStart": [
      {
        "command": "__SECGUARDRAIL_COMMAND__",
        "timeout": 10,
        "failClosed": false
      }
    ],
    "sessionEnd": [
      {
        "command": "__SECGUARDRAIL_COMMAND__",
        "timeout": 10,
        "failClosed": false
      }
    ]
  }
}
'@
$HookScript = @'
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
'@
$ErrorActionPreference = 'Stop'
$Bak = "$File.secguardrail-backup"
$Absent = "$File.secguardrail-absent"
$Utf8Strict = New-Object System.Text.UTF8Encoding($false, $true)

function Say([string]$Message) { Write-Host "SecGuardRail: $Message" }
function Fail([string]$Message) { [Console]::Error.WriteLine("SecGuardRail: $Message"); exit 1 }

# JSON text -> ordered dictionaries and lists; blank text is an empty object
function ConvertTo-Plain($Value) {
  if ($null -eq $Value) { return $null }
  if ($Value -is [Management.Automation.PSCustomObject]) {
    $h = [ordered]@{}
    foreach ($p in $Value.PSObject.Properties) { $h[$p.Name] = ConvertTo-Plain $p.Value }
    return $h
  }
  if ($Value -is [Array]) {
    $list = New-Object Collections.ArrayList
    foreach ($i in $Value) { [void]$list.Add((ConvertTo-Plain $i)) }
    return ,$list
  }
  return $Value
}
function Read-JsonBytes([byte[]]$Bytes) {
  $start = 0
  if ($Bytes.Length -ge 3 -and $Bytes[0] -eq 0xEF -and $Bytes[1] -eq 0xBB -and $Bytes[2] -eq 0xBF) { $start = 3 }
  $text = $Utf8Strict.GetString($Bytes, $start, $Bytes.Length - $start)
  if (-not $text.Trim()) { return [ordered]@{} }
  $parsed = ConvertFrom-Json -InputObject $text
  if ($parsed -isnot [Management.Automation.PSCustomObject]) { throw 'the file does not hold a JSON object' }
  return ConvertTo-Plain $parsed
}
function Test-Dict($v) { return $v -is [Collections.IDictionary] }
function Test-List($v) { return ($v -is [Collections.IList]) -and -not ($v -is [Collections.IDictionary]) }

# Same layout as Python's json.dumps(indent=2, ensure_ascii=False), so sh and ps1 write the same bytes
function ConvertTo-JsonText($Value, [string]$Indent = '', [switch]$Compact, [switch]$Sorted) {
  $nl = if ($Compact) { '' } else { "`n" }
  $step = if ($Compact) { '' } else { '  ' }
  $sep = if ($Compact) { ':' } else { ': ' }
  if ($null -eq $Value) { return 'null' }
  if ($Value -is [bool]) { if ($Value) { return 'true' } else { return 'false' } }
  if ($Value -is [string]) {
    $sb = New-Object Text.StringBuilder
    [void]$sb.Append('"')
    foreach ($ch in $Value.ToCharArray()) {
      switch ($ch) {
        '"' { [void]$sb.Append('\"') }
        '\' { [void]$sb.Append('\\') }
        "`n" { [void]$sb.Append('\n') }
        "`r" { [void]$sb.Append('\r') }
        "`t" { [void]$sb.Append('\t') }
        "`b" { [void]$sb.Append('\b') }
        "`f" { [void]$sb.Append('\f') }
        default {
          if ([int]$ch -lt 0x20) { [void]$sb.Append(('\u{0:x4}' -f [int]$ch)) } else { [void]$sb.Append($ch) }
        }
      }
    }
    [void]$sb.Append('"')
    return $sb.ToString()
  }
  if ($Value -is [int] -or $Value -is [long] -or $Value -is [decimal] -or $Value -is [double] -or $Value -is [single]) {
    return ([IFormattable]$Value).ToString($null, [Globalization.CultureInfo]::InvariantCulture)
  }
  $inner = $Indent + $step
  if (Test-Dict $Value) {
    if ($Value.Count -eq 0) { return '{}' }
    $keys = @($Value.Keys)
    if ($Sorted) { $keys = @($keys | Sort-Object -CaseSensitive) }
    $parts = foreach ($k in $keys) { $inner + (ConvertTo-JsonText ([string]$k)) + $sep + (ConvertTo-JsonText $Value[$k] $inner -Compact:$Compact -Sorted:$Sorted) }
    return '{' + $nl + (@($parts) -join (',' + $nl)) + $nl + $Indent + '}'
  }
  if (Test-List $Value) {
    if ($Value.Count -eq 0) { return '[]' }
    $parts = foreach ($i in $Value) { $inner + (ConvertTo-JsonText $i $inner -Compact:$Compact -Sorted:$Sorted) }
    return '[' + $nl + (@($parts) -join (',' + $nl)) + $nl + $Indent + ']'
  }
  throw "cannot write a value of type $($Value.GetType().Name) as JSON"
}
function Get-Canonical($Value) { return ConvertTo-JsonText $Value -Compact -Sorted }
function Get-JsonBytes($Value) { return [Text.Encoding]::UTF8.GetBytes((ConvertTo-JsonText $Value) + "`n") }
function Write-Bytes([string]$Path, [byte[]]$Bytes) {
  $dir = Split-Path -Parent $Path
  if ($dir -and -not (Test-Path -LiteralPath $dir)) { [void](New-Item -ItemType Directory -Force -Path $dir) }
  $tmp = "$Path.secguardrail-tmp"
  [IO.File]::WriteAllBytes($tmp, $Bytes)
  Move-Item -Force -LiteralPath $tmp -Destination $Path
}
function Remove-Markers { foreach ($p in @($Bak, $Absent)) { if (Test-Path -LiteralPath $p) { Remove-Item -Force -LiteralPath $p } } }
function Copy-Dict($d) { $c = [ordered]@{}; foreach ($k in @($d.Keys)) { $c[$k] = $d[$k] }; return $c }
$Script = Join-Path (Join-Path (Split-Path -Parent $File) 'hooks') 'secguardrail.ps1'
$Mark = 'SecGuardRail hook for Cursor'

function Test-Ours($h) { return (Test-Dict $h) -and $h.Contains('command') -and ([string]$h['command']).ToLowerInvariant().Contains('secguardrail') }
function Test-OurScript { return (Test-Path -LiteralPath $Script -PathType Leaf) -and ([IO.File]::ReadAllText($Script).Contains($Mark)) }

# The hooks file without anything SecGuardRail added (a version key it added is handled by Test-SameAs)
function Remove-Ours($Cfg) {
  if (-not $Cfg.Contains('hooks') -or -not (Test-Dict $Cfg['hooks'])) { return $Cfg }
  $hooks = $Cfg['hooks']
  $out = Copy-Dict $Cfg
  $newHooks = [ordered]@{}
  foreach ($event in @($hooks.Keys)) {
    $entries = $hooks[$event]
    if (-not (Test-List $entries)) { $newHooks[$event] = $entries; continue }
    $kept = New-Object Collections.ArrayList
    foreach ($h in $entries) { if (-not (Test-Ours $h)) { [void]$kept.Add($h) } }
    if ($kept.Count -gt 0 -or $kept.Count -eq $entries.Count) { $newHooks[$event] = $kept }
  }
  if ($newHooks.Count -gt 0 -or $hooks.Count -eq 0) { $out['hooks'] = $newHooks } else { $out.Remove('hooks') }
  return $out
}
function Get-Norm($Cfg) {
  # For comparisons: the settings without our hooks, empty event lists or an empty hooks object
  $c = Remove-Ours $Cfg
  if ($c.Contains('hooks') -and (Test-Dict $c['hooks'])) {
    $h = [ordered]@{}
    foreach ($k in @($c['hooks'].Keys)) { $v = $c['hooks'][$k]; if (-not ((Test-List $v) -and $v.Count -eq 0)) { $h[$k] = $v } }
    if ($h.Count -gt 0) { $c['hooks'] = $h } else { $c.Remove('hooks') }
  }
  return $c
}
function Test-SameAs($Cur, $Orig) {
  $a = Get-Norm $Cur
  $b = Get-Norm $Orig
  if (-not $b.Contains('version')) { $a.Remove('version') }
  return (Get-Canonical $a) -eq (Get-Canonical $b)
}
function Remove-Script {
  if (Test-OurScript) {
    Remove-Item -Force -LiteralPath $Script
    $d = Split-Path -Parent $Script
    if ((Test-Path -LiteralPath $d) -and -not (Get-ChildItem -Force -LiteralPath $d)) { Remove-Item -Force -LiteralPath $d }
  }
}

function Invoke-Install {
  $template = (Read-JsonBytes ([Text.Encoding]::UTF8.GetBytes($HooksJson)))['hooks']
  $scriptBytes = [Text.Encoding]::UTF8.GetBytes($HookScript.TrimEnd("`n") + "`n")
  $exists = Test-Path -LiteralPath $File -PathType Leaf
  [byte[]]$raw = [byte[]]@()
  if ($exists) { $raw = [IO.File]::ReadAllBytes($File) }
  try { $cfg = Read-JsonBytes $raw } catch { Fail "$File is not valid JSON ($($_.Exception.Message)). Fix it, then run this again. Nothing was changed." }
  if ($cfg.Contains('version') -and -not ($cfg['version'] -is [int] -and $cfg['version'] -eq 1)) { Fail "$File has version $($cfg['version']); this installer writes version 1. Nothing was changed." }
  if ($cfg.Contains('hooks') -and -not (Test-Dict $cfg['hooks'])) { Fail "$File has a `"hooks`" value that is not an object. Nothing was changed." }
  if ((Test-Path -LiteralPath $Script) -and -not (Test-OurScript)) { Fail "$Script exists and is not the SecGuardRail hook script. Move it away, then run this again. Nothing was changed." }
  $base = Remove-Ours $cfg
  $baseHooks = [ordered]@{}
  if ($base.Contains('hooks')) { $baseHooks = $base['hooks'] }
  foreach ($event in @($template.Keys)) {
    if (-not $baseHooks.Contains($event)) { continue }
    $entries = $baseHooks[$event]
    if (-not (Test-List $entries)) { Fail "$File has a $event value that is not a list. Nothing was changed." }
    if ($entries.Count -gt 0) { Fail "$File already has a $event hook that is not from SecGuardRail. Merge the two by hand (see hooks.example.json) or remove yours, then run this again. Nothing was changed." }
  }
  if ($base.Contains('version')) { $merged = Copy-Dict $base }
  else { $merged = [ordered]@{ version = 1 }; foreach ($k in @($base.Keys)) { $merged[$k] = $base[$k] } }
  $mergedHooks = Copy-Dict $baseHooks
  foreach ($event in @($template.Keys)) {
    $list = New-Object Collections.ArrayList
    foreach ($h in $template[$event]) { $h2 = Copy-Dict $h; $h2['command'] = $Command; [void]$list.Add($h2) }
    $mergedHooks[$event] = $list
  }
  $merged['hooks'] = $mergedHooks
  $scriptOk = (Test-Path -LiteralPath $Script -PathType Leaf) -and ([Convert]::ToBase64String([IO.File]::ReadAllBytes($Script)) -eq [Convert]::ToBase64String($scriptBytes))
  if ($exists -and $scriptOk -and (Get-Canonical $merged) -eq (Get-Canonical $cfg)) { Say "already installed in $File; nothing to change."; return }
  # A backup taken while our hooks were already in the file holds the original: keep it
  $hadOurs = (Get-Canonical $base) -ne (Get-Canonical $cfg)
  if (-not $hadOurs -or -not ((Test-Path -LiteralPath $Bak) -or (Test-Path -LiteralPath $Absent))) {
    Remove-Markers
    if ($exists) { Write-Bytes $Bak $raw }
    else { Write-Bytes $Absent ([Text.Encoding]::UTF8.GetBytes("This hooks file did not exist before SecGuardRail was installed.`n")) }
  }
  Write-Bytes $Script $scriptBytes
  Write-Bytes $File (Get-JsonBytes $merged)
  Say "hook script written to $Script."
  Say "hooks added to $File."
  if (Test-Path -LiteralPath $Bak) { Say "backup: $Bak" } else { Say 'backup: none, the file is new (uninstall removes it again)' }
  if (-not $env:SECGUARDRAIL_HOOK_KEY) { Say 'SECGUARDRAIL_HOOK_KEY is not set in this session. Cursor must see it in its environment; restart Cursor after you set it.' }
}

function Invoke-Uninstall {
  if (-not (Test-Path -LiteralPath $File -PathType Leaf)) { Remove-Markers; Remove-Script; Say "$File does not exist; nothing to remove."; return }
  try { $cfg = Read-JsonBytes ([IO.File]::ReadAllBytes($File)) } catch { Fail "$File is not valid JSON ($($_.Exception.Message)). Fix it or restore $Bak by hand. Nothing was changed." }
  $base = Remove-Ours $cfg
  if (Test-Path -LiteralPath $Absent) {
    $rest = Copy-Dict $base
    $rest.Remove('version')
    $empty = $rest.Count -eq 0 -or ($rest.Count -eq 1 -and $rest.Contains('hooks') -and (Test-Dict $rest['hooks']) -and $rest['hooks'].Count -eq 0)
    if ($empty) { Remove-Item -Force -LiteralPath $File; Say "removed $File (it did not exist before SecGuardRail)." }
    else { Write-Bytes $File (Get-JsonBytes $base); Say "SecGuardRail hooks removed from $File; hooks added since the install were kept." }
    Remove-Item -Force -LiteralPath $Absent
  } elseif (Test-Path -LiteralPath $Bak) {
    $origBytes = [IO.File]::ReadAllBytes($Bak)
    $same = $false
    try { $same = Test-SameAs $cfg (Read-JsonBytes $origBytes) } catch { $same = $false }
    if ($same) {
      Write-Bytes $File $origBytes
      Remove-Item -Force -LiteralPath $Bak
      Say "restored $File byte for byte from the backup."
    } else {
      Write-Bytes $File (Get-JsonBytes $base)
      Say "$File changed after the install: SecGuardRail hooks removed, your changes kept. The original is still in $Bak."
    }
  } elseif ((Get-Canonical $base) -ne (Get-Canonical $cfg)) {
    Write-Bytes $File (Get-JsonBytes $base); Say "SecGuardRail hooks removed from $File (no backup was found)."
  } else { Say "no SecGuardRail hooks in $File; nothing to remove." }
  Remove-Script
}
Invoke-Install
exit 0
