#!/usr/bin/env bash
# Oneiroi Claude Code adapter: the Stop hook (spec §8, interface 2).
#
# Captures the turn from the hook payloads, never from the transcript's
# clock: the witness's words as the turn-start hook kept them from
# UserPromptSubmit's `prompt`, and the reply as Stop's
# `last_assistant_message`. Claude Code's docs say the transcript file
# "is written asynchronously and may lag", and that a Stop hook needing
# the final text should use that field instead of reading the file.
# The tool calls in between are not taken from the transcript, for the
# same reason; the memory tools' calls reach the platform through its
# MCP server under this turn, as events of their own.
#
# Posted with the turn's ref and the platform's start instant,
# idempotent on (session, start instant, content); spooled first, in this
# session's own spool, and delivered with everything spooled before it,
# so a turn is never lost to a blip and never stored twice.
#
# `stop_hook_active` is true when another Stop hook kept Claude going.
# This hook never does (it never exits 2 and prints no decision); on
# such a Stop the turn's words are already captured, and what is taken
# is the reply's further words, once, under the same turn.
#
# The capture carries the model the Stop payload reports, under either
# runtime (kumbukumbu#169): Claude Code's prompt hook reports none, so its
# turn takes the Stop's; a turn whose start recorded one keeps that.
#
# Under Codex (dioscuri#16, kumbukumbu#169) the capture carries Codex's
# `turn_id` and `ending: "stop"`; a Stop that does not continue the turn
# is the turn's terminal (kumbukumbu#171): its attempts are settled with
# the kind `stop`, and the open-turn marker the daemon reads is cleared.
# It prints nothing, or one JSON object: Codex takes no plain text from
# a Stop hook.
#
# The Stop continuation (Codex only; Claude Code's letter watch wakes it
# instead): when a letter to this conversation waits and the turn's last
# root attempt did not fail, and Codex has not already continued this
# turn at Stop (`stop_hook_active`), the hook asks the platform for a
# continuation (`POST …/continuations`, which holds the hourly bound,
# kumbukumbu#48) and answers `{"decision": "block", "reason": <its
# line>}`, so Codex goes on with the platform's line. Observed
# (2026-12-13, codex-cli 0.177.4): the continuation stays inside the same
# turn, under the same `turn_id`, and fires no UserPromptSubmit, so its
# line is never taken as the witness's words and never captured as a
# prompt; no wake file is written for it, since no turn start would read
# one. A continuing Stop writes nothing to the platform: the turn's words
# and every part of the reply are captured at the Stop that ends it.
#
# Reads the runtime's hook payload on stdin. A claim about Claude Code's
# payload until fixtures are recorded from a real session (conventions
# §9). Does nothing at all until the plugin's options are set.
set -uo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/common.sh"

# A continuation line for a letter waiting for this conversation that
# this session has not continued for, or nothing. STATE.
oneiroi_continuation() {
  local state="$1" key out status letter
  key="$(cat "$state/key" 2>/dev/null)"
  [ -n "$key" ] || return 1
  out="$(mktemp)"
  status="$(oneiroi_api GET "/v1/residents/$ONEIROI_RESIDENT/waiting?session_key=$key" "" "$out")"
  [ "$status" = 200 ] || {
    rm -f "$out"
    return 1
  }
  touch "$state/letters.continued"
  letter="$(jq -r --rawfile done "$state/letters.continued" '
    ($done | split("\n")) as $d
    | [.letters[] | .number | tostring | select(. as $n | ($d | index([$n])) == null)] | first // empty
  ' "$out" 2>/dev/null)"
  [ -n "$letter" ] || {
    rm -f "$out"
    return 1
  }
  jq -n --arg k "$key" --argjson l "$letter" '{session_key: $k, letter: $l}' > "$out.body"
  status="$(oneiroi_api POST "/v1/residents/$ONEIROI_RESIDENT/continuations" "$out.body" "$out")"
  echo "$letter" >> "$state/letters.continued"
  if [ "$status" = 201 ] && jq -e '.line | type == "string"' "$out" > /dev/null 2>&1; then
    jq -c '{decision: "block", reason: .line}' "$out"
    rm -f "$out" "$out.body"
    return 0
  fi
  rm -f "$out" "$out.body"
  return 1
}

