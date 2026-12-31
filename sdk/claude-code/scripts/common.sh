# shellcheck shell=bash
# Oneiroi Claude Code adapter: what the three hooks share (spec §8).
# Sourced, never run, from the plugin's `scripts/`. Needs bash, curl and jq.
#
# Every hook exits 0 whatever happens. On UserPromptSubmit an exit of 2
# blocks the witness's prompt and on Stop it keeps Claude going (Claude
# Code's hook docs); jq exits 2 on its own errors, so no hook lets a
# command's status become its own.
#
# The token never reaches a command line, a URL or the output: curl
# reads the header from a config on its stdin (`-K -`), so it is not in
# the process list either.

# The state holds the witness's words until they are delivered.
umask 077

# Claude Code adds at most 10,000 characters of one hook's output to the
# context and turns the rest into a file path with a preview (its hook
# docs, "Add context for Claude"). Its count is JavaScript's, in UTF-16
# units, where one character outside the BMP is two, so the platform is
# asked for 9,000 of its own: a margin, not a measurement.
ONEIROI_LIMIT=9000

# The three values the plugin's userConfig asks for when it is enabled,
# which Claude Code exports to every hook as CLAUDE_PLUGIN_OPTION_<KEY>
# (its plugin manifest reference); the token is a sensitive option, kept
# in Claude Code's secure credential store rather than settings.json.
# Under Codex, which has no plugin options, the coder's launcher
# (`oneiroi-codex`, sdk/coder) exports the same three as ONEIROI_URL,
# ONEIROI_RESIDENT and ONEIROI_CODER_TOKEN, the token read from its 0600
# file (dioscuri#16): the options are read first and these are the
# fallback. Nothing else is read: no env file beside the scripts. Unset,
# every hook does nothing at all, so a plugin installed but not
# configured is silent.
oneiroi_env() {
  ONEIROI_URL="${CLAUDE_PLUGIN_OPTION_URL:-${ONEIROI_URL:-}}"
  ONEIROI_URL="${ONEIROI_URL%/}"
  ONEIROI_RESIDENT="${CLAUDE_PLUGIN_OPTION_RESIDENT:-${ONEIROI_RESIDENT:-}}"
  ONEIROI_TOKEN="${CLAUDE_PLUGIN_OPTION_TOKEN:-${ONEIROI_CODER_TOKEN:-}}"
  [ -n "$ONEIROI_URL" ] && [ -n "$ONEIROI_RESIDENT" ] && [ -n "$ONEIROI_TOKEN" ]
}

# The runtime these hooks run under: the launcher says (ONEIROI_RUNTIME);
# a Claude Code session started any other way is Claude Code's. The
# platform records the runtime its adapter is bound to whatever is sent
# (kumbukumbu#169); the name sent is the one it would refuse if wrong.
oneiroi_runtime() { printf '%s' "${ONEIROI_RUNTIME:-claude-code}"; }

# Codex takes a hook's whole output as context (`additionalContextLimit =
# 0` on the handler, so nothing spills to a file), so its cap is ours:
# the kit's own constant, sized for Codex's context window rather than
# Claude Code's 10,000-character hook limit (README, "The mirror").
ONEIROI_CODEX_LIMIT=32000

# The characters asked for, by runtime.
oneiroi_limit() {
  case "$(oneiroi_runtime)" in
    codex) printf '%s' "$ONEIROI_CODEX_LIMIT" ;;
    *) printf '%s' "$ONEIROI_LIMIT" ;;
  esac
}

# The coder's own folder on this machine (sdk/coder, contract §2.4),
# where the launcher keeps the pid it started and the hooks keep what
# the truss daemon reads: the running session, the open-turn markers and
# the wake files. Only a coder the launcher started has a slug; any
# other session (a writing room, a Claude Code session started by hand)
# writes none of it.
oneiroi_coder_dir() {
  [ -n "${ONEIROI_SLUG:-}" ] || return 1
  printf '%s' "${ONEIROI_CODERS_DIR:-$HOME/.config/oneiroi/coders}/$ONEIROI_SLUG"
}

