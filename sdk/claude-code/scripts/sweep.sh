#!/usr/bin/env bash
# Oneiroi coder adapter: the launcher's sweep (kumbukumbu#171's fifth
# terminal). Run by `oneiroi-<runtime> <slug>` when it starts a primary
# afresh: a turn left open by a runtime killed with no hook at all is
# captured with the witness's words (ended without stop under Codex,
# interrupted under Claude Code), its attempts settled with the terminal
# `sweep`, and every open-turn marker of this runtime is cleared, since
# the launcher starts a primary only when none of this coder's runtime is
# running (Claude Code's tmux session is not there; no live Codex holds
# its pid file). Then what is spooled is delivered.
#
# Reads nothing on stdin; needs the values the launcher exports.
set -uo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/common.sh"

main() {
  local root state dir
  oneiroi_env || return 0
  root="$(oneiroi_state_root)"
  for state in "$root"/*/; do
    state="${state%/}"
    [ -d "$state" ] || continue
    case "$(basename "$state")" in spool) continue ;; esac
    if [ -f "$state/prompt" ]; then
      oneiroi_attempts_terminal "$state" "$(cat "$state/turn_id" 2>/dev/null)" sweep
      oneiroi_spool_unclosed "$state"
      rm -f "$state/reply.partial"
    fi
    [ -s "$state/key" ] || continue
    oneiroi_deliver_spool "$state"
    oneiroi_deliver_attempts "$state"
  done
  if dir="$(oneiroi_coder_dir)"; then
    rm -f "$dir/$(oneiroi_runtime)/open/"* 2>/dev/null
  fi
  return 0
}

main
exit 0