main() {
  local payload session state active now turn_id decision="" extra model
  payload="$(cat)"
  oneiroi_env || return 0
  oneiroi_record "$payload"

  session="$(printf '%s' "$payload" | jq -r '.session_id // empty' 2>/dev/null)"
  [ -n "$session" ] || return 0
  state="$(oneiroi_state "$session")" || return 0
  active="$(printf '%s' "$payload" | jq -r '.stop_hook_active // false' 2>/dev/null)"
  printf '%s' "$payload" | jq -j '.last_assistant_message // ""' > "$state/reply" 2>/dev/null
  now="$(oneiroi_now)"
  turn_id="$(printf '%s' "$payload" | jq -r '.turn_id // empty' 2>/dev/null)"
  [ -n "$turn_id" ] || turn_id="$(cat "$state/turn_id" 2>/dev/null)"

  if [ "$(oneiroi_runtime)" = codex ] && [ "$active" != true ] && [ -f "$state/prompt" ] &&
    ! oneiroi_last_root_failed "$state" "$turn_id"; then
    decision="$(oneiroi_continuation "$state")" || decision=""
  fi

  if [ -n "$decision" ]; then
    # The reply so far, kept for the Stop that ends the turn.
    jq -n --rawfile a "$state/reply" --arg now "$now" --slurpfile kept <(cat "$state/reply.partial" 2>/dev/null || echo '[]') \
      '($kept[0] // []) + (if $a == "" then [] else [{role: "assistant", content: $a, sent_at: $now}] end)' \
      > "$state/reply.partial.new" 2>/dev/null && mv "$state/reply.partial.new" "$state/reply.partial"
    rm -f "$state/reply"
    printf '%s\n' "$decision"
    return 0
  fi

  extra="$(jq -cn --argjson a "$(oneiroi_turn_extra "$state")" '$a + {ending: "stop"}')"
  [ "$(oneiroi_runtime)" = codex ] || extra='{}'
  # The model the Stop reports (kumbukumbu#169): Claude Code's prompt
  # hook carries none and its Stop does, so the capture carries it and a
  # turn whose start recorded none takes it. As reported, never checked.
  model="$(printf '%s' "$payload" | jq -r '.model | if type == "string" then . elif type == "object" then (.id // empty) else empty end' 2>/dev/null)"
  [ -z "$model" ] || extra="$(jq -cn --argjson e "$extra" --arg m "$model" '$e + {model: $m}')"
  if [ -f "$state/prompt" ]; then
    jq -n --rawfile u "$state/prompt" --rawfile a "$state/reply" \
      --arg at "$(cat "$state/started" 2>/dev/null)" --arg now "$now" \
      --slurpfile kept <(cat "$state/reply.partial" 2>/dev/null || echo '[]') \
      '[{role: "user", content: $u, sent_at: $at}] + ($kept[0] // [])
       + (if $a == "" then [] else [{role: "assistant", content: $a, sent_at: $now}] end)' \
      > "$state/messages.json" &&
      oneiroi_spool "$state" "$state/messages.json" "$extra" &&
      rm -f "$state/prompt" "$state/reply.partial" && mv "$state/reply" "$state/replied"
  elif [ "$active" = true ] && [ -s "$state/reply" ] && [ -f "$state/started" ] &&
    ! cmp -s "$state/reply" "$state/replied"; then
    jq -n --rawfile a "$state/reply" --arg now "$now" \
      '[{role: "assistant", content: $a, sent_at: $now}]' > "$state/messages.json" &&
      oneiroi_spool "$state" "$state/messages.json" "$extra" &&
      mv "$state/reply" "$state/replied"
  fi
  rm -f "$state/messages.json" "$state/reply"

  oneiroi_open_clear "$session"
  oneiroi_attempts_terminal "$state" "$turn_id" stop
  oneiroi_deliver "$state"
  oneiroi_deliver_attempts "$state"
}

main "$@"
exit 0
