#!/usr/bin/env bash
# Oneiroi coder adapter: the Interrupt hook (Codex; kumbukumbu#169,
# #171). Codex names the interrupted turn, so the turn is captured with
# the witness's words alone, marked interrupted, its attempts settled
# with the terminal `interrupt`, and the open-turn marker the truss
# daemon reads is cleared. Claude Code has no such event: its next prompt
# infers the interruption (turn-start.sh).
#
# Codex gives this hook one to three seconds, so it spools and leaves:
# the next hook that delivers (a Stop, a turn start) sends what it
# spooled. Reads Codex's payload on stdin ({"session_id", "turn_id", ...});
# a trailing `--kit <hash>` is ignored. Does nothing at all until the
# coder's values are set.
set -uo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/common.sh"

main() {
  local payload session state turn_id
  payload="$(cat)"
  oneiroi_env || return 0
  oneiroi_record "$payload"

  session="$(printf '%s' "$payload" | jq -r '.session_id // empty' 2>/dev/null)"
  [ -n "$session" ] || return 0
  state="$(oneiroi_state "$session")" || return 0
  turn_id="$(printf '%s' "$payload" | jq -r '.turn_id // empty' 2>/dev/null)"
  [ -n "$turn_id" ] || turn_id="$(cat "$state/turn_id" 2>/dev/null)"

  oneiroi_spool_unclosed "$state" '{"ending": "interrupted"}'
  rm -f "$state/reply.partial"
  oneiroi_open_clear "$session"
  oneiroi_attempts_terminal "$state" "$turn_id" interrupt
}

main "$@"
exit 0