# The open-turn marker the daemon reads as "busy" (truss#5): written at
# turn start, cleared by a Stop that does not continue, an interruption
# or the session's end. SESSION_ID.
oneiroi_open_mark() {
  local dir
  dir="$(oneiroi_coder_dir)" || return 0
  mkdir -p "$dir/$(oneiroi_runtime)/open" 2>/dev/null && : > "$dir/$(oneiroi_runtime)/open/$(oneiroi_safe "$1")"
}

oneiroi_open_clear() {
  local dir
  dir="$(oneiroi_coder_dir)" || return 0
  rm -f "$dir/$(oneiroi_runtime)/open/$(oneiroi_safe "$1")"
}

# The running session, for the daemon's target check (truss#5):
# `<runtime>.session`, 0600, {session_id, session_key, source, at}.
# SESSION_ID SESSION_KEY(or "") SOURCE (or "": the one already there).
oneiroi_session_file() {
  local dir file src="$3"
  dir="$(oneiroi_coder_dir)" || return 0
  mkdir -p "$dir" 2>/dev/null || return 0
  file="$dir/$(oneiroi_runtime).session"
  [ -n "$src" ] || src="$(jq -r --arg s "$1" 'select(.session_id == $s) | .source // empty' "$file" 2>/dev/null)"
  [ -n "$src" ] || src=startup
  jq -n --arg s "$1" --arg k "$2" --arg src "$src" --arg at "$(oneiroi_now)" \
    '{session_id: $s, session_key: (if $k == "" then null else $k end), source: $src, at: $at}' \
    > "$file.tmp" 2>/dev/null && mv "$file.tmp" "$file"
}

# A Claude Code or Codex session id, made safe to name a file.
oneiroi_safe() { printf '%s' "$1" | tr -c 'A-Za-z0-9_-' '_'; }

# With the plugin's `record_fixtures` option set to a folder (or
# ONEIROI_RECORD_FIXTURES in the environment Claude Code was started
# from, which its hooks inherit), each hook's raw stdin is copied there, so a real session records the payloads the fixtures under
# `fixtures/` only claim. The payload is Claude Code's; it never holds
# the token. It does hold the witness's words and local paths: read a
# recording before committing it.
oneiroi_record() {
  local dir="${CLAUDE_PLUGIN_OPTION_RECORD_FIXTURES:-${ONEIROI_RECORD_FIXTURES:-}}" event
  [ -n "$dir" ] || return 0
  event="$(printf '%s' "$1" | jq -r '.hook_event_name // "unknown"' 2>/dev/null || echo unknown)"
  mkdir -p "$dir" 2>/dev/null &&
    printf '%s' "$1" > "$dir/$event-$(date -u +%Y%m%dT%H%M%SZ)-$$.json" || true
}

# A session's own state directory, keyed by Claude Code's session id so
# two sessions in one folder share nothing: its platform session key, its
# folder's base name, the turn in flight (ref, start instant, the
# witness's words), the digest of the prefix it was given, and its spool
# of turns not yet delivered. Under the plugin's data directory, which
# Claude Code keeps across plugin updates (never under the plugin's own
# root, which an update replaces). Claude Code's session id is sanitised
# before it names a directory.
oneiroi_state_root() { printf '%s' "${CLAUDE_PLUGIN_DATA:-${XDG_STATE_HOME:-$HOME/.local/state}/oneiroi}"; }

oneiroi_state() {
  local id
  id="$(oneiroi_safe "$1")"
  mkdir -p "$(oneiroi_state_root)/$id" && chmod 700 "$(oneiroi_state_root)" 2>/dev/null
  printf '%s' "$(oneiroi_state_root)/$id"
}

oneiroi_now() { date -u +%Y-%m-%dT%H:%M:%SZ; }

