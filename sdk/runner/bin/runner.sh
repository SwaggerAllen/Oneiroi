#!/usr/bin/env bash
# Oneiroi's runner (dioscuri#12, brain#154 to #160): a resident's turns,
# run on her witness's machine through the witness's own subscription.
# One daemon per resident, under her slug, a launchd job kept alive.
#
#   runner.sh run     the loop (launchd): heartbeat, ask for a turn, run
#                     it, answer it, again
#   runner.sh once    one pass of the loop: one heartbeat, one ask, at
#                     most one turn (a check by hand, and the kit's test)
#   runner.sh status  what the platform says of her runtime, for a look
#
# The loop (sdk/runner/README.md, "Contract"): `GET …/runner/next` until
# a turn is leased, `POST …/start` for its whole context, one fresh run
# of the backend (brain#159), `…/status` as the stream says, and
# `…/complete` with her words or `…/failed` with why. A heartbeat goes
# on the cadence the platform names, and while a turn runs it carries the
# turn's ref, which keeps the lease.
#
# The token is this script's, never the model's: every call to Oneiroi
# is made here with the header read from a config on curl's stdin, and
# the backend's MCP config, which carries it to `/mcp`, sits in the
# runner's settings folder, outside the folder the run works in and
# beyond the tools the run is denied (Read, Bash and the rest).
#
# Reads <config>/runner.conf (ONEIROI_URL, ONEIROI_RESIDENT, RUNNER_SLUG,
# RUNNER_BACKEND, RUNNER_CLAUDE_CONFIG, RUNNER_WORK) and the token from
# <config>/runner.json; <config> is ONEIROI_RUNNER_CONFIG, else the
# install's `.config-dir` beside the kit.
set -uo pipefail

KIT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CONFIG="${ONEIROI_RUNNER_CONFIG:-$(cat "$KIT/.config-dir" 2>/dev/null || echo "$HOME/.config/oneiroi/runner")}"

# The long poll's wait, in seconds, and how long to rest after the
# platform did not answer as the contract says (a 501 before its side is
# built, a 5xx, nothing at all).
WAIT="${ONEIROI_RUNNER_WAIT:-50}"
REST="${ONEIROI_RUNNER_REST:-30}"
# The heartbeat's cadence until the platform names one.
EVERY=30
ROUTED=runner

say() { echo "$(date -u +%Y-%m-%dT%H:%M:%SZ) runner $*"; }

load() {
  [ -r "$CONFIG/runner.conf" ] || {
    say "no $CONFIG/runner.conf: run the installer"
    return 1
  }
  # shellcheck disable=SC1091
  . "$CONFIG/runner.conf"
  ONEIROI_URL="${ONEIROI_URL%/}"
  RUNNER_BACKEND="${RUNNER_BACKEND:-claude-code}"
  ONEIROI_TOKEN="$(jq -r '.token // empty' "$CONFIG/runner.json" 2>/dev/null)"
  [ -n "${ONEIROI_URL:-}" ] && [ -n "${ONEIROI_RESIDENT:-}" ] && [ -n "$ONEIROI_TOKEN" ] || {
    say "the config is missing the URL, the resident or the token"
    return 1
  }
  BASE="/v1/residents/$ONEIROI_RESIDENT/runner"
}

# One request: METHOD PATH BODY_FILE(or "") OUT_FILE [MAX_SECONDS].
# Prints the HTTP status, 000 when nothing answered. The token is read by
# curl from its stdin (`-K -`): never a command line or a URL.
api() {
  local method="$1" path="$2" body="$3" out="$4" max="${5:-20}" code
  # `${data[@]+...}`: macOS's bash 3.2 calls an empty array unbound.
  local -a data=()
  [ -n "$body" ] && data=(--data-binary "@$body")
  code="$(printf 'header = "Authorization: Bearer %s"\n' "$ONEIROI_TOKEN" |
    curl -sS -K - -X "$method" --max-time "$max" \
      -H 'Content-Type: application/json' -H 'Accept: application/json' \
      ${data[@]+"${data[@]}"} -o "$out" -w '%{http_code}' "$ONEIROI_URL$path" 2>/dev/null)"
  echo "${code:-000}"
}

