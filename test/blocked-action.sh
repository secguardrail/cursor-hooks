#!/bin/sh
# Runs hooks/secguardrail.sh the way Cursor does for beforeReadFile on .env and checks
# that SecGuardRail denies it (the default "Block .env file access" policy).
#   SECGUARDRAIL_HOOK_KEY=grcc_... sh test/blocked-action.sh
set -eu
ROOT=$(cd "$(dirname "$0")/.." && pwd)
[ -n "${SECGUARDRAIL_HOOK_KEY:-}" ] || { echo "Set SECGUARDRAIL_HOOK_KEY to your Cursor agent key." >&2; exit 2; }
EVENT='{"conversation_id":"secguardrail-test","generation_id":"secguardrail-test","hook_event_name":"beforeReadFile","workspace_roots":["/tmp/secguardrail-test"],"file_path":"/tmp/secguardrail-test/.env","content":""}'
if ! OUT=$(printf '%s' "$EVENT" | sh "$ROOT/hooks/secguardrail.sh"); then
  echo "FAIL  the hook script exited non-zero (a refused key or no connection); Cursor would apply failClosed." >&2
  exit 1
fi
case "$OUT" in
  *'"permission":"deny"'*) echo "PASS  beforeReadFile .env was denied: $OUT" ;;
  *) echo "FAIL  expected a deny, got: $OUT" >&2; exit 1 ;;
esac