# One request: METHOD PATH BODY_FILE(or "") OUT_FILE. Prints the HTTP
# status, 000 when nothing answered.
oneiroi_api() {
  local method="$1" path="$2" body="$3" out="$4"
  # `${data[@]+...}` rather than `"${data[@]}"`: macOS ships bash 3.2,
  # where an empty array under `set -u` is an unbound variable, so every
  # GET failed before curl ran and the session started without context.
  local -a data=()
  [ -n "$body" ] && data=(--data-binary "@$body")
  printf 'header = "Authorization: Bearer %s"\n' "$ONEIROI_TOKEN" |
    curl -sS -K - -X "$method" --max-time "${ONEIROI_TIMEOUT:-20}" \
      -H 'Content-Type: application/json' -H 'Accept: application/json' \
      ${data[@]+"${data[@]}"} -o "$out" -w '%{http_code}' "$ONEIROI_URL$path" 2>/dev/null || true
}

# The folder this Claude Code session works in, by its base name alone:
# what the witness's list and her context call the conversation
# (kumbukumbu#40). Taken from the payload's `cwd`, else the project
# directory Claude Code exports to hooks, and kept once, so the name a
# conversation opens with is the one it keeps. The full path never
# leaves this machine: it names the account and everything above the
# project, and the platform keeps the base name even if sent more.
# STATE PAYLOAD.
oneiroi_label() {
  local state="$1" cwd
  [ -s "$state/label" ] && return 0
  cwd="$(printf '%s' "$2" | jq -r '.cwd // empty' 2>/dev/null)"
  [ -n "$cwd" ] || cwd="${CLAUDE_PROJECT_DIR:-}"
  [ -n "$cwd" ] || return 0
  cwd="${cwd%/}"
  printf '%s' "${cwd##*/}" > "$state/label"
}

# The platform session this Claude Code session speaks under, opened on
# first need and kept in the state directory: one Claude Code session,
# one conversation on Oneiroi, never the Oneiroi chat. The body says
# `main` because a server from before the adapter kind refuses any other
# word from an adapter; a server since opens an adapter's token's
# session as its own kind whatever the body says (kumbukumbu#40), and
# reads the folder's name and the runtime from it.
#
# After an open that failed it opens again only once a pause has passed
# (kumbukumbu/conversations#6): ONEIROI_OPEN_PAUSE seconds (60) after the
# first failure, doubling with each one after it up to thirty minutes,
# `open.failed` holding the count and the instant of the last. Without it
# every hook opened another conversation while the platform was slow,
# and each opening made it slower.
oneiroi_session_key() {
  local state="$1" out status
  if [ -s "$state/key" ]; then
    cat "$state/key"
    return 0
  fi
  oneiroi_open_paused "$state" && return 1
  out="$(mktemp)"
  # `label` is jq 1.6's keyword, as a key and as `$label`, and refused
  # the whole expression there, so the session opened with no name: the
  # variable is `$name` and the key is quoted.
  jq -n --arg name "$(cat "$state/label" 2>/dev/null)" \
    --arg runtime "$(oneiroi_runtime)" \
    '{kind: "main", runtime: $runtime} + (if $name == "" then {} else {"label": $name} end)' \
    > "$out.body"
  status="$(oneiroi_api POST "/v1/residents/$ONEIROI_RESIDENT/sessions" "$out.body" "$out")"
  if [ "$status" = 201 ] && jq -ej '.key' "$out" > "$state/key.new" 2>/dev/null; then
    mv "$state/key.new" "$state/key"
    rm -f "$out" "$out.body" "$state/open.failed"
    cat "$state/key"
  else
    rm -f "$out" "$out.body" "$state/key.new"
    oneiroi_open_failed "$state"
    return 1
  fi
}

# Whether this session is in its pause after a failed open. STATE.
oneiroi_open_paused() {
  local count at pause now
  [ -s "$1/open.failed" ] || return 1
  read -r count at < "$1/open.failed" 2>/dev/null || return 1
  case "$count$at" in '' | *[!0-9]*) return 1 ;; esac
  pause="${ONEIROI_OPEN_PAUSE:-60}"
  case "$pause" in '' | *[!0-9]*) pause=60 ;; esac
  while [ "$count" -gt 1 ] && [ "$pause" -lt 1800 ]; do
    pause=$((pause * 2))
    count=$((count - 1))
  done
  [ "$pause" -gt 1800 ] && pause=1800
  now="$(date -u +%s)"
  [ $((now - at)) -lt "$pause" ]
}

