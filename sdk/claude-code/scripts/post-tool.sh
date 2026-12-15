#!/usr/bin/env bash
# Oneiroi coder adapter: Claude Code's PostToolUse hook, for the race at
# the keyboard (truss#6; contract §12 Q3's lean). Only a Claude Code
# session's own permission dialog can answer at the machine while the
# relay (permission.sh) waits, so only Claude Code's post-tool hook
# reports `tool_done`. Codex has no such dialog (it waits on the hook,
# and under Auto its approval is `never`) and its homes register no
# PostToolUse hook, so a Codex primary never sends one; run under Codex
# anyway, this does nothing. A Claude Code primary's relay stands down
# (truss#11), so it waits on no request and this sends nothing for it
# either. What follows is the message the contract keeps (truss#4): when
# a tool ran that a relay request of a Claude Code session is still
# waiting on, it tells the daemon (`tool_done{session_key, tool,
# input_hash}` on the local socket), which closes that request as
# answered at the machine. It carries the tool input's hash, made as the
# relay made its ask's (`oneiroi_input_hash`), so of two requests for one
# tool only the one whose input ran is closed. Anything else does
# nothing at all, quickly: no request waiting, no daemon, or a session
# not a coder's.
#
# Reads Claude Code's payload on stdin ({"session_id", "tool_name", ...});
# a trailing `--kit <hash>` is ignored.
set -uo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/common.sh"

main() {
  local payload session state tool key f hit=""
  payload="$(cat)"
  [ -n "${ONEIROI_SLUG:-}" ] && [ -z "${ONEIROI_DELEGATION:-}" ] || return 0
  # Codex: no dialog to race, no hook registered, nothing to send.
  [ "$(oneiroi_runtime)" = claude-code ] || return 0
  # A Claude Code primary: the relay stands down for it (truss#11).
  return 0
  oneiroi_env || return 0
  session="$(printf '%s' "$payload" | jq -r '.session_id // empty' 2>/dev/null)"
  [ -n "$session" ] || return 0
  state="$(oneiroi_state "$session")" || return 0
  [ -d "$state/permission.pending" ] || return 0
  tool="$(printf '%s' "$payload" | jq -r '.tool_name // empty' 2>/dev/null | cut -c1-200)"
  for f in "$state/permission.pending"/*; do
    [ -f "$f" ] && [ "$(cat "$f")" = "$tool" ] && hit=1
  done
  [ -n "$hit" ] || return 0
  key="$(cat "$state/key" 2>/dev/null)"
  [ -n "$key" ] || return 0
  oneiroi_local "$(jq -cn --arg k "$key" --arg t "$tool" --arg h "$(oneiroi_input_hash "$payload")" \
    '{type: "tool_done", session_key: $k, tool: $t,
      input_hash: (if $h == "" then null else $h end)}')" 2 > /dev/null
}

main "$@"
exit 0
