#!/usr/bin/env bash
# Oneiroi Claude Code adapter: the UserPromptSubmit hook (spec §8, brain#42).
#
# Keeps the witness's words for the Stop hook to capture, starts the turn
# on the platform with those words, and prints the turn's context, which
# Claude Code adds beside the prompt: the room's bookmark index, the
# character lane and the madeleine run on the words just typed, what the
# resident has promised, the movement, dates, figures, journal, Honcho,
# a once-only notice when one is owed, and any part of the session prefix
# that changed since the session was given it, and where this
# conversation is: its folder, the other conversations open now, and this
# turn's ref, which the memory tools take as `turn` so a call lands on
# this conversation and not another open at the same time (kumbukumbu
# #41, #42). The platform records what it handed over as the turn's
# ContextAssembled, so the reply's "drew on" inspector shows it.
#
# A turn whose Stop never came (Claude Code skips Stop on an interrupt)
# is captured here with the witness's words alone, so they are not lost:
# under Claude Code as interrupted, by inference; under Codex, which
# reports interruptions itself, as ended without stop, its reply
# unavailable, and its attempts settled here (kumbukumbu#171's third
# terminal, the next prompt).
#
# Under Codex it sends Codex's `turn_id` and `model` (kumbukumbu#169),
# and the wake's nonce when the truss daemon typed this prompt: the
# daemon writes `<runtime>/wake/<session_id>` ({wake_id, letter, nonce})
# before typing its fixed line, and this hook reads and deletes it,
# sending the nonce only when the prompt is exactly that line for that
# letter (truss#5). The nonce never reaches the model. It writes the
# open-turn marker the daemon reads as busy.
#
# Reads the runtime's hook payload on stdin ({"session_id", "prompt", ...}).
# A claim about that payload until fixtures are recorded from a real
# session (conventions §9). Does nothing at all until the plugin's
# options are set.
set -uo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/common.sh"

# The wake's nonce for this prompt, if the daemon typed it: the file is
# read and removed either way, so a nonce never outlives its prompt.
# SESSION PROMPT_FILE.
oneiroi_wake_nonce() {
  local dir file letter nonce
  dir="$(oneiroi_coder_dir)" || return 0
  file="$dir/$(oneiroi_runtime)/wake/$(oneiroi_safe "$1")"
  [ -f "$file" ] || return 0
  letter="$(jq -r '.letter // empty | tostring' "$file" 2>/dev/null)"
  nonce="$(jq -r '.nonce // empty' "$file" 2>/dev/null)"
  rm -f "$file"
  printf '%s' "$letter" | grep -Eq '^[1-9][0-9]*$' || return 0
  printf '%s' "$nonce" | grep -Eq '^[0-9a-f]{32}$' || return 0
  [ "$(cat "$2")" = "Oneiroi: letter #$letter waits for this conversation." ] || return 0
  printf '%s' "$nonce"
}

main() {
  local payload session state key digest body out status turn_id model nonce
  payload="$(cat)"
  oneiroi_env || return 0
  oneiroi_record "$payload"

  session="$(printf '%s' "$payload" | jq -r '.session_id // empty' 2>/dev/null)"
  [ -n "$session" ] || return 0
  state="$(oneiroi_state "$session")" || return 0
  oneiroi_label "$state" "$payload"

  # The turn before this one, if it never reached its end.
  if [ -f "$state/prompt" ]; then
    oneiroi_attempts_terminal "$state" "$(cat "$state/turn_id" 2>/dev/null)" next_turn
    oneiroi_spool_unclosed "$state"
  fi

  # The words first, with this machine's clock: kept for the capture even
  # if the platform does not answer now. The platform's own instant
  # replaces the clock below when it does.
  printf '%s' "$payload" | jq -j '.prompt // ""' > "$state/prompt" 2>/dev/null
  oneiroi_now > "$state/started"
  rm -f "$state/turn" "$state/turn_id"
  turn_id="$(printf '%s' "$payload" | jq -r '.turn_id // empty' 2>/dev/null)"
  [ -n "$turn_id" ] && printf '%s' "$turn_id" > "$state/turn_id"
  model="$(printf '%s' "$payload" | jq -r '.model // empty' 2>/dev/null)"
  nonce="$(oneiroi_wake_nonce "$session" "$state/prompt")"
  oneiroi_open_mark "$session"

  if ! key="$(oneiroi_session_key "$state")"; then
    echo "(Oneiroi did not answer, so this turn carries nothing of the resident's memory from the platform. The witness's words are kept and captured when it answers again.)"
    return 0
  fi

  digest=""
  if [ ! -f "$state/prefix.failed" ]; then
    digest="$(cat "$state/digest" 2>/dev/null)"
  fi

  out="$(mktemp)"
  body="$out.body"
  oneiroi_session_file "$session" "$key" ""
  jq -n --arg k "$key" --rawfile text "$state/prompt" --arg d "$digest" --argjson limit "$(oneiroi_limit)" \
    --arg runtime "$(oneiroi_runtime)" --arg t "$turn_id" --arg m "$model" --arg n "$nonce" \
    '{session_key: $k, text: $text, prefix_digest: $d, runtime: $runtime, limit: $limit}
     + (if $t == "" then {} else {runtime_turn_id: $t} end)
     + (if $m == "" then {} else {model: $m} end)
     + (if $n == "" then {} else {wake_nonce: $n} end)' > "$body"
  status="$(oneiroi_api POST "/v1/residents/$ONEIROI_RESIDENT/turn-start" "$body" "$out")"

  if [ "$status" = 201 ]; then
    rm -f "$state/prefix.failed"
    jq -j '.turn_ref' "$out" > "$state/turn"
    jq -j '.started_at' "$out" > "$state/started"
    jq -j '.digest' "$out" > "$state/digest"
    jq -j '.text' "$out"
    oneiroi_deliver_attempts "$state"
  elif [ -n "$nonce" ] && [ "$status" = 422 ] &&
    jq -e '.error.details | .refusal == "superseded_wake" and (.line | type == "string")' "$out" >/dev/null 2>&1; then
    rm -f "$state/prompt" "$state/started" "$state/turn_id" "$state/reply.partial"
    jq -r '.error.details.line' "$out"
  else
    : > "$state/prefix.failed"
    echo "(Oneiroi did not answer this turn's request (status $status), so this turn carries nothing of the resident's memory from the platform. The witness's words are kept and captured when it answers again.)"
  fi
  rm -f "$out" "$body"
}

main "$@"
exit 0
