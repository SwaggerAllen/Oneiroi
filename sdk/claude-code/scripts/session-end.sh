#!/usr/bin/env bash
# Oneiroi coder adapter: the SessionEnd hook, both runtimes (kumbukumbu
# #170, sunna#219). The platform records the conversation ended
# (`POST …/sessions/:key/end` with the runtime's reason), which ends the
# binding of any step bound to it. A turn still open is captured with the
# witness's words, ended without stop (Codex) or interrupted (Claude
# Code), its attempts settled with the terminal `session_end`
# (kumbukumbu#171's fourth). The open-turn marker is cleared, and the
# running-session file the daemon reads is removed when it names this
# session.
#
# Reads the runtime's payload on stdin ({"session_id", "reason", ...});
# observed under Claude Code 2.1.346 and codex-cli 0.177.4 (2026-12-13),
# each giving `reason: "other"` when a headless run ends. A trailing
# `--kit <hash>` is ignored. Does nothing at all until the coder's values
# are set.
set -uo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/common.sh"

main() {
  local payload session state turn_id reason key out dir
  payload="$(cat)"
  oneiroi_env || return 0
  oneiroi_record "$payload"

  session="$(printf '%s' "$payload" | jq -r '.session_id // empty' 2>/dev/null)"
  [ -n "$session" ] || return 0
  state="$(oneiroi_state "$session")" || return 0
  turn_id="$(cat "$state/turn_id" 2>/dev/null)"
  reason="$(printf '%s' "$payload" | jq -r '.reason // "other"' 2>/dev/null)"

  [ -f "$state/prompt" ] && oneiroi_attempts_terminal "$state" "$turn_id" session_end
  oneiroi_spool_unclosed "$state"
  rm -f "$state/reply.partial"
  oneiroi_open_clear "$session"
  if dir="$(oneiroi_coder_dir)"; then
    jq -e --arg s "$session" '.session_id == $s' "$dir/$(oneiroi_runtime).session" > /dev/null 2>&1 &&
      rm -f "$dir/$(oneiroi_runtime).session"
  fi

  key="$(cat "$state/key" 2>/dev/null)"
  if [ -n "$key" ]; then
    out="$(mktemp)"
    jq -n --arg r "$reason" '{reason: $r}' > "$out.body"
    oneiroi_api POST "/v1/residents/$ONEIROI_RESIDENT/sessions/$key/end" "$out.body" "$out" > /dev/null
    rm -f "$out" "$out.body"
  fi
  oneiroi_deliver "$state"
  oneiroi_deliver_attempts "$state"
}

main "$@"
exit 0