# Counts a failed open, with its instant in epoch seconds. STATE.
oneiroi_open_failed() {
  local count=0 at
  [ -s "$1/open.failed" ] && read -r count at < "$1/open.failed" 2>/dev/null
  case "$count" in '' | *[!0-9]*) count=0 ;; esac
  printf '%s %s\n' "$((count + 1))" "$(date -u +%s)" > "$1/open.failed"
}

# Spools a turn for delivery, in this Claude Code session's own spool:
# the body as the capture route takes it, with the Claude Code session
# it belongs to so a body spooled before the platform session could be
# opened gets its key at delivery. One spool a session, so two sessions
# stopping at once never deliver, open a conversation for, or reject
# each other's turns. STATE MESSAGES_FILE (a JSON array) [EXTRA], EXTRA a
# JSON object merged into the body: the runtime's turn id and how the
# turn ended (kumbukumbu#169: `ending`, `reply_unavailable`).
oneiroi_spool() {
  local state="$1" messages="$2" extra="${3:-}" spool session name ref
  [ -n "$extra" ] || extra='{}'
  ref="$(cat "$state/turn" 2>/dev/null)"
  spool="$state/spool"
  session="$(basename "$state")"
  mkdir -p "$spool"
  # Named so the shell's sort is the order spooled: the second, then a
  # count this session's spool keeps, since two turns spooled in one
  # second once delivered by their process ids, the second turn first.
  local seq
  seq=$(($(cat "$spool/.seq" 2>/dev/null || echo 0) + 1))
  echo "$seq" > "$spool/.seq"
  name="$spool/$(date -u +%Y%m%dT%H%M%SZ)-$(printf '%010d' "$seq")-$$.json"
  jq -n \
    --arg session "$session" \
    --arg key "$(cat "$state/key" 2>/dev/null)" \
    --arg ref "$ref" \
    --arg started "$(cat "$state/started" 2>/dev/null || oneiroi_now)" \
    --slurpfile messages "$messages" \
    --argjson extra "$extra" \
    '{claude_session: $session,
      body: ({session_key: $key, started_at: $started, messages: $messages[0]}
             + (if $ref == "" then {} else {turn_ref: $ref} end) + $extra)}' \
    > "$name.tmp" && mv "$name.tmp" "$name"
}

# Delivers what is spooled: this session's own turns first, then any
# other session's still waiting (one that ended while the platform was
# away) whose platform session is already open, since a hook never opens
# a conversation on another session's behalf. A spool a plugin build
# before per-session spools left at the data directory's root is moved
# to the session each turn names. Stops at the first sign the platform
# is not answering. STATE.
oneiroi_deliver() {
  local own="$1" root f session dir state
  root="$(oneiroi_state_root)"
  if [ -d "$root/spool" ]; then
    for f in "$root/spool"/*.json; do
      [ -e "$f" ] || continue
      session="$(jq -r '.claude_session // empty' "$f" 2>/dev/null)"
      [ -n "$session" ] || continue
      dir="$(oneiroi_state "$session")/spool"
      mkdir -p "$dir" && mv "$f" "$dir/" 2>/dev/null
    done
  fi
  oneiroi_deliver_spool "$own" || return 0
  for dir in "$root"/*/spool; do
    [ -d "$dir" ] || continue
    state="${dir%/spool}"
    [ "$state" = "$own" ] && continue
    [ -s "$state/key" ] || continue
    oneiroi_deliver_spool "$state" || break
  done
}

