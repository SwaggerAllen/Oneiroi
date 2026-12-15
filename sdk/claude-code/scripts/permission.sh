#!/usr/bin/env bash
# Oneiroi coder adapter: the permission relay, the PermissionRequest hook
# of both runtimes (truss#6, truss#11; contract §10.5). It acts for every
# secondary, of either runtime, and for a Codex primary (under Ask me,
# when Codex asks at all); never for a Claude Code primary, which runs
# under Remote Control, so its own dialog reaches the phone and the relay
# stands down: for a Claude Code primary (runtime claude-code, no
# ONEIROI_DELEGATION) it prints nothing and exits 0.
#
# A fresh request id and a 128-bit nonce, an `ask` to the truss daemon on
# its local socket (`~/.config/oneiroi/truss/sock`) with the subject, the
# tool and the runtime's own words for the action; then it waits for the
# daemon's `decision`, which comes only from the witness's answer on his
# phone (or the platform's own deny of a secondary it cannot place), up
# to ONEIROI_PERMISSION_EXPIRY seconds (600; the hook's own timeout is
# 720). It prints the decision as both runtimes read it (Gate B):
#   {"hookSpecificOutput": {"hookEventName": "PermissionRequest",
#     "decision": {"behavior": "allow"|"deny", "message": …}}}
# and exits 0. No answer in time, no daemon, or a reply it cannot read is
# a deny naming why: a missed prompt never runs what he did not approve.
#
# The subject (truss#4): a secondary (`ONEIROI_DELEGATION`, set by
# `oneiroi-delegate`) names its delegation and the runtime's own session
# and turn ids (Codex's `turn_id`, Claude Code's `prompt_id`); the primary
# names its platform session key and the platform's turn ref, from this
# session's state, since Claude Code's hook input has no turn id (Gate B).
#
# Only for a coder: a session its launcher started (ONEIROI_SLUG) or a
# delegated run. Anywhere else (a writing room) it prints nothing, and the
# runtime's own dialog asks as before.
#
# While a Codex primary's ask waits it leaves a mark naming the tool,
# which the PostToolUse hook (post-tool.sh) reads: if the runtime's own
# dialog was answered at the keyboard first and the tool ran, that hook
# tells the daemon, which
# closes the request as answered at the machine (contract §12 Q3). The
# ask carries the tool input's hash (`oneiroi_input_hash`), which that
# hook sends too, so the daemon closes the very request the tool ran for.
#
# The nonce goes only to the daemon: never to stdout, the model or a log.
# `--runtime <name>` names the runtime where nothing else does: a worker
# home's definition carries it, since a secondary's environment holds no
# ONEIROI_RUNTIME. A trailing `--kit <hash>` is ignored.
set -uo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/common.sh"

oneiroi_answer() {
  jq -cn --arg b "$1" --arg m "$2" \
    '{hookSpecificOutput: {hookEventName: "PermissionRequest",
      decision: ({behavior: $b} + (if $m == "" then {} else {message: $m} end))}}'
}

main() {
  local payload session tool summary subject state key turn request nonce ask reply expiry decision reason hash mark=""
  payload="$(cat)"
  [ -n "${ONEIROI_DELEGATION:-}" ] || [ -n "${ONEIROI_SLUG:-}" ] || return 0
  # A Claude Code primary: Remote Control carries its own dialog (truss#11).
  [ -z "${ONEIROI_DELEGATION:-}" ] && [ "$(oneiroi_runtime)" = claude-code ] && return 0
  expiry="${ONEIROI_PERMISSION_EXPIRY:-600}"

  session="$(printf '%s' "$payload" | jq -r '.session_id // empty' 2>/dev/null)"
  tool="$(printf '%s' "$payload" | jq -r '.tool_name // "unknown"' 2>/dev/null | cut -c1-200)"
  summary="$(printf '%s' "$payload" | jq -r '
    (.tool_input // {}) as $i
    | ($i.description // $i.command // $i.file_path // $i.path // $i.url
       // ($i | tojson)) | tostring' 2>/dev/null | cut -c1-4000)"

  if [ -n "${ONEIROI_DELEGATION:-}" ]; then
    subject="$(printf '%s' "$payload" | jq -c --arg d "$ONEIROI_DELEGATION" \
      '{role: "secondary", delegation_id: $d,
        worker_session_id: (.session_id // null | if . == null then null else tostring | .[0:128] end),
        worker_turn_id: (.turn_id // .prompt_id // null | if . == null then null else tostring | .[0:128] end)}')"
  else
    oneiroi_env || return 0
    oneiroi_record "$payload"
    [ -n "$session" ] || return 0
    state="$(oneiroi_state "$session")" || return 0
    key="$(cat "$state/key" 2>/dev/null)"
    turn="$(cat "$state/turn" 2>/dev/null)"
    if [ -z "$key" ] || [ -z "$turn" ]; then
      oneiroi_answer deny "Denied: this turn has no Oneiroi turn to name (the platform did not answer when it started), so the prompt cannot reach the witness's phone."
      return 0
    fi
    subject="$(jq -cn --arg k "$key" --arg t "$turn" '{role: "primary", session_key: $k, turn_id: $t}')"
    mkdir -p "$state/permission.pending" && mark="$state/permission.pending/$$"
    printf '%s' "$tool" > "$mark"
  fi

  request="$(oneiroi_uuid)"
  nonce="$(openssl rand -hex 16 2>/dev/null)"
  hash="$(oneiroi_input_hash "$payload")"
  ask="$(jq -cn --arg r "$request" --arg n "$nonce" --arg rt "$(oneiroi_runtime)" --arg t "$tool" \
    --arg s "$summary" --argjson subj "$subject" --arg h "$hash" \
    '{type: "ask", request_id: $r, nonce: $n, runtime: $rt, tool: $t, summary: $s, subject: $subj,
      input_hash: (if $h == "" then null else $h end)}')"

  SECONDS=0
  reply="$(oneiroi_local "$ask" "$expiry" | jq -c --arg r "$request" \
    'select(.type == "decision" and .request_id == $r)' 2>/dev/null | head -1)"
  [ -n "$mark" ] && rm -f "$mark"

  decision="$(printf '%s' "$reply" | jq -r '.decision // empty' 2>/dev/null)"
  reason="$(printf '%s' "$reply" | jq -r '.reason // empty' 2>/dev/null)"
  case "$decision" in
    allow) oneiroi_answer allow "" ;;
    deny) oneiroi_answer deny "Denied by the witness through Oneiroi${reason:+: $reason}." ;;
    *)
      if [ ! -S "$(oneiroi_truss_sock)" ]; then
        oneiroi_answer deny "Denied: the truss daemon is not running on this machine, so the prompt could not reach the witness's phone."
      elif [ "$SECONDS" -ge "$expiry" ]; then
        oneiroi_answer deny "Denied: no answer came from the witness within the expiry ($expiry seconds)."
      else
        oneiroi_answer deny "Denied: the truss daemon gave no answer for this prompt."
      fi
      ;;
  esac
}

while [ $# -gt 0 ]; do
  case "$1" in
    --runtime)
      ONEIROI_RUNTIME="${2:-}"
      shift
      [ $# -gt 0 ] && shift
      ;;
    *) shift ;;
  esac
done
main
exit 0