# A post whose answer is not read: PATH JSON. Prints the status.
post() {
  local f status
  f="$(mktemp)"
  printf '%s' "$2" > "$f.body"
  status="$(api POST "$1" "$f.body" "$f")"
  rm -f "$f" "$f.body"
  echo "$status"
}

backend_version() {
  case "$RUNNER_BACKEND" in
    claude-code) claude --version 2>/dev/null | head -1 ;;
    *) echo "" ;;
  esac
}

# The heartbeat (brain#158): TURN_REF or "". Leaves the answer's cadence
# and routing in `$1.alive` for `alive` to read; prints the status.
heartbeat() {
  local f status
  f="$(mktemp)"
  jq -cn --arg b "$RUNNER_BACKEND" --arg v "$VERSION" --arg t "${1:-}" \
    '{backend: $b} + (if $v == "" then {} else {backend_version: $v} end)
     + (if $t == "" then {} else {turn_ref: $t} end)' > "$f.body"
  status="$(api POST "$BASE/heartbeat" "$f.body" "$f")"
  [ "$status" = 200 ] && cp "$f" "$STATE/alive"
  rm -f "$f" "$f.body"
  echo "$status"
}

# The last heartbeat's answer: EVERY and ROUTED ("runner" while her
# setting still sends her turns here).
alive() {
  [ -s "$STATE/alive" ] || return 0
  EVERY="$(jq -r '.every_seconds // 30' "$STATE/alive" 2>/dev/null || echo 30)"
  ROUTED="$(jq -r '.runtime // "runner"' "$STATE/alive" 2>/dev/null || echo runner)"
}

# While a turn runs, a heartbeat carrying its ref on the named cadence,
# in the background; the caller kills it once the turn is answered.
beating() {
  while sleep "$EVERY"; do heartbeat "$1" > /dev/null; done
}

# Why a run failed, from what the backend said (its result line and its
# stderr): rate_limited, model_unavailable or crashed. FILE.
reason_of() {
  if grep -Eiq 'usage limit|rate.?limit|hit your limit|limit reached|too many requests' "$1"; then
    echo rate_limited
  elif grep -Eiq 'model[^.]*(not found|not_found|not available|unavailable|does not exist|invalid)|issue with the selected model' "$1"; then
    echo model_unavailable
  else
    echo crashed
  fi
}

# When a rate limit resets, if the backend said so: Claude Code's "usage
# limit reached|<epoch seconds>". Prints an ISO instant, or nothing. FILE.
reset_of() {
  local epoch
  epoch="$(grep -Eo 'limit reached\|[0-9]{10}' "$1" | head -1 | grep -Eo '[0-9]{10}')"
  [ -n "$epoch" ] || return 0
  date -u -r "$epoch" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -d "@$epoch" +%Y-%m-%dT%H:%M:%SZ
}