# Delivers one session's spool, oldest first, under a lock (a directory,
# made or not in one step), so two hooks never send one turn at once; a
# lock older than two minutes is a hook that died holding it. Capture is
# idempotent on (session, start instant, content), so a turn sent twice
# is stored once. Nothing answering, a 5xx, 401, 408 or 429 keeps the
# turn and returns 1; any other refusal moves it to `spool/rejected/` so
# one turn the platform will never take does not hold back the rest.
# STATE.
oneiroi_deliver_spool() {
  local state="$1" spool="$1/spool" lock="$1/spool.lock" f out status key rc=0
  [ -d "$spool" ] || return 0
  find "$lock" -maxdepth 0 -mmin +2 -exec rmdir {} \; 2>/dev/null
  mkdir "$lock" 2>/dev/null || return 0
  out="$(mktemp)"
  for f in "$spool"/*.json; do
    [ -e "$f" ] || continue
    key="$(jq -r '.body.session_key // ""' "$f" 2>/dev/null)"
    if [ -z "$key" ]; then
      key="$(oneiroi_session_key "$state")" || {
        rc=1
        break
      }
    fi
    jq --arg key "$key" '.body | .session_key = $key' "$f" > "$out.body" 2>/dev/null || {
      mkdir -p "$spool/rejected" && mv "$f" "$spool/rejected/"
      continue
    }
    status="$(oneiroi_api POST "/v1/residents/$ONEIROI_RESIDENT/turns" "$out.body" "$out")"
    case "$status" in
      2??) rm -f "$f" ;;
      000 | 5?? | 401 | 408 | 429)
        echo "oneiroi: the platform answered $status; the turn stays spooled for the next stop" >&2
        rc=1
        break
        ;;
      *)
        mkdir -p "$spool/rejected" && mv "$f" "$spool/rejected/"
        echo "oneiroi: the platform refused a turn ($status); kept in $spool/rejected" >&2
        ;;
    esac
  done
  rm -f "$out" "$out.body"
  rmdir "$lock" 2>/dev/null
  return "$rc"
}

# How a turn ended without the reply in hand, by runtime: Codex reports
# an interruption itself (its Interrupt hook), so a turn closed any other
# way without a Stop ended without one, its reply unavailable; Claude
# Code has no such event, and a turn its next prompt finds unclosed was
# interrupted, by inference (README, "The mirror").
oneiroi_unclosed_ending() {
  case "$(oneiroi_runtime)" in
    codex) printf '%s' '{"ending": "ended_without_stop", "reply_unavailable": true}' ;;
    *) printf '%s' '{"ending": "interrupted"}' ;;
  esac
}

# The runtime's own turn id for the turn in flight, as a JSON fragment
# for a capture body ({} when the runtime gives none, as Claude Code).
oneiroi_turn_extra() {
  local id
  id="$(cat "$1/turn_id" 2>/dev/null)"
  if [ -n "$id" ]; then jq -cn --arg t "$id" '{runtime_turn_id: $t}'; else printf '{}'; fi
}

# Spools the words of a turn that is over without its reply: the
# previous turn when the next prompt comes, or the open one at the
# session's end. STATE [ENDING_JSON].
oneiroi_spool_unclosed() {
  local state="$1" ending="${2:-}"
  [ -f "$state/prompt" ] || return 0
  [ -n "$ending" ] || ending="$(oneiroi_unclosed_ending)"
  jq -n --rawfile u "$state/prompt" --arg at "$(cat "$state/started" 2>/dev/null)" \
    '[{role: "user", content: $u, sent_at: $at}]' > "$state/messages.json" &&
    oneiroi_spool "$state" "$state/messages.json" \
      "$(jq -cn --argjson a "$(oneiroi_turn_extra "$state")" --argjson b "$ending" '$a + $b')"
  rm -f "$state/prompt" "$state/messages.json" "$state/replied"
}

# The attempt record (kumbukumbu#171, contract §6.5): the synchronous
# PostModelRequest recorder appends one line per model request to
# `$STATE/attempts/<turn_id>.jsonl`; a terminal (Stop that does not
# continue, Interrupt, the next prompt, SessionEnd, the launcher's
# sweep) writes `<turn_id>.terminal` with its kind and N, the lines at
# that moment, and the spool sends both. STATE TURN_ID KIND.
oneiroi_attempts_terminal() {
  local dir="$1/attempts" turn="$2" kind="$3" n f done
  [ -n "$turn" ] || return 0
  mkdir -p "$dir"
  f="$dir/$(oneiroi_safe "$turn")"
  # One terminal a turn: a later one (a next prompt after a Stop) is none.
  for done in "$f" "$dir/sent/${f##*/}" "$dir/rejected/${f##*/}"; do
    [ -f "$done.terminal" ] && return 0
  done
  n=0
  [ -f "$f.jsonl" ] && n="$(wc -l < "$f.jsonl" | tr -d ' ')"
  jq -cn --arg t "$turn" --arg k "$kind" --argjson n "${n:-0}" \
    '{runtime_turn_id: $t, kind: $k, n: $n}' > "$f.terminal.tmp" && mv "$f.terminal.tmp" "$f.terminal"
}

