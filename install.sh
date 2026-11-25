#!/bin/sh
# SecGuardRail for Cursor: adds the SecGuardRail hooks to Cursor.
#
#   sh install.sh [--scope user|project|enterprise] [--project-dir DIR]
#
#   --scope user        ~/.cursor/hooks.json (default)
#   --scope project     DIR/.cursor/hooks.json (DIR is the current folder unless set)
#   --scope enterprise  /Library/Application Support/Cursor/hooks.json (macOS) or
#                       /etc/cursor/hooks.json (Linux); run with sudo
#
# What it does:
#   - Writes the hook script to DIR/hooks/secguardrail.sh (the same script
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
#
# Needs python3 (preinstalled on most macOS and Linux systems) to edit JSON safely.
set -eu

SCOPE=user
PROJECT_DIR=$(pwd)
usage() { sed -n '4,9p' "$0" | sed 's/^# \{0,1\}//'; }
while [ $# -gt 0 ]; do
  case "$1" in
    --scope) [ $# -ge 2 ] || { usage >&2; exit 2; }; SCOPE=$2; shift 2 ;;
    --scope=*) SCOPE=${1#--scope=}; shift ;;
    --project-dir) [ $# -ge 2 ] || { usage >&2; exit 2; }; PROJECT_DIR=$2; shift 2 ;;
    --project-dir=*) PROJECT_DIR=${1#--project-dir=}; shift ;;
    -h|--help) usage; exit 0 ;;
    *) echo "SecGuardRail: unknown option $1" >&2; usage >&2; exit 2 ;;
  esac
done
case "$SCOPE" in
  user) DIR="$HOME/.cursor" ;;
  project) DIR="$PROJECT_DIR/.cursor" ;;
  enterprise) if [ "$(uname -s)" = Darwin ]; then DIR="/Library/Application Support/Cursor"; else DIR=/etc/cursor; fi ;;
  *) echo "SecGuardRail: --scope must be user, project or enterprise" >&2; exit 2 ;;
esac
FILE="$DIR/hooks.json"
# Project hooks run from the project root; user and enterprise hooks get the full path
if [ "$SCOPE" = project ]; then
  SGR_COMMAND='sh .cursor/hooks/secguardrail.sh'
else
  case "$DIR" in *'"'*|*'$'*|*'`'*|*'\'*) echo "SecGuardRail: $DIR has a quote, \$, backtick or backslash in it; install with --scope project instead. Nothing was changed." >&2; exit 1 ;; esac
  SGR_COMMAND="sh \"$DIR/hooks/secguardrail.sh\""
fi
export SGR_COMMAND
command -v python3 >/dev/null 2>&1 || { echo "SecGuardRail: python3 is needed to edit JSON safely. Install it, then run this again. Nothing was changed." >&2; exit 1; }

python3 - install "$FILE" <<'SECGUARDRAIL_PY'
DATA = {"hooks_json": r'''{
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
''', "hook_script": r'''#!/bin/sh
# SecGuardRail hook for Cursor: forwards the hook JSON and prints the decision.
# curl -f exits non-zero on any HTTP error, so failClosed in hooks.json decides.
exec curl -sSf -m 8 -X POST 'https://secguardrail.com/api/hooks/cursor' \
  -H "Authorization: Bearer $SECGUARDRAIL_HOOK_KEY" -H 'Content-Type: application/json' --data-binary @-
'''}
import json, os, sys

ACTION, PATH = sys.argv[1], sys.argv[2]
SCRIPT = os.path.join(os.path.dirname(PATH), "hooks", "secguardrail.sh")
MARK = "SecGuardRail hook for Cursor"
BAK = PATH + ".secguardrail-backup"
ABSENT = PATH + ".secguardrail-absent"


def say(msg):
    sys.stdout.write("SecGuardRail: " + msg + "\n")


def fail(msg):
    sys.stderr.write("SecGuardRail: " + msg + "\n")
    sys.exit(1)


def ours(h):
    return isinstance(h, dict) and "secguardrail" in str(h.get("command", "")).lower()


def parse(raw):
    if raw.startswith(b"\xef\xbb\xbf"):
        raw = raw[3:]
    text = raw.decode("utf-8")
    if not text.strip():
        return {}
    return json.loads(text)


def read(path):
    with open(path, "rb") as f:
        return f.read()


def strip(cfg):
    """cfg without anything SecGuardRail added (a version key it added is dropped by same_as)"""
    hooks = cfg.get("hooks")
    if not isinstance(hooks, dict):
        return cfg
    out, new_hooks = dict(cfg), {}
    for event, entries in hooks.items():
        if not isinstance(entries, list):
            new_hooks[event] = entries
            continue
        kept = [h for h in entries if not ours(h)]
        if kept or len(kept) == len(entries):
            new_hooks[event] = kept
    if new_hooks or not hooks:
        out["hooks"] = new_hooks
    else:
        del out["hooks"]
    return out


def norm(cfg):
    """For comparisons: cfg without our hooks, empty event lists or an empty hooks object"""
    c = strip(cfg)
    h = c.get("hooks")
    if isinstance(h, dict):
        h = {k: v for k, v in h.items() if v != []}
        if h:
            c["hooks"] = h
        else:
            del c["hooks"]
    return c


def same_as(cur, orig):
    a, b = norm(cur), norm(orig)
    if "version" not in b:
        a.pop("version", None)
    return a == b


def dump(cfg):
    return (json.dumps(cfg, indent=2, ensure_ascii=False) + "\n").encode("utf-8")


