# SecGuardRail for Cursor

Check every Cursor agent action before it runs: shell commands, MCP tool calls, file reads, writes and deletes, and prompts. One policy for your team, approvals in the dashboard, and an audit log of every decision.

Cursor hooks fail open by default, and hooks in user or project files can be edited by the agent itself. This repository installs hooks that fail closed where it matters and records everything they decide.

## What this repository contains

| File | What it is |
| --- | --- |
| `hooks/secguardrail.sh` | macOS / Linux hook script: reads the hook event, asks SecGuardRail, returns the decision |
| `hooks/secguardrail.ps1` | The same for Windows |
| `hooks.example.json` | The `hooks.json` SecGuardRail generates, with `failClosed` and timeouts set |
| `install.sh` / `install.ps1` | Copies the script and merges `hooks.json` at project, user or enterprise level, keeping existing hooks and making a backup |
| `uninstall.sh` / `uninstall.ps1` | Removes the SecGuardRail entries and restores the backup |
| `test/` | A blocked-action check that runs the hook script (`blocked-action.sh` / `.ps1`), and the installer checks (`installer.sh` / `.ps1`) |
| `SHA256SUMS` | Checksums of the scripts, to verify your download before you run anything |

The installers stop and change nothing if `hooks.json` is not valid JSON, has a version other than 1, or already has another hook on an event SecGuardRail uses. Running them twice changes nothing. If the file has not changed since the install, the uninstaller puts it back byte for byte.

The script calls `https://secguardrail.com/api/hooks/cursor`. Read it before you run it.

## Install

1. Create a workspace at [secguardrail.com/signup](https://secguardrail.com/signup?utm_source=github&utm_medium=repo&utm_campaign=cursor-hooks) (Free plan: 1 developer).
2. In the dashboard, **Integrations → Cursor**, choose your OS and **Add Agent**. Copy the key.
3. Set `SECGUARDRAIL_HOOK_KEY` to the key in your environment.
4. Download, verify, then install (never pipe a download straight into a shell):

   ```bash
   git clone https://github.com/secguardrail/cursor-hooks.git && cd cursor-hooks
   shasum -a 256 -c SHA256SUMS       # Linux: sha256sum -c SHA256SUMS
   sh install.sh --scope project     # or --scope user, or --scope enterprise (needs admin)
   ```

   PowerShell: compare `Get-FileHash .\install.ps1` with the line in `SHA256SUMS`, then run `powershell -NoProfile -ExecutionPolicy Bypass -File .\install.ps1 -Scope project`.

5. Restart Cursor and ask the agent to read `.env`. The default **Block .env file access** policy denies it, and the event appears in **Activity**. Without Cursor: `sh test/blocked-action.sh` (or `test\blocked-action.ps1`) runs the hook script on a `.env` read and expects a deny.

To remove the hooks: `sh uninstall.sh --scope project` (or `uninstall.ps1 -Scope project`).

A Cursor key works with the Cursor endpoint and nothing else; a Claude Code key is refused there, and the reverse.

## What gets checked

| Cursor hook | SecGuardRail decides on |
| --- | --- |
| `beforeShellExecution` | Shell commands (same policies as Claude Code's `Bash`) |
| `beforeMCPExecution` | MCP tool calls, with server and tool name |
| `beforeReadFile` | File reads (same policies as `Read`) |
| `preToolUse` (matcher `^(Write\|Delete)$`) | Writes, edits and deletes |
| `beforeSubmitPrompt` | Prompts that carry a credential are blocked |
| `postToolUse`, `afterShellExecution`, `afterMCPExecution` | Tool output, read for prompt injection |
| `afterFileEdit`, `sessionStart`, `sessionEnd`, `stop` | Recorded in the audit log |

Shell, MCP and file changes fail closed (`failClosed: true`): if SecGuardRail cannot answer, the action does not run.

## For a team

Install at enterprise level (`/etc/cursor/hooks.json`, `/Library/Application Support/Cursor/hooks.json` or `C:\ProgramData\Cursor\hooks.json`). Enterprise hooks rank above project and user hooks, and when several hooks answer, deny wins. Tamper Protection policies deny agent edits to hook files.

## Honest limits

- Cursor's generic tool hook (`preToolUse`) does not act on "ask" today, so a held file action is denied until approved.
- A local administrator can edit enterprise hooks; Tamper Protection stops the agent, not an administrator.

## Links

[Docs](https://secguardrail.com/docs?utm_source=github&utm_medium=repo&utm_campaign=cursor-hooks#connect-cursor) · [Cursor hooks security guide](https://secguardrail.com/cursor-hooks-security?utm_source=github&utm_medium=repo&utm_campaign=cursor-hooks) · [Pricing](https://secguardrail.com/?utm_source=github&utm_medium=repo&utm_campaign=cursor-hooks#pricing) · Claude Code: [claude-code-hooks](https://github.com/secguardrail/claude-code-hooks) · Codex: [codex-hooks](https://github.com/secguardrail/codex-hooks)

License: MIT. Security reports: info@secguardrail.com