# The claude-code backend (README, "The claude-code backend"): one fresh
# headless run in the work folder under the runner's own Claude Code
# configuration, with the platform's MCP server and no other, her tools
# alone allowed. TURN_FILE CONTEXT_FILE DIR. Leaves in DIR: `texts` (her
# texts, one JSON string a line, in order), `cut` (her words cut at the
# safe word, when she said it), `result` (the stream's result line) and
# `err` (stderr). Posts status as the stream goes.
run_claude_code() {
  local turn="$1" ctx="$2" dir="$3" ref model pid line kind name delta current=""
  ref="$(jq -r '.turn_ref' "$turn")"
  model="$(jq -r '.backend_model' "$turn")"
  jq -r '.system' "$ctx" > "$dir/system"
  jq -r '[.opening[].text] | join("\n\n")' "$ctx" > "$dir/opening"
  : > "$dir/texts"
  mkfifo "$dir/stream"
  # The opening goes on stdin and the system prompt in a file: either
  # can be longer than a command line may be.
  (
    cd "$RUNNER_WORK" || exit 1
    CLAUDE_CONFIG_DIR="$RUNNER_CLAUDE_CONFIG" exec claude -p \
      --system-prompt-file "$dir/system" \
      --model "$model" \
      --output-format stream-json --verbose --include-partial-messages \
      --strict-mcp-config --mcp-config "$CONFIG/mcp.json" \
      --setting-sources user \
      --no-session-persistence \
      --permission-mode dontAsk \
      --allowedTools "mcp__oneiroi__*" \
      --disallowedTools "Bash,Edit,Write,Read,Glob,Grep,NotebookEdit,WebFetch,WebSearch,Task" \
      < "$dir/opening" > "$dir/stream" 2> "$dir/err"
  ) &
  pid=$!
  post "$BASE/turns/$ref/status" '{"state":"thinking"}' > /dev/null
  while IFS= read -r line; do
    kind="$(printf '%s' "$line" | jq -r '.type // empty' 2>/dev/null)"
    case "$kind" in
      stream_event)
        # Her words as they stream: the safe word is caught in the
        # message it is said in, before the run goes on.
        if printf '%s' "$line" | jq -e '.event.type == "message_start"' > /dev/null 2>&1; then
          current=""
        fi
        delta="$(printf '%s' "$line" |
          jq -j 'select(.event.type == "content_block_delta" and .event.delta.type == "text_delta") | .event.delta.text' 2>/dev/null)"
        current="$current$delta"
        case "$current" in
          *OUROBOROS*)
            printf '%s' "${current%%OUROBOROS*}" > "$dir/cut"
            pkill -P "$pid" 2> /dev/null
            kill "$pid" 2> /dev/null
            break
            ;;
        esac
        ;;
      assistant)
        printf '%s' "$line" | jq -c '.message.content[]? | select(.type == "text") | .text' >> "$dir/texts" 2>/dev/null
        name="$(printf '%s' "$line" | jq -r '[.message.content[]? | select(.type == "tool_use") | .name] | last // empty' 2>/dev/null)"
        if [ -n "$name" ]; then
          post "$BASE/turns/$ref/status" "$(jq -cn --arg t "$name" '{state: "tool", tool: $t}')" > /dev/null
        fi
        ;;
      user)
        post "$BASE/turns/$ref/status" '{"state":"thinking"}' > /dev/null
        ;;
      result)
        printf '%s\n' "$line" > "$dir/result"
        ;;
    esac
  done < "$dir/stream"
  wait "$pid" 2> /dev/null
  return 0
}