def write(path, data, mode=None):
    d = os.path.dirname(path)
    if d:
        os.makedirs(d, exist_ok=True)
    tmp = path + ".secguardrail-tmp"
    with open(tmp, "wb") as f:
        f.write(data)
    if mode is not None:
        os.chmod(tmp, mode)
    os.replace(tmp, path)


def remove_markers():
    for p in (BAK, ABSENT):
        if os.path.exists(p):
            os.remove(p)


def remove_script():
    if os.path.isfile(SCRIPT) and MARK in read(SCRIPT).decode("utf-8", "replace"):
        os.remove(SCRIPT)
        d = os.path.dirname(SCRIPT)
        if os.path.isdir(d) and not os.listdir(d):
            os.rmdir(d)


def install():
    template = json.loads(DATA["hooks_json"])
    command = os.environ["SGR_COMMAND"]
    script = (DATA["hook_script"].rstrip("\n") + "\n").encode("utf-8")
    exists = os.path.isfile(PATH)
    raw = read(PATH) if exists else b""
    try:
        cfg = parse(raw)
    except (ValueError, UnicodeDecodeError) as e:
        fail("%s is not valid JSON (%s). Fix it, then run this again. Nothing was changed." % (PATH, e))
    if not isinstance(cfg, dict):
        fail("%s does not hold a JSON object. Nothing was changed." % PATH)
    if "version" in cfg and cfg["version"] != 1:
        fail("%s has version %r; this installer writes version 1. Nothing was changed." % (PATH, cfg["version"]))
    if "hooks" in cfg and not isinstance(cfg["hooks"], dict):
        fail("%s has a \"hooks\" value that is not an object. Nothing was changed." % PATH)
    if os.path.isfile(SCRIPT) and MARK not in read(SCRIPT).decode("utf-8", "replace"):
        fail("%s exists and is not the SecGuardRail hook script. Move it away, then run this again. Nothing was changed." % SCRIPT)
    base = strip(cfg)
    for event in template["hooks"]:
        entries = base.get("hooks", {}).get(event)
        if entries is None:
            continue
        if not isinstance(entries, list):
            fail("%s has a %s value that is not a list. Nothing was changed." % (PATH, event))
        if entries:
            fail("%s already has a %s hook that is not from SecGuardRail. Merge the two by hand (see hooks.example.json) or remove yours, then run this again. Nothing was changed." % (PATH, event))
    merged = dict(base) if "version" in base else dict({"version": 1}, **base)
    merged["hooks"] = dict(base.get("hooks", {}))
    for event, entries in template["hooks"].items():
        merged["hooks"][event] = [dict(h, command=command) for h in entries]
    script_ok = os.path.isfile(SCRIPT) and read(SCRIPT) == script
    if exists and merged == cfg and script_ok:
        say("already installed in %s; nothing to change." % PATH)
        return
    # A backup taken while our hooks were already in the file holds the original: keep it
    if base == cfg or not (os.path.exists(BAK) or os.path.exists(ABSENT)):
        remove_markers()
        if exists:
            write(BAK, raw)
        else:
            write(ABSENT, b"This hooks file did not exist before SecGuardRail was installed.\n")
    write(SCRIPT, script, 0o755)
    write(PATH, dump(merged))
    say("hook script written to %s." % SCRIPT)
    say("hooks added to %s." % PATH)
    say("backup: %s" % (BAK if os.path.exists(BAK) else "none, the file is new (uninstall removes it again)"))
    if not os.environ.get("SECGUARDRAIL_HOOK_KEY"):
        say("SECGUARDRAIL_HOOK_KEY is not set in this shell. Cursor must see it in its environment; restart Cursor after you set it.")


def uninstall():
    if not os.path.isfile(PATH):
        remove_markers()
        remove_script()
        say("%s does not exist; nothing to remove." % PATH)
        return
    try:
        cfg = parse(read(PATH))
    except (ValueError, UnicodeDecodeError) as e:
        fail("%s is not valid JSON (%s). Fix it or restore %s by hand. Nothing was changed." % (PATH, e, BAK))
    if not isinstance(cfg, dict):
        fail("%s does not hold a JSON object. Nothing was changed." % PATH)
    base = strip(cfg)
    if os.path.exists(ABSENT):
        rest = dict(base)
        rest.pop("version", None)
        if rest == {} or rest == {"hooks": {}}:
            os.remove(PATH)
            say("removed %s (it did not exist before SecGuardRail)." % PATH)
        else:
            write(PATH, dump(base))
            say("SecGuardRail hooks removed from %s; hooks added since the install were kept." % PATH)
        os.remove(ABSENT)
    elif os.path.exists(BAK):
        try:
            orig = parse(read(BAK))
        except (ValueError, UnicodeDecodeError):
            orig = None
        if isinstance(orig, dict) and same_as(cfg, orig):
            write(PATH, read(BAK))
            os.remove(BAK)
            say("restored %s byte for byte from the backup." % PATH)
        else:
            write(PATH, dump(base))
            say("%s changed after the install: SecGuardRail hooks removed, your changes kept. The original is still in %s." % (PATH, BAK))
    elif base != cfg:
        write(PATH, dump(base))
        say("SecGuardRail hooks removed from %s (no backup was found)." % PATH)
    else:
        say("no SecGuardRail hooks in %s; nothing to remove." % PATH)
    remove_script()


if ACTION == "install":
    install()
else:
    uninstall()
SECGUARDRAIL_PY