# Whether the last root attempt of a turn failed (a line with no
# agent_id is the root's): a Stop never continues such a turn. STATE TURN_ID.
oneiroi_last_root_failed() {
  local f="$1/attempts/$(oneiroi_safe "$2").jsonl"
  [ -s "$f" ] || return 1
  jq -s -e '[.[] | select(.agent_id == null)] | last | .status == "failed"' "$f" > /dev/null 2>&1
}

# Sends every turn that has reached its terminal, its lines and its
# terminal together (each idempotent on the platform), and keeps a
# turn not yet answered for the next delivery. STATE.
oneiroi_deliver_attempts() {
  local state="$1" dir="$1/attempts" t base key out status
  [ -d "$dir" ] || return 0
  key="$(cat "$state/key" 2>/dev/null)"
  [ -n "$key" ] || return 0
  out="$(mktemp)"
  for t in "$dir"/*.terminal; do
    [ -e "$t" ] || continue
    base="${t%.terminal}"
    jq -n --arg k "$key" --slurpfile term "$t" --rawfile lines "$( [ -f "$base.jsonl" ] && printf '%s' "$base.jsonl" || printf '/dev/null')" \
      '{session_key: $k, runtime_turn_id: $term[0].runtime_turn_id,
        lines: ($lines | split("\n") | map(select(length > 0) | fromjson)),
        terminal: {kind: $term[0].kind, n: $term[0].n}}' > "$out.body" 2>/dev/null || continue
    status="$(oneiroi_api POST "/v1/residents/$ONEIROI_RESIDENT/attempts" "$out.body" "$out")"
    case "$status" in
      2??) mkdir -p "$dir/sent" && mv "$t" "$dir/sent/" && { [ -f "$base.jsonl" ] && mv "$base.jsonl" "$dir/sent/" || true; } ;;
      000 | 5?? | 401 | 408 | 429) break ;;
      *)
        mkdir -p "$dir/rejected" && mv "$t" "$dir/rejected/" && { [ -f "$base.jsonl" ] && mv "$base.jsonl" "$dir/rejected/" || true; }
        echo "oneiroi: the platform refused a turn's attempts ($status); kept in $dir/rejected" >&2
        ;;
    esac
  done
  rm -f "$out" "$out.body"
}

# A fresh UUID v4, lowercase: uuidgen where there is one (a Mac), the
# kernel's under Linux, else from openssl's random bytes.
oneiroi_uuid() {
  if command -v uuidgen > /dev/null 2>&1; then
    uuidgen | tr 'A-Z' 'a-z'
  elif [ -r /proc/sys/kernel/random/uuid ]; then
    cat /proc/sys/kernel/random/uuid
  else
    openssl rand -hex 16 | sed -E 's/^(.{8})(.{4}).(.{3})(.)(.{3})(.{12})$/\1-\2-4\3-a\5-\6/'
  fi
}

# The local socket of the truss daemon (truss#4, contract §10.5).
oneiroi_truss_sock() { printf '%s' "$HOME/.config/oneiroi/truss/sock"; }

# One request on the local socket, one connection: LINE on stdin of the
# connection, the daemon's reply on stdout, waiting up to WAIT seconds.
# socat where it is (Claude Code's Linux sandbox needs it, so setup
# checks it there), else nc -U (a Mac has it). Nothing listening is a
# status of 1 and no output. LINE WAIT.
oneiroi_local() {
  local sock
  sock="$(oneiroi_truss_sock)"
  [ -S "$sock" ] || return 1
  if command -v socat > /dev/null 2>&1; then
    printf '%s\n' "$1" | socat -t "$2" -T "$2" - "UNIX-CONNECT:$sock" 2>/dev/null
  elif command -v nc > /dev/null 2>&1; then
    printf '%s\n' "$1" | nc -U -w "$2" "$sock" 2>/dev/null
  else
    return 1
  fi
}