# One turn, leased: start it, run it, answer it. TURN_FILE.
take() {
  local turn="$1" ref dir status beat body texts n reason reset out
  ref="$(jq -r '.turn_ref' "$turn")"
  dir="$(mktemp -d)"
  status="$(api POST "$BASE/turns/$ref/start" "" "$dir/context")"
  if [ "$status" != 200 ]; then
    say "the turn $ref did not start ($status)"
    rm -rf "$dir"
    return 0
  fi
  beating "$ref" &
  beat=$!
  say "running $ref ($(jq -r '.kind + " " + .purpose' "$turn"))"
  case "$RUNNER_BACKEND" in
    claude-code) run_claude_code "$turn" "$dir/context" "$dir" ;;
    *) printf 'no backend %s here\n' "$RUNNER_BACKEND" > "$dir/err" ;;
  esac
  # Its sleep too, or the loop's output stays open until the sleep ends.
  pkill -P "$beat" 2> /dev/null
  kill "$beat" 2> /dev/null
  wait "$beat" 2> /dev/null

  if [ -f "$dir/cut" ]; then
    # Her safe word: the run is ended, and her words up to it are hers.
    body="$(jq -cn --rawfile cut "$dir/cut" --slurpfile said "$dir/texts" \
      '{reply: $cut, said: $said, stopped: "ouroboros"}')"
    status="$(post "$BASE/turns/$ref/complete" "$body")"
    say "stopped $ref at her safe word ($status)"
  elif [ -s "$dir/result" ] && jq -e '.is_error != true and .subtype == "success"' "$dir/result" > /dev/null 2>&1; then
    n="$(wc -l < "$dir/texts" | tr -d ' ')"
    texts="$(jq -cs '.' "$dir/texts")"
    body="$(jq -cn --argjson texts "$texts" --slurpfile result "$dir/result" '
      ($result[0]) as $r
      | {reply: (if ($texts | length) > 0 then $texts[-1] else ($r.result // "") end),
         said: ($texts[:-1])}
      + {usage: ({input_tokens: $r.usage.input_tokens, output_tokens: $r.usage.output_tokens,
                  duration_ms: $r.duration_ms} | with_entries(select(.value != null)))}')"
    status="$(post "$BASE/turns/$ref/complete" "$body")"
    say "answered $ref, $n text(s) ($status)"
  else
    cat "$dir/result" >> "$dir/err" 2> /dev/null
    reason="$(reason_of "$dir/err")"
    reset="$(reset_of "$dir/err")"
    out="$(mktemp)"
    jq -cn --arg r "$reason" --arg at "$reset" --arg d "$(tail -c 500 "$dir/err" | tr -d '\000')" \
      '{reason: $r, detail: $d} + (if $at == "" then {} else {reset_at: $at} end)' > "$out.body"
    status="$(api POST "$BASE/turns/$ref/failed" "$out.body" "$out")"
    say "failed $ref: $reason ($status, $(jq -r '.outcome // "?"' "$out" 2>/dev/null))"
    rm -f "$out" "$out.body"
    [ "$reason" = rate_limited ] && printf '%s\n' "${reset:-unnamed}" > "$STATE/limited"
  fi
  rm -rf "$dir"
}

# Rests until a reported rate limit resets (an hour at most, a minute at
# least, a quarter hour when the backend named no time), so the loop
# does not lease a turn the backend cannot run.
rest_limited() {
  local until secs=900 then
  until="$(cat "$STATE/limited" 2>/dev/null)"
  rm -f "$STATE/limited"
  if [ -n "$until" ] && [ "$until" != unnamed ]; then
    then="$(date -u -j -f %Y-%m-%dT%H:%M:%SZ "$until" +%s 2>/dev/null || date -u -d "$until" +%s 2>/dev/null)"
    [ -n "$then" ] && secs=$((then - $(date +%s)))
  fi
  [ "$secs" -lt 60 ] && secs=60
  [ "$secs" -gt 3600 ] && secs=3600
  say "rate limited: resting ${secs}s"
  sleep "$secs"
}

# One pass: a heartbeat, then, while her turns are routed here, one ask.
# 0 asked, 1 not routed here, 2 the platform did not answer as the
# contract says, 3 the token refused, 4 rate limited.
pass() {
  local status f
  status="$(heartbeat "")"
  case "$status" in
    200) alive ;;
    401 | 403)
      say "the token was refused ($status)"
      return 3
      ;;
    *)
      say "the platform answered the heartbeat $status"
      return 2
      ;;
  esac
  [ "$ROUTED" = runner ] || return 1
  f="$(mktemp)"
  status="$(api GET "$BASE/next?wait=$WAIT" "" "$f" $((WAIT + 15)))"
  case "$status" in
    200) take "$f" ;;
    204) ;;
    *)
      say "the platform answered next $status"
      rm -f "$f"
      return 2
      ;;
  esac
  rm -f "$f"
  [ -s "$STATE/limited" ] && return 4
  return 0
}

main() {
  load || exit 2
  STATE="$(mktemp -d)"
  trap 'rm -rf "$STATE"' EXIT
  VERSION="$(backend_version)"
  case "${1:-run}" in
    once)
      pass
      exit 0
      ;;
    status)
      local f
      f="$(mktemp)"
      api GET "/v1/residents/$ONEIROI_RESIDENT/runtime" "" "$f"
      cat "$f"
      echo
      rm -f "$f"
      ;;
    run)
      say "started for $ONEIROI_RESIDENT ($RUNNER_BACKEND $VERSION)"
      while true; do
        pass
        case $? in
          0) ;;
          1) sleep "$EVERY" ;;
          3) sleep 300 ;;
          4) rest_limited ;;
          *) sleep "$REST" ;;
        esac
      done
      ;;
    *)
      echo "usage: runner.sh run|once|status" >&2
      exit 2
      ;;
  esac
}

main "$@"
