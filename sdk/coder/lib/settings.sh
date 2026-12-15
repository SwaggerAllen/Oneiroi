# shellcheck shell=bash
# The card's settings, read once a start (dioscuri#19, sunna#222).
# Sourced, never run, by the launcher (sdk/coder/bin/oneiroi-coder) and
# the delegate (sdk/coder/bin/oneiroi-delegate). Needs bash, curl and jq.
#
#   oneiroi_settings_read COMMAND RUNTIME CODERS URL RESIDENT TOKEN_FILE LABEL
#
# COMMAND is `launcher` or `delegate`, RUNTIME the runtime this command
# starts, CODERS the coder's directory (~/.config/oneiroi/coders/<slug>),
# LABEL the name its one printed line goes under. It sets:
#
#   S_PERMISSIONS     auto | ask
#   S_PRIMARY_MODEL   a model, or empty for the runtime's own default
#   S_SECONDARY_MODEL a model, or empty for the runtime's own default
#   S_NETWORK         true | false (Codex's sandbox network)
#   S_SOURCE          read | cache | defaults
#
# One POST to /v1/residents/<id>/coders/settings/read with the coder's
# token, from its 0600 file and given to curl on its stdin (`-K -`), never
# on a command line. The read carries every fallback record kept in
# CODERS/settings-fallbacks/ and deletes each the platform acknowledges.
# A good read is cached in CODERS/settings.cache.json (0600), written
# whole, so a hand edit there is overwritten by the next good read and is
# never more than what a failed read falls back to. A failed read
# (nothing answering, or nothing asked for want of a token, an address or
# a resident: unreachable; any status but 200: refused; a 200
# whose body has no valid settings for RUNTIME: malformed) uses the cache,
# else the defaults (Auto, the runtime's own models, the network on),
# prints one line saying which and why, and keeps a record (0600) for the
# next good read to carry. It never stops the start.

# A model is a free string the platform already checked; checked again
# here because it is written into Codex's configuration and onto a
# command line.
# ONEIROI_MODEL_RE is jq's (Oniguruma), ONEIROI_MODEL_ERE the same set
# for grep -E (POSIX: `]` first in the brackets, `-` last).
ONEIROI_MODEL_RE='^[A-Za-z0-9][A-Za-z0-9._:/\[\]-]{0,99}$'
ONEIROI_MODEL_ERE='^[A-Za-z0-9][]A-Za-z0-9._:/[-]{0,99}$'

oneiroi_settings_uuid() {
  if command -v uuidgen > /dev/null 2>&1; then
    uuidgen | tr 'A-Z' 'a-z'
  elif [ -r /proc/sys/kernel/random/uuid ]; then
    cat /proc/sys/kernel/random/uuid
  else
    openssl rand -hex 16 | sed -E 's/^(.{8})(.{4}).(.{3})(.)(.{3})(.{12})$/\1-\2-4\3-a\5-\6/'
  fi
}

# The settings object's entry for RUNTIME, when it is one this kit can
# apply: permissions auto|ask, each model null or a model, network null or
# a boolean. FILE RUNTIME JQ_PATH; prints the entry compact, or fails.
oneiroi_settings_entry() {
  jq -ce --arg rt "$2" --arg re "$ONEIROI_MODEL_RE" "$3"' | .[$rt]
    | select(type == "object")
    | select(.permissions == "auto" or .permissions == "ask")
    | select(all(.primary_model, .secondary_model; . == null or (type == "string" and test($re))))
    | select(.network == null or (.network | type) == "boolean")' "$1" 2> /dev/null
}

