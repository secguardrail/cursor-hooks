#!/bin/sh
# SecGuardRail hook for Cursor: forwards the hook JSON and prints the decision.
# curl -f exits non-zero on any HTTP error, so failClosed in hooks.json decides.
exec curl -sSf -m 8 -X POST 'https://secguardrail.com/api/hooks/cursor' \
  -H "Authorization: Bearer $SECGUARDRAIL_HOOK_KEY" -H 'Content-Type: application/json' --data-binary @-
