#!/usr/bin/env bash
# Oneiroi coder adapter: the attempt recorder, Codex's PostModelRequest
# hook (kumbukumbu#171, dioscuri#17; contract §6.5). Synchronous, local
# and quick: one line per model request attempt, appended to the turn's
# own file, `{"seq", "status", "error", "agent_id"}`, the sequence this
# file's own. Nothing on stdout and nothing over the network, since a
# PostModelRequest hook can change nothing and Codex waits for it.
#
# - The primary (the coder's values set): the session's state,
#   `<state>/attempts/<turn_id>.jsonl`; a terminal later sends the lines
#   (common.sh, `oneiroi_deliver_attempts`).
# - A secondary run (`ONEIROI_DELEGATION` set by `oneiroi-delegate`, in a
#   worker home with no token): `$CODEX_HOME/oneiroi/<delegation>/`, its
#   `attempts/<turn_id>.jsonl` and `ids.json` (the run's session and turn
#   ids and the model), which `oneiroi-delegate` reads when the run exits.
#
# Observed (2026-12-13, codex-cli 0.177.4): the payload carries
# `session_id`, `thread_id`, `turn_id`, `model`, `status`, `error`,
# `attempt_number` (restarting at 1 when a Stop continues the turn) and
# no `agent_id` on a root attempt; this hook's line was written before
# the Stop hook ran. A trailing `--kit <hash>` is ignored.
set -uo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/common.sh"

main() {
  local payload session turn dir file lock seq tries=0
  payload="$(cat)"
  session="$(printf '%s' "$payload" | jq -r '.session_id // empty' 2>/dev/null)"
  turn="$(printf '%s' "$payload" | jq -r '.turn_id // empty' 2>/dev/null)"
  [ -n "$session" ] && [ -n "$turn" ] || return 0

  if [ -n "${ONEIROI_DELEGATION:-}" ]; then
    printf '%s' "$ONEIROI_DELEGATION" | grep -Eq '^[0-9a-f-]{36}$' || return 0
    dir="${CODEX_HOME:-$HOME/.codex}/oneiroi/$ONEIROI_DELEGATION"
    mkdir -p "$dir/attempts" || return 0
    printf '%s' "$payload" | jq -c '{session_id, turn_id, model}' > "$dir/ids.json" 2>/dev/null
    dir="$dir/attempts"
  else
    oneiroi_env || return 0
    oneiroi_record "$payload"
    dir="$(oneiroi_state "$session")/attempts" || return 0
    mkdir -p "$dir" || return 0
  fi
  file="$dir/$(oneiroi_safe "$turn").jsonl"

  # One writer at a time, so two attempts never take one number.
  lock="$file.lock"
  until mkdir "$lock" 2>/dev/null; do
    tries=$((tries + 1))
    [ "$tries" -lt 40 ] || break
    sleep 0.05
  done
  seq=1
  [ -f "$file" ] && seq=$(($(wc -l < "$file") + 1))
  printf '%s' "$payload" | jq -c --argjson seq "$seq" \
    '{seq: $seq, status: (.status // "failed"), error: (.error | if . == null then null elif type == "string" then . else tojson end),
      agent_id: (.agent_id // null)}' >> "$file" 2>/dev/null
  rmdir "$lock" 2>/dev/null
}

main "$@"
exit 0
