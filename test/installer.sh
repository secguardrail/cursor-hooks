#!/bin/sh
# Installer checks in a temporary HOME; your real Cursor hooks are not touched.
#   sh test/installer.sh
set -eu
ROOT=$(cd "$(dirname "$0")/.." && pwd)
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
export HOME="$T/home"
F="$HOME/.cursor/hooks.json"
S="$HOME/.cursor/hooks/secguardrail.sh"
mkdir -p "$HOME/.cursor"

pass() { echo "PASS  $1"; }
die() { echo "FAIL  $1" >&2; exit 1; }
sha() { if command -v sha256sum >/dev/null 2>&1; then sha256sum "$1" | cut -d' ' -f1; else shasum -a 256 "$1" | cut -d' ' -f1; fi; }
install() { sh "$ROOT/install.sh" "$@" >"$T/out" 2>&1; }
uninstall() { sh "$ROOT/uninstall.sh" "$@" >"$T/out" 2>&1; }

# 1. An existing user hooks.json with odd formatting (tabs, CRLF) and a hook on an event SecGuardRail does not use
printf '{\r\n\t"version": 1,\r\n\t"hooks": {\r\n\t\t"afterAgentResponse": [ { "command": "./hooks/log.sh" } ],\r\n\t\t"stop": []\r\n\t}\r\n}\r\n' > "$F"
ORIG=$(sha "$F")

install --scope user || { cat "$T/out"; die "install on an existing file"; }
[ -f "$F.secguardrail-backup" ] || die "backup was not written"
[ "$(sha "$F.secguardrail-backup")" = "$ORIG" ] || die "backup differs from the original"
[ -f "$S" ] || die "hook script was not written"
cmp -s "$S" "$ROOT/hooks/secguardrail.sh" || die "installed hook script differs from hooks/secguardrail.sh"
python3 - "$F" "$S" <<'PY' || die "merged hooks.json is wrong"
import json, sys
c = json.load(open(sys.argv[1], encoding="utf-8"))
assert c["version"] == 1
assert c["hooks"]["afterAgentResponse"] == [{"command": "./hooks/log.sh"}]
# Full path to the script (compared by suffix: Git Bash on Windows rewrites the prefix)
ok = lambda c: c.startswith('sh "') and c.endswith('/.cursor/hooks/secguardrail.sh"')
closed = {"beforeShellExecution": True, "beforeMCPExecution": True, "beforeReadFile": False, "preToolUse": True,
          "beforeSubmitPrompt": False, "afterFileEdit": False, "postToolUse": False, "afterMCPExecution": False,
          "afterShellExecution": False, "stop": False, "sessionStart": False, "sessionEnd": False}
for ev, fc in closed.items():
    h = c["hooks"][ev]
    assert len(h) == 1 and ok(h[0]["command"]) and h[0]["failClosed"] is fc and h[0]["timeout"] == 10, ev
assert c["hooks"]["preToolUse"][0]["matcher"] == "^(Write|Delete)$"
PY
pass "install merges into existing hooks, copies the script and writes a byte-identical backup"

AFTER=$(sha "$F")
install --scope user || die "second install"
[ "$(sha "$F")" = "$AFTER" ] || die "second install changed hooks.json"
[ "$(sha "$F.secguardrail-backup")" = "$ORIG" ] || die "second install changed the backup"
pass "running install again changes nothing"

uninstall --scope user || die "uninstall"
[ "$(sha "$F")" = "$ORIG" ] || die "uninstall did not restore the original bytes"
[ ! -e "$F.secguardrail-backup" ] && [ ! -e "$S" ] || die "backup or hook script left behind"
pass "uninstall restores the original byte for byte and removes the script"

printf '{ "version": 1, "hooks": { ' > "$F"
BAD=$(sha "$F")
if install --scope user; then die "invalid JSON was accepted"; fi
grep -q "not valid JSON" "$T/out" || die "no clear message for invalid JSON"
[ "$(sha "$F")" = "$BAD" ] && [ ! -e "$F.secguardrail-backup" ] && [ ! -e "$S" ] || die "invalid JSON case changed something"
pass "refuses a file that is not valid JSON, changes nothing"

printf '{"version":1,"hooks":{"beforeShellExecution":[{"command":"./hooks/my-check.sh"}]}}\n' > "$F"
BAD=$(sha "$F")
if install --scope user; then die "conflicting beforeShellExecution hook was accepted"; fi
grep -q "already has a beforeShellExecution hook" "$T/out" || die "no clear message for a conflicting hook"
[ "$(sha "$F")" = "$BAD" ] && [ ! -e "$F.secguardrail-backup" ] && [ ! -e "$S" ] || die "conflict case changed something"
pass "refuses an existing hook on the same event, changes nothing"

printf '{"version":2,"hooks":{}}\n' > "$F"
if install --scope user; then die "version 2 was accepted"; fi
pass "refuses an unknown hooks.json version"

rm -f "$F"
install --scope user || die "install with no hooks.json"
uninstall --scope user || die "uninstall of a new file"
[ ! -e "$F" ] && [ ! -e "$F.secguardrail-absent" ] && [ ! -e "$S" ] || die "new file not removed"
pass "a hooks.json the installer created is removed again"

mkdir -p "$T/repo"
install --scope project --project-dir "$T/repo" || die "project install"
grep -q '"sh .cursor/hooks/secguardrail.sh"' "$T/repo/.cursor/hooks.json" || die "project command is not relative to the project root"
uninstall --scope project --project-dir "$T/repo" || die "project uninstall"
[ ! -e "$T/repo/.cursor/hooks.json" ] && [ ! -e "$T/repo/.cursor/hooks/secguardrail.sh" ] || die "project files not removed"
pass "project scope writes and removes .cursor/hooks.json"

echo "All installer checks passed."