oneiroi_settings_read() {
  local command="$1" runtime="$2" coders="$3" url="${4%/}" resident="$5" token_file="$6" label="$7"
  local records="$coders/settings-fallbacks" cache="$coders/settings.cache.json"
  local tmp status entry="" reason="" used id f
  tmp="$(mktemp -d)"
  S_SOURCE=""

  # The body: the command, the runtime, the records not yet reported.
  local -a kept=()
  if [ -d "$records" ]; then
    for f in "$records"/*.json; do
      [ -f "$f" ] && jq -e 'type == "object" and (.id | type) == "string"' "$f" > /dev/null 2>&1 && kept+=("$f")
    done
  fi
  if [ ${#kept[@]} -gt 0 ]; then
    jq -s --arg c "$command" --arg r "$runtime" '{command: $c, runtime: $r, fallbacks: .}' "${kept[@]}" > "$tmp/body.json"
  else
    jq -n --arg c "$command" --arg r "$runtime" '{command: $c, runtime: $r, fallbacks: []}' > "$tmp/body.json"
  fi

  # Nothing is asked without a token, an address and a resident; the
  # line then names which was missing (the record's reason stays
  # unreachable: the platform was not reached).
  local unasked=""
  status=000
  if [ ! -r "$token_file" ]; then
    unasked="no readable token at $token_file"
  elif [ -z "$url" ] || [ -z "$resident" ]; then
    unasked="no Oneiroi address or resident is known here"
  else
    status="$(printf 'header = "Authorization: Bearer %s"\n' "$(tr -d '\n' < "$token_file")" |
      curl -sS -K - -X POST --max-time 15 -H 'Content-Type: application/json' -H 'Accept: application/json' \
        --data-binary "@$tmp/body.json" -o "$tmp/out" -w '%{http_code}' \
        "$url/v1/residents/$resident/coders/settings/read" 2> /dev/null || true)"
  fi

  case "$status" in
    000 | "") reason=unreachable ;;
    200)
      if entry="$(oneiroi_settings_entry "$tmp/out" "$runtime" '.settings')"; then
        (
          umask 077
          jq '{settings: .settings, read_at: .read_at}' "$tmp/out" > "$cache.new.$$" &&
            chmod 600 "$cache.new.$$" && mv "$cache.new.$$" "$cache"
        ) || rm -f "$cache.new.$$"
        for id in $(jq -r '.acknowledged // [] | .[] | strings' "$tmp/out" 2> /dev/null); do
          printf '%s' "$id" | grep -Eq '^[0-9a-f-]{36}$' && rm -f "$records/$id.json"
        done
        S_SOURCE=read
      else
        entry="" reason=malformed
      fi
      ;;
    *) reason=refused ;;
  esac

  local cache_bad=""
  if [ -z "$S_SOURCE" ]; then
    if [ -f "$cache" ] && entry="$(oneiroi_settings_entry "$cache" "$runtime" '.settings')"; then
      S_SOURCE=cache
    else
      [ -f "$cache" ] && cache_bad=1
      entry='{"permissions":"auto","primary_model":null,"secondary_model":null,"network":null}'
      S_SOURCE=defaults
    fi
  fi

  S_PERMISSIONS="$(printf '%s' "$entry" | jq -r '.permissions')"
  S_PRIMARY_MODEL="$(printf '%s' "$entry" | jq -r '.primary_model // empty')"
  S_SECONDARY_MODEL="$(printf '%s' "$entry" | jq -r '.secondary_model // empty')"
  S_NETWORK="$(printf '%s' "$entry" | jq -r 'if .network == false then "false" else "true" end')"

  if [ "$S_SOURCE" != read ]; then
    used="$S_SOURCE"
    (
      umask 077
      mkdir -p "$records" && chmod 700 "$records"
      id="$(oneiroi_settings_uuid)"
      jq -n --arg id "$id" --arg at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" --arg c "$command" --arg r "$runtime" \
        --arg u "$used" --arg why "$reason" --arg m "$S_PERMISSIONS" \
        '{id: $id, at: $at, command: $c, runtime: $r, used: $u, reason: $why, mode: $m}' > "$records/$id.json" &&
        chmod 600 "$records/$id.json"
    ) || true
    local why mode
    case "$reason" in
      unreachable) why="${unasked:-Oneiroi did not answer}" ;;
      refused) why="Oneiroi refused the read (status $status)" ;;
      *) why="Oneiroi's answer held no settings for $runtime" ;;
    esac
    if [ "$S_PERMISSIONS" = ask ]; then mode="Ask me"; else mode="Auto"; fi
    if [ "$used" = cache ]; then
      echo "$label: the card's settings could not be read ($reason: $why); using the last good read, of $(jq -r '.read_at // "an unknown time"' "$cache" 2> /dev/null), permissions $mode." >&2
    elif [ -n "$cache_bad" ]; then
      echo "$label: the card's settings could not be read ($reason: $why) and the last good read here holds none for $runtime that this kit can apply; using the defaults, permissions Auto." >&2
    else
      echo "$label: the card's settings could not be read ($reason: $why) and none was ever read here; using the defaults, permissions Auto." >&2
    fi
  fi
  rm -rf "$tmp"
  return 0
}
