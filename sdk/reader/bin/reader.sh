#!/usr/bin/env bash
# Oneiroi's reader (xenia#11, kumbukumbu#48): the inbound hands on the
# witness's machine. It reads what reaches the resident (Substack DMs in
# a browser profile signed in as her, her Gmail through the witness's
# claude.ai connector), delivers it to Oneiroi, and sends the replies the
# witness approved, exactly as approved.
#
#   reader.sh wait    every few minutes (launchd): asks Oneiroi what waits
#                     for the reader and sends only when a reply does
#   reader.sh scrape  twice a day (launchd): reads and delivers
#   reader.sh send    sends the approved replies now
#   reader.sh research  researches the open questions now (seshat#38)
#   reader.sh fetch     fetches the external sources asked for (seshat#46):
#                       plain curl and a converter, no model

#   reader.sh publish   tries each eligible approval once, then checks
#                       public posts immediately. Only the witness
#                       publishes on Substack (seshat#42).
#   reader.sh route     does the runs asked of the resident's own routes
#                       (xenia#19): read-only, through the route's profile
#   reader.sh login [profile]  opens a profile's browser, visible, to sign
#                     in once: Substack as the resident unless named; under
#                     WSL2, Chrome for Linux through WSLg, on the Mac
#                     Chrome's own binary, saying the window closed only
#                     once its own Chrome held the profile and exited 0,
#                     and any other ending for what it is (xenia#21). It
#                     marks the profile while its window can be open, and
#                     the runs stand down from it (xenia#22, xenia#23)
#   reader.sh login --closed [profile]  the witness's word that the
#                     sign-in windows on a profile are closed, for a mark
#                     whose login is gone (xenia#22)
#
# What to do comes from Oneiroi's route registry (xenia#19): every route
# with its runner, its profile and whether it can fire. A profile the
# witness revoked leaves its routes unable, and the run that would use
# it does nothing through it: no account, no tool, no browser.
#
# The model never holds the Oneiroi token: this script makes every call
# to Oneiroi, and headless Claude Code only reads and writes JSON files
# in `work/`. The browser reaches only the sites on the witness's
# allowlists, set on Connections and read from Oneiroi at each run
# (xenia#16): one for reading correspondence, one for research. A scrape
# run cannot type, so a stranger's message cannot make it send anything;
# a send run is given the approved replies and nothing else to do; a
# research run browses in a profile signed in nowhere, so whatever it
# types can post or send nothing as the resident.
#
# Reads ~/.config/oneiroi/reader.conf (ONEIROI_URL, ONEIROI_RESIDENT,
# SUBSTACK_ACCOUNT, EMAIL_ACCOUNT, READER_ORIGINS) and the token from
# ~/.config/oneiroi/reader.json, never from the environment of a model.
set -uo pipefail

# The kit (scripts, prompts) and the folder runs work in: one and the same
# once installed; apart only for the kit's test.
KIT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
READER="${ONEIROI_READER_DIR:-$KIT}"
# Its own settings: named by the job, else by the install (one reader
# per resident, each with its own), else the first install's place.
CONFIG="${ONEIROI_READER_CONFIG:-$(cat "$READER/.config-dir" 2>/dev/null || echo "$HOME/.config/oneiroi")}"
. "$KIT/lib/common.sh"

# How many times a reply is tried before it is left for the witness.
ATTEMPTS="${ONEIROI_READER_ATTEMPTS:-3}"

say() { echo "$(date -u +%Y-%m-%dT%H:%M:%SZ) reader $*"; }

# How many times `$1` is written in the tries file `$2`: 0 when the file is
# missing or holds others. `grep -c` prints 0 AND exits 1 on no match, so
# the old `$(grep -c … || echo 0)` read "0\n0" once a file held another
# number, and the arithmetic failed: from 2026-11-10 an external that kept
# failing beside one tried before stopped every wait at the fetch step,
# and digest #7 sat unanswered behind it for four days.
tries_of() { local n; n="$(grep -cx "$1" "$2" 2>/dev/null)"; echo "${n:-0}"; }

setup() {
  [ -r "$CONFIG/reader.conf" ] || { say "no $CONFIG/reader.conf; run install.sh"; exit 0; }
  # shellcheck disable=SC1091
  . "$CONFIG/reader.conf"
  ONEIROI_URL="${ONEIROI_URL%/}"
  ONEIROI_TOKEN="$(jq -r '.token // empty' "$CONFIG/reader.json" 2>/dev/null)"
  [ -n "$ONEIROI_URL" ] && [ -n "${ONEIROI_RESIDENT:-}" ] && [ -n "$ONEIROI_TOKEN" ] ||
    { say "the reader is not configured (url, resident or token missing)"; exit 0; }
  STATE="$READER/state"
  WORK="$READER/work"
  # What the reader made and what it reported, kept until Oneiroi takes
  # it (xenia#32, xenia#33).
  ANSWERS="$STATE/answers"
  SENT="$STATE/sent"
  DRAFTED="$STATE/drafted"
  TRIES="$STATE/draft-tries"
  mkdir -p "$STATE" "$WORK" && chmod 700 "$STATE" "$WORK"
  OUT="$(mktemp)"
  trap reader_exit EXIT
}

# On a run's exit: its scratch file, the run lock unless another run
# holds it, and its run marks (xenia#23), whatever ended it.
reader_exit() {
  rm -f "${OUT:-}"
  [ -n "${KEEP_LOCK:-}" ] || rmdir "$STATE/lock" 2>/dev/null
  local m
  for m in ${RUN_MARKS[@]+"${RUN_MARKS[@]}"}; do rm -f "$m"; done
}

# One run at a time: the browser profile is one Chrome's. A lock older
# than an hour is a run that died holding it. The lock covers a job, not
# a run (`wait` drops it between jobs), so a run also marks each profile
# it opens for its whole life, and stands down from a profile a sign-in
# holds (`guard`, xenia#23).
lock() {
  find "$STATE/lock" -maxdepth 0 -mmin +60 -exec rmdir {} \; 2>/dev/null
  mkdir "$STATE/lock" 2>/dev/null || { say "another run holds the lock; later"; KEEP_LOCK=1; exit 0; }
}

# Headless Claude Code in this folder, on the witness's plan, with the
# reader's prompt and only the tools named, on the model it names
# (xenia#24: Opus unless ONEIROI_READER_MODEL says otherwise). A run's output file is
# granted as Edit(path): Claude Code matches file permissions by Edit
# rules alone, and a Write(path) rule is refused with a warning, so the
# run could read but never write its answer (2026-11-04, Claude Code
# 2.1.316: four research questions lost a try each). Anything else is refused,
# since a headless run asks nobody.
model() {
  local prompt="$1" tools="$2" origins="${3:-$SCRAPE_ORIGINS}" profile="${4:-browser-profile}" turns="${5:-${ONEIROI_READER_TURNS:-80}}"
  browser_config "$origins" "$profile"
  (cd "$READER" && "${ONEIROI_CLAUDE:-claude}" -p "$(cat "$KIT/prompts/$prompt.md")" \
    --model "${ONEIROI_READER_MODEL:-opus}" \
    --mcp-config "$WORK/mcp.json" \
    --allowedTools "$tools" \
    --max-turns "$turns" \
    --output-format text)
}

# The routes and their profiles from Oneiroi (xenia#19): each profile's
# sites are the witness's allowlists, and a revoked one stands down.
# Against an Oneiroi without routes, the allowlists alone, every profile
# standing; reader.conf's for reading correspondence when neither answers.
sites() {
  local status
  SCRAPE_ORIGINS="${READER_ORIGINS:-$DEFAULT_ORIGINS}"
  RESEARCH_ORIGINS=""
  SUBSTACK_STANDS=1
  GMAIL_STANDS=1
  ROUTES_READ=""
  status="$(oneiroi_api GET "/v1/residents/$ONEIROI_RESIDENT/reader/routes" "" "$WORK/routes.json")"
  if [ "$status" = 200 ]; then
    ROUTES_READ=1
    SCRAPE_ORIGINS="$(jq -r '[.profiles[] | select(.key == "substack") | .sites[]] | join(";")' "$WORK/routes.json")"
    RESEARCH_ORIGINS="$(jq -r '[.profiles[] | select(.key == "research") | .sites[]] | join(";")' "$WORK/routes.json")"
    stands substack || SUBSTACK_STANDS=""
    stands gmail || GMAIL_STANDS=""
    return 0
  fi
  echo '{"routes": [], "profiles": []}' > "$WORK/routes.json"
  status="$(oneiroi_api GET "/v1/residents/$ONEIROI_RESIDENT/reader" "" "$OUT")"
  [ "$status" = 200 ] || return 0
  SCRAPE_ORIGINS="$(jq -r '.scrape | join(";")' "$OUT")"
  RESEARCH_ORIGINS="$(jq -r '.research | join(";")' "$OUT")"
}

# Whether a profile stands: listed and not revoked, or no registry at all.
stands() {
  jq -e --arg k "$1" '(.profiles | length) == 0 or any(.profiles[]; .key == $k and (.revoked | not))' \
    "$WORK/routes.json" > /dev/null 2>&1
}

wait_for_work() {
  local status fresh asked pieces
  status="$(oneiroi_api GET "/v1/residents/$ONEIROI_RESIDENT/waiting" "" "$OUT")"
  [ "$status" = 200 ] || { say "Oneiroi answered $status to what waits"; return 0; }
  touch "$STATE/given-up" "$STATE/research-given-up" "$STATE/fetch-given-up"
  # A reply recorded sent is never to send again (xenia#33): only its
  # report is owed, and a report alone starts no model run.
  recorded_replies > "$OUT.recorded" 2>/dev/null || echo '[]' > "$OUT.recorded"
  fresh="$(jq -r --rawfile gone "$STATE/given-up" --slurpfile r "$OUT.recorded" \
    '($gone | split("\n")) as $g | [.replies[] | select((.number | tostring) as $n | ($g | index([$n])) == null)
       | select(.number as $num | ($r[0] | index([$num])) == null)] | length' \
    "$OUT" 2>/dev/null)"
  rm -f "$OUT.recorded"
  # A question given up on is still taken up while it is open: its
  # failure is owed until it lands (xenia#32).
  asked="$(jq -r '(.research // []) | length' "$OUT" 2>/dev/null)"
  # Other jobs reuse OUT, so read the pieces before running any of them.
  pieces="$(jq -r '(.pieces // []) | length' "$OUT" 2>/dev/null)"
  if [ "${fresh:-0}" -gt 0 ] || reports_owed; then
    [ "${fresh:-0}" -gt 0 ] && say "$fresh approved repl$([ "$fresh" = 1 ] && echo y || echo ies) to send"
    send
    rmdir "$STATE/lock" 2>/dev/null
    hook wait-gap
  fi
  if [ "${asked:-0}" -gt 0 ]; then
    say "$asked research question(s) open"
    research
    rmdir "$STATE/lock" 2>/dev/null
    hook wait-gap
  fi
  if [ "${pieces:-0}" -gt 0 ]; then
    say "writing to draft or watch"
    publish
    rmdir "$STATE/lock" 2>/dev/null
    hook wait-gap
    status="$(oneiroi_api GET "/v1/residents/$ONEIROI_RESIDENT/waiting" "" "$OUT")"
  fi
  if [ "$(jq -r --rawfile gone "$STATE/fetch-given-up" \
      '($gone | split("\n")) as $g | [(.externals // [])[] | select((.number | tostring) as $n | ($g | index([$n])) == null)] | length' \
      "$OUT" 2>/dev/null || echo 0)" -gt 0 ]; then
    say "external sources to fetch"
    fetch
    rmdir "$STATE/lock" 2>/dev/null
    hook wait-gap
    status="$(oneiroi_api GET "/v1/residents/$ONEIROI_RESIDENT/waiting" "" "$OUT")"
  fi
  if [ "$(jq -r '(.digests // []) | length' "$OUT" 2>/dev/null || echo 0)" -gt 0 ]; then
    say "a digest is asked"
    digest
    rmdir "$STATE/lock" 2>/dev/null
    hook wait-gap
  fi
  if [ "$(jq -r '(.presence // []) | length' "$OUT" 2>/dev/null || echo 0)" -gt 0 ]; then
    say "presence interactions due"
    presence
    rmdir "$STATE/lock" 2>/dev/null
    hook wait-gap
  fi
  status="$(oneiroi_api GET "/v1/residents/$ONEIROI_RESIDENT/waiting" "" "$OUT")"
  touch "$STATE/route-given-up"
  if [ "$(jq -r '(.routes // []) | length' "$OUT" 2>/dev/null || echo 0)" -gt 0 ]; then
    say "a route of hers is asked"
    route
  fi
}

# Whether a reply's report is owed, or a run's report waits in work/ to
# be recorded.
reports_owed() {
  local f
  [ -e "$WORK/sent.json" ] && [ -e "$WORK/outbox.json" ] && return 0
  for f in "$SENT"/reply-*.owed; do [ -e "$f" ] && return 0; done
  return 1
}

# What the reader made, kept until Oneiroi takes it (xenia#32): a digest,
# a research question's notes and a route's reading are each saved in
# state/answers/ before they are first sent, as the exact request, and
# sent again, byte for byte, at each later wait, never compiled again
# while one is there. At most 2 model runs for one number (one counted
# as its answer is saved, or as it ends with nothing usable) and 6 sends,
# one a wait; a request that never left (curl could not resolve, connect
# or shake hands) is no send. After the 2nd empty run or the 6th send the
# reason is saved and the failure posted, and posted again each wait,
# with nothing else, until the number is no longer open. A 200 or a 204
# settles; the open list, read with a 200, decides what is finished.
ANSWER_SENDS="${ONEIROI_READER_ANSWER_SENDS:-6}"

# A call to Oneiroi the reader settles by: prints "<status> <curl's exit>",
# 000 for no answer. Apart from the hooks' shared `oneiroi_api`, which
# hides curl's exit; an answer waits up to 60 seconds, as a copy does.
reader_api() {
  local method="$1" path="$2" body="$3" out="$4" code rc
  local -a data=()
  [ -n "$body" ] && data=(--data-binary "@$body")
  code="$(printf 'header = "Authorization: Bearer %s"\n' "$ONEIROI_TOKEN" |
    curl -sS -K - -X "$method" --max-time "${ONEIROI_ANSWER_TIMEOUT:-60}" \
      -H 'Content-Type: application/json' -H 'Accept: application/json' \
      ${data[@]+"${data[@]}"} -o "$out" -w '%{http_code}' "$ONEIROI_URL$path" 2>/dev/null)"
  rc=$?
  echo "${code:-000} $rc"
}

# Whether curl's exit says the request never reached Oneiroi: the name
# lookup (5, 6), the connection (7) or the TLS handshake (35, 60) failed.
# A timeout (28) and everything else may have been acted on.
never_left() { case "$1" in 5 | 6 | 7 | 35 | 60) return 0 ;; *) return 1 ;; esac; }

accepted() { [ "$1" = 200 ] || [ "$1" = 204 ]; }

# Whether a folder of state/ takes a file: written, then moved into place.
writable() {
  local dir="$1" probe
  mkdir -p "$dir" 2>/dev/null || return 1
  probe="$dir/.probe.$$.$RANDOM"
  if ! { echo ok > "$probe.tmp" && mv -f "$probe.tmp" "$probe"; } 2> "$OUT.probe"; then
    say "writing to $dir failed: $(head -c 200 "$OUT.probe" 2>/dev/null)"
    rm -f "$probe.tmp" "$OUT.probe" 2>/dev/null
    return 1
  fi
  rm -f "$probe" "$OUT.probe"
}

# Writes `$2` (a file) to `$1` whole: a temporary file beside it, then a
# move into place. On any failure the temporary file goes and `$1` is
# as it was.
keep() {
  local dest="$1" from="$2" tmp
  tmp="$(dirname "$dest")/.$(basename "$dest").$$"
  hook keeping "$(basename "$dest")"
  { cp "$from" "$tmp" && mv -f "$tmp" "$dest"; } 2>/dev/null && return 0
  rm -f "$tmp" 2>/dev/null
  return 1
}

# A kind's words and places: digest, research, route.
label() { case "$1" in digest) echo "digest #$2" ;; research) echo "research #$2" ;; route) echo "route run #$2" ;; esac; }
answered_word() { case "$1" in digest) echo compiled ;; research) echo answered ;; route) echo landed ;; esac; }
answer_url() {
  case "$1" in
    digest) echo "/v1/residents/$ONEIROI_RESIDENT/digests/$2/answer" ;;
    research) echo "/v1/residents/$ONEIROI_RESIDENT/research/$2/answer" ;;
    route) echo "/v1/residents/$ONEIROI_RESIDENT/reader/routes/runs/$2/landed" ;;
  esac
}
failed_url() {
  case "$1" in
    digest) echo "/v1/residents/$ONEIROI_RESIDENT/digests/$2/failed" ;;
    research) echo "/v1/residents/$ONEIROI_RESIDENT/research/$2/failed" ;;
    route) echo "/v1/residents/$ONEIROI_RESIDENT/reader/routes/runs/$2/failed" ;;
  esac
}
# Where its file may be when Oneiroi kept it unrecorded; a route's
# folder is its kind's, which the reader does not know.
folder() { case "$1" in digest) echo "; its file may still be under feeds/digests/" ;; research) echo "; its file may still be under research/" ;; esac; }
tries_file() { echo "$STATE/$1-tries"; }
given_up_file() { case "$1" in route) echo "$STATE/route-given-up" ;; research) echo "$STATE/research-given-up" ;; digest) echo "$STATE/digest-given-up" ;; esac; }
# Today's words, for a number given up on before reasons were kept.
empty_reason() {
  case "$1" in
    digest) echo "the reader ran twice and wrote no digest" ;;
    research) echo "the reader ran twice and wrote no notes" ;;
    route) echo "the reader ran twice and wrote nothing" ;;
  esac
}
# What a run left in work/: its answer, and the input naming its number.
work_answer() { case "$1" in digest) echo "$WORK/digested.json" ;; research) echo "$WORK/found.json" ;; route) echo "$WORK/landed.json" ;; esac; }
work_input() { case "$1" in digest) echo "$WORK/digest.json" ;; research) echo "$WORK/research.json" ;; route) echo "$WORK/route.json" ;; esac; }

# Whether a run's answer is usable, and the request made of it.
# Usable is an answer of the right shape whose request can be built: an
# entry that is no object makes no request, so the answer counts as an
# empty run rather than a save that failed, and a leftover of it never
# holds a job. A route's request takes two fields of an object, which
# any object gives, so its shape check is enough.
usable() {
  case "$1" in
    digest) jq -e '(.summary | type == "string") and (.items | type == "array")' "$2" > /dev/null 2>&1 ;;
    research) jq -e '(.summary | type == "string") and (.sources | type == "array")' "$2" > /dev/null 2>&1 ;;
    route) jq -e '(.text | type == "string") and (.text != "")' "$2" > /dev/null 2>&1 ;;
  esac || return 1
  request_of "$1" "$2" > /dev/null 2>&1
}
request_of() {
  case "$1" in
    # When it was saved (seshat/sources#2): the file's "to" and its day,
    # so a send again writes the same file.
    digest)
      jq -c --arg at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
        '{summary, items: [.items[] | {source, title, link, notes}], compiled_at: $at}' "$2" ;;
    research) jq -c '{summary, sources: [.sources[] | {url, title, notes}]}' "$2" ;;
    route) jq -c '{title, text}' "$2" ;;
  esac
}

# Saves a run's answer for a number, the model run counted as it is:
# the request written whole into state/answers/, then the run's answer
# out of work/. A route's saved reading keeps its route's key. Fails,
# leaving work/ as it is, when state/ does not take it.
save_answer() {
  local kind="$1" n="$2" route_key="${3:-}"
  request_of "$kind" "$(work_answer "$kind")" > "$OUT.request" 2>/dev/null || { rm -f "$OUT.request"; return 1; }
  if [ -n "$route_key" ]; then
    printf '%s\n' "$route_key" > "$OUT.route"
    keep "$ANSWERS/$kind-$n.route" "$OUT.route" || { rm -f "$OUT.request" "$OUT.route"; return 1; }
    rm -f "$OUT.route"
  fi
  if ! keep "$ANSWERS/$kind-$n.json" "$OUT.request"; then
    rm -f "$OUT.request"
    return 1
  fi
  rm -f "$OUT.request"
  echo "$n" >> "$(tries_file "$kind")"
  # A run that wrote an answer, so a later reason never says none was.
  : > "$ANSWERS/$kind-$n.wrote" 2>/dev/null
  rm -f "$(work_answer "$kind")"
}

forget() { rm -f "$ANSWERS/$1-$2.json" "$ANSWERS/$1-$2.sends" "$ANSWERS/$1-$2.route" "$ANSWERS/$1-$2.failed" "$ANSWERS/$1-$2.posted" "$ANSWERS/$1-$2.wrote"; }

# A failure is owed while its reason is saved, or while the number is on
# the given-up list (an entry from before reasons were kept) and its
# failure has not been accepted.
failure_owed() {
  [ -e "$ANSWERS/$1-$2.failed" ] && return 0
  [ -e "$ANSWERS/$1-$2.posted" ] && return 1
  grep -qx "$2" "$(given_up_file "$1")" 2>/dev/null
}

# A number whose failure Oneiroi took: nothing more is owed for it.
failure_posted() { [ -e "$ANSWERS/$1-$2.posted" ] && [ ! -e "$ANSWERS/$1-$2.failed" ]; }

# Posts the failure owed: the saved reason, else today's words. Accepted,
# its reason goes and the number is marked posted; it stays given up.
post_failure() {
  local kind="$1" n="$2" got status rc
  if [ -e "$ANSWERS/$kind-$n.failed" ]; then
    cp "$ANSWERS/$kind-$n.failed" "$OUT.body"
  else
    jq -cn --arg reason "$(empty_reason "$kind")" '{reason: $reason}' > "$OUT.body"
  fi
  got="$(reader_api POST "$(failed_url "$kind" "$n")" "$OUT.body" "$OUT")"
  rm -f "$OUT.body"
  status="${got% *}"
  rc="${got#* }"
  if never_left "$rc"; then
    say "$(label "$kind" "$n") said failed, but the request never left (curl $rc); it is said again next time"
    return 0
  fi
  say "$(label "$kind" "$n") said failed; Oneiroi answered $status"
  if accepted "$status"; then
    : > "$ANSWERS/$kind-$n.posted" 2>/dev/null
    rm -f "$ANSWERS/$kind-$n.failed"
  fi
  return 0
}

# Gives up on a number: its reason saved, the number listed, its saved
# answer dropped, and the failure posted.
give_up() {
  local kind="$1" n="$2" reason="$3"
  # A route's failure keeps its route's key, as its reading does.
  if [ "$kind" = route ] && [ -n "${ROUTE_KEY:-}" ] && [ ! -e "$ANSWERS/route-$n.route" ]; then
    printf '%s\n' "$ROUTE_KEY" > "$OUT.route" && keep "$ANSWERS/route-$n.route" "$OUT.route"
    rm -f "$OUT.route"
  fi
  jq -cn --arg reason "$reason" '{reason: $reason}' > "$OUT.reason"
  keep "$ANSWERS/$kind-$n.failed" "$OUT.reason" || say "the reason for $(label "$kind" "$n") could not be kept in $ANSWERS; today's words go with it"
  rm -f "$OUT.reason"
  grep -qx "$n" "$(given_up_file "$kind")" 2>/dev/null || echo "$n" >> "$(given_up_file "$kind")"
  rm -f "$ANSWERS/$kind-$n.json" "$ANSWERS/$kind-$n.sends"
  post_failure "$kind" "$n"
}

# Sends a number's saved answer, exactly as saved.
send_answer() {
  local kind="$1" n="$2" got status rc sends
  got="$(reader_api POST "$(answer_url "$kind" "$n")" "$ANSWERS/$kind-$n.json" "$OUT")"
  status="${got% *}"
  rc="${got#* }"
  if never_left "$rc"; then
    say "$(label "$kind" "$n") $(answered_word "$kind"), but the request never left (curl $rc); it is sent again next time, no send counted"
    return 0
  fi
  if accepted "$status"; then
    say "$(label "$kind" "$n") $(answered_word "$kind"); Oneiroi answered $status"
    forget "$kind" "$n"
    return 0
  fi
  echo "$status" >> "$ANSWERS/$kind-$n.sends"
  sends="$(grep -c . "$ANSWERS/$kind-$n.sends" 2>/dev/null)"
  say "$(label "$kind" "$n") $(answered_word "$kind"); Oneiroi answered $status (send ${sends:-1} of $ANSWER_SENDS)"
  if [ "${sends:-1}" -ge "$ANSWER_SENDS" ]; then
    give_up "$kind" "$n" "the reader compiled it, but Oneiroi did not accept it in $ANSWER_SENDS sends (last answer: $status)$(folder "$kind")"
  fi
  return 0
}

# What a number owes before any model runs: its failure, else its saved
# answer. 0 when it was dealt with, 1 when it needs a run.
owed() {
  local kind="$1" n="$2" file="$ANSWERS/$1-$2.json"
  failure_posted "$kind" "$n" && return 0
  if failure_owed "$kind" "$n"; then
    post_failure "$kind" "$n"
    return 0
  fi
  if [ -e "$file" ]; then
    if jq -e . "$file" > /dev/null 2>&1; then
      send_answer "$kind" "$n"
      return 0
    fi
    say "the saved answer for $(label "$kind" "$n") is not whole; it is compiled again"
    rm -f "$file" "$ANSWERS/$kind-$n.sends"
  fi
  return 1
}

# The run's answer a killed run (or a save that failed) left in work/,
# saved for the number its input names when that number is still open,
# has nothing saved and was not given up on. 0 when nothing stands in
# the way, 1 when the save failed and the job stops for this wait.
recover() {
  local kind="$1" open="$2" n
  [ -e "$(work_answer "$kind")" ] && [ -e "$(work_input "$kind")" ] || return 0
  n="$(jq -r '.number // empty' "$(work_input "$kind")" 2>/dev/null)"
  [ -n "$n" ] || return 0
  printf '%s\n' "$open" | grep -qx "$n" || return 0
  [ -e "$ANSWERS/$kind-$n.json" ] && return 0
  failure_owed "$kind" "$n" && return 0
  failure_posted "$kind" "$n" && return 0
  usable "$kind" "$(work_answer "$kind")" || return 0
  if save_answer "$kind" "$n"; then
    say "$(label "$kind" "$n"): the answer a run left in work/ is saved, and sent with no model run"
    return 0
  fi
  say "$(label "$kind" "$n"): the answer a run left in work/ could not be saved in $ANSWERS; it waits there for next time"
  return 1
}

# Answers saved, and reasons owed, for numbers the open list no longer
# names: settled, so they go. Only after a 200 for that list.
settle_kind() {
  local kind="$1" open="$2" f n
  for f in "$ANSWERS/$kind"-*.json "$ANSWERS/$kind"-*.failed "$ANSWERS/$kind"-*.posted "$ANSWERS/$kind"-*.wrote; do
    [ -e "$f" ] || continue
    n="${f##*/$kind-}"
    n="${n%.*}"
    printf '%s\n' "$open" | grep -qx "$n" || forget "$kind" "$n"
  done
}

# Whether a number may have a model run: given up after its second
# counted run, or the run refused when state/ takes no answer. 0 when it
# was given up on and the job goes on, 1 when the job stops for this
# wait, 2 when the model is to run.
compile() {
  local kind="$1" n="$2" tries
  tries="$(tries_of "$n" "$(tries_file "$kind")")"
  if [ "$tries" -ge 2 ]; then
    give_up "$kind" "$n" "$(spent_reason "$kind" "$n")"
    return 0
  fi
  writable "$ANSWERS" ||
    { say "the reader can't write to $ANSWERS, so no model runs for $(label "$kind" "$n") and nothing is counted"; return 1; }
  return 2
}

# After the run: its answer saved and sent, or the empty run counted.
compiled() {
  local kind="$1" n="$2" route_key="${3:-}" tries
  if usable "$kind" "$(work_answer "$kind")"; then
    if save_answer "$kind" "$n" "$route_key"; then
      send_answer "$kind" "$n"
      return 0
    fi
    say "$(label "$kind" "$n"): the answer could not be saved in $ANSWERS; it waits in work/ and nothing is sent this time"
    return 1
  fi
  rm -f "$(work_answer "$kind")"
  echo "$n" >> "$(tries_file "$kind")"
  tries="$(tries_of "$n" "$(tries_file "$kind")")"
  say "$(label "$kind" "$n") $( [ "$kind" = route ] && echo "wrote nothing" || echo "not $(answered_word "$kind")") (try $tries of 2)"
  [ "$tries" -ge 2 ] && give_up "$kind" "$n" "$(spent_reason "$kind" "$n")"
  return 0
}

# The reason two runs are spent: none wrote an answer, or one did and
# what was saved of it was found cut short on disk.
spent_reason() {
  if [ -e "$ANSWERS/$1-$2.wrote" ]; then
    echo "the reader compiled it, but the answer it saved was found cut short on disk, and its two runs are spent$(folder "$1")"
  else
    empty_reason "$1"
  fi
}

# A new run's input, written whole after the old answer is gone, so an
# old answer never sits beside a new number. `$1` the kind, stdin the
# input.
fresh_input() {
  rm -f "$(work_answer "$1")"
  hook input-cleared "$1"
  cat > "$(work_input "$1").next" && mv -f "$(work_input "$1").next" "$(work_input "$1")"
  hook input-written "$1"
}

# Her own routes (xenia#19): each run asked, read through its route's
# profile and nothing else, read-only. The request is the route's text,
# handed as data; the sites and the browser are the profile's, from
# Oneiroi, never from the request; where the notes land is Oneiroi's.
# A reading is kept and sent as above (xenia#32), with its route's key:
# while its route cannot fire (which lists nothing) it is kept and not
# sent, and it goes only once that route reads ready without its number,
# or is gone from the list.
route() {
  local number key sites browser state rc
  lock
  sites
  touch "$STATE/route-given-up"
  mkdir -p "$ANSWERS" 2>/dev/null
  route_recover || return 0
  [ -n "$ROUTES_READ" ] && route_settle
  for number in $(jq -r '[.routes[] | select(.built_in | not) | select(.state == "ready") | .pending[]? | select(has("prompt")) | .number] | .[]' "$WORK/routes.json"); do
    owed route "$number" && continue
    key="$(jq -r --argjson n "$number" '[.routes[] | select(any(.pending[]?; .number? == $n)) | .key][0] // empty' "$WORK/routes.json")"
    ROUTE_KEY="$key"
    compile route "$number"
    rc=$?
    [ "$rc" -eq 0 ] && continue
    [ "$rc" -eq 1 ] && return 0
    sites="$(jq -r --argjson n "$number" '[.routes[].pending[]? | select(.number? == $n and has("prompt"))][0] | .sites | join(";")' "$WORK/routes.json")"
    browser="$(jq -r --argjson n "$number" '[.routes[].pending[]? | select(.number? == $n and has("prompt"))][0] | .browser // empty' "$WORK/routes.json")"
    # A run on a profile a sign-in holds waits for next time, no try
    # counted (xenia#23).
    [ -z "$browser" ] || guard "$(profile_key "$browser")" "$browser" || continue
    jq --argjson n "$number" --arg key "$key" '[.routes[].pending[]? | select(.number? == $n and has("prompt"))][0]
      | {number, route: $key, request: .prompt, sites}' "$WORK/routes.json" | fresh_input route
    if [ -n "$browser" ] && [ -n "$sites" ]; then
      model route "Read(/work/route.json),Edit(/work/landed.json),$(browser read)" "$sites" "$browser" ||
        say "route run #$number ended badly"
    else
      say "route run #$number: its profile has no browser and sites to read through"
    fi
    compiled route "$number" "$key" || return 0
  done
}

# A route's reading a killed run left: saved with its route's key when
# that route lists the number and nothing is saved for it, or kept when
# the route cannot fire, since then nothing is listed. Fails when the
# save failed.
route_recover() {
  local n key state
  [ -e "$WORK/landed.json" ] && [ -e "$WORK/route.json" ] || return 0
  n="$(jq -r '.number // empty' "$WORK/route.json" 2>/dev/null)"
  key="$(jq -r '.route // empty' "$WORK/route.json" 2>/dev/null)"
  [ -n "$n" ] && [ -n "$key" ] || return 0
  [ -e "$ANSWERS/route-$n.json" ] && return 0
  failure_owed route "$n" && return 0
  failure_posted route "$n" && return 0
  usable route "$WORK/landed.json" || return 0
  state="$(jq -r --arg k "$key" '[.routes[] | select(.key == $k) | .state][0] // empty' "$WORK/routes.json")"
  if [ "$state" = ready ]; then
    jq -e --arg k "$key" --argjson n "$n" 'any(.routes[]; .key == $k and any(.pending[]?; .number? == $n))' \
      "$WORK/routes.json" > /dev/null 2>&1 || return 0
  elif [ -z "$state" ]; then
    return 0
  fi
  if save_answer route "$n" "$key"; then
    say "route run #$n: the reading a run left in work/ is saved, and sent with no model run"
    return 0
  fi
  say "route run #$n: the reading a run left in work/ could not be saved in $ANSWERS; it waits there for next time"
  return 1
}

# Saved readings and reasons whose route reads ready without their
# number, or is gone: settled. One whose route cannot fire is kept.
route_settle() {
  local f n key state
  for f in "$ANSWERS"/route-*.route; do
    [ -e "$f" ] || continue
    n="${f##*/route-}"
    n="${n%.route}"
    key="$(cat "$f" 2>/dev/null)"
    state="$(jq -r --arg k "$key" '[.routes[] | select(.key == $k) | .state][0] // empty' "$WORK/routes.json")"
    case "$state" in
      "") forget route "$n" ;;
      ready)
        jq -e --arg k "$key" --argjson n "$n" 'any(.routes[]; .key == $k and any(.pending[]?; .number? == $n))' \
          "$WORK/routes.json" > /dev/null 2>&1 || forget route "$n"
        ;;
    esac
  done
}

# The digest (seshat#40): asked, never on a clock. What reached her
# mailbox since the instant Oneiroi gives (newsletters, Substack's posts
# and notes, what she subscribes to), read through the Gmail connector
# and, for a post's page, the correspondence allowlist; a summary and an
# item per piece, in the reader's words. Kept and sent as above
# (xenia#32): a saved one is sent with no browser, before the sign-in
# guard.
digest() {
  local number since status open rc
  lock
  status="$(oneiroi_api GET "/v1/residents/$ONEIROI_RESIDENT/digests" "" "$OUT")"
  [ "$status" = 200 ] || { say "Oneiroi answered $status to the digests"; return 0; }
  mkdir -p "$ANSWERS" 2>/dev/null
  cp "$OUT" "$WORK/open-digests.json"
  open="$(jq -r '.[].number' "$WORK/open-digests.json")"
  settle_kind digest "$open"
  recover digest "$open" || return 0
  number="$(jq -r '.[0].number // empty' "$WORK/open-digests.json")"
  [ -n "$number" ] || return 0
  owed digest "$number" && return 0
  compile digest "$number"
  rc=$?
  [ "$rc" -eq 2 ] || return 0
  guard substack browser-profile || return 0
  [ -n "$GMAIL_STANDS" ] || { say "the Gmail profile is revoked; the digest waits"; return 0; }
  since="$(jq -r '.[0].since' "$WORK/open-digests.json")"
  jq -n --argjson n "$number" --arg since "$since" --arg email "${EMAIL_ACCOUNT:-}" --arg substack "${SUBSTACK_ACCOUNT:-}" \
    '{number: $n, since: $since, email_account: $email, substack_account: $substack}' | fresh_input digest

  model digest "Read(/work/digest.json),Edit(/work/digested.json),$(browser read),mcp__claude_ai_Gmail__search_threads,mcp__claude_ai_Gmail__get_thread" \
    "$SCRAPE_ORIGINS" browser-profile "${ONEIROI_READER_DIGEST_TURNS:-150}" ||
    say "the digest run ended badly"
  compiled digest "$number" || return 0
}

# Research (seshat#38): each open question in turn, in its own profile
# signed in nowhere, held to the research allowlist. An answer is the
# notes it wrote, kept and sent as above (xenia#32); a saved one, or a
# failure owed, needs no browser and no allowlist.
research() {
  local number status open rc runs=yes
  lock
  status="$(oneiroi_api GET "/v1/residents/$ONEIROI_RESIDENT/research" "" "$OUT")"
  [ "$status" = 200 ] || { say "Oneiroi answered $status to the research"; return 0; }
  touch "$STATE/research-given-up"
  mkdir -p "$ANSWERS" 2>/dev/null
  cp "$OUT" "$WORK/open-research.json"
  open="$(jq -r '.[].number' "$WORK/open-research.json")"
  settle_kind research "$open"
  recover research "$open" || return 0
  for number in $open; do
    owed research "$number" && continue
    [ -n "$runs" ] || continue
    compile research "$number"
    rc=$?
    [ "$rc" -eq 0 ] && continue
    [ "$rc" -eq 1 ] && return 0
    # A run needs its profile and its allowlist; a send did not.
    guard research research-profile || { runs=""; continue; }
    [ -n "$RESEARCH_ORIGINS" ] || { say "no research allowlist; the witness sets it on Connections"; runs=""; continue; }
    jq --argjson n "$number" --arg sites "$RESEARCH_ORIGINS" \
      '[.[] | select(.number == $n)][0] | {number, question, urls, sites: ($sites | split(";"))}' \
      "$WORK/open-research.json" | fresh_input research

    model research "Read(/work/research.json),Edit(/work/found.json),$(browser write)" \
      "$RESEARCH_ORIGINS" research-profile "${ONEIROI_READER_RESEARCH_TURNS:-200}" ||
      say "the research run ended badly"
    compiled research "$number" || return 0
  done
}

# External sources (seshat#46): each source either party asked a copy of,
# fetched by plain code with no model and no browser, so nothing on a
# page can instruct anything. A web page is fetched signed in nowhere
# (a paywall gives what a visitor sees) and converted to markdown by
# lib/html2md.py, a PDF page by page by lib/pdf2md.py (its text layer,
# else OCR on this machine, seshat#77); a GitHub document is read raw at the commit its ref
# names now, which the copy records. Commissioning names the exact URL,
# so the research allowlist is not consulted: no browser goes anywhere.
# A source that cannot be fetched is tried twice, then said failed.
# Scanned PDFs run large; thirty megabytes holds a long papers scan.
FETCH_BYTES="${ONEIROI_READER_FETCH_BYTES:-30000000}"

fetch() {
  local status number kind url ref key tries reason
  lock
  status="$(oneiroi_api GET "/v1/residents/$ONEIROI_RESIDENT/externals" "" "$OUT")"
  [ "$status" = 200 ] || { say "Oneiroi answered $status to the external sources"; return 0; }
  touch "$STATE/fetch-given-up"
  cp "$OUT" "$WORK/externals.json"
  for number in $(jq -r '.[].number' "$WORK/externals.json"); do
    grep -qx "$number" "$STATE/fetch-given-up" && continue
    kind="$(jq -r --argjson n "$number" '.[] | select(.number == $n) | .kind' "$WORK/externals.json")"
    url="$(jq -r --argjson n "$number" '.[] | select(.number == $n) | .url' "$WORK/externals.json")"
    ref="$(jq -r --argjson n "$number" '.[] | select(.number == $n) | .ref // "HEAD"' "$WORK/externals.json")"
    key="$(jq -r --argjson n "$number" '.[] | select(.number == $n) | .key' "$WORK/externals.json")"
    rm -f "$WORK/copy.json"
    reason=""
    if [ "$kind" = doc ]; then
      reason="$(fetch_doc "$key" "$ref")"
    else
      reason="$(fetch_web "$url")"
    fi
    if [ -z "$reason" ] && [ -s "$WORK/copy.json" ]; then
      status="$(ONEIROI_TIMEOUT=60 oneiroi_api POST "/v1/residents/$ONEIROI_RESIDENT/externals/$number/fetched" "$WORK/copy.json" "$OUT")"
      say "external #$number fetched; Oneiroi answered $status"
      [ "$status" = 200 ] && continue
      reason="Oneiroi refused the copy ($status): $(jq -r '.error.message // .error // empty' "$OUT" 2>/dev/null | head -c 300)"
    fi
    tries="$(( $(tries_of "$number" "$STATE/fetch-tries") + 1 ))"
    echo "$number" >> "$STATE/fetch-tries"
    say "external #$number not fetched (try $tries of 2): $reason"
    if [ "$tries" -ge 2 ]; then
      echo "$number" >> "$STATE/fetch-given-up"
      jq -n --arg reason "$reason" '{reason: $reason}' > "$OUT.body"
      status="$(oneiroi_api POST "/v1/residents/$ONEIROI_RESIDENT/externals/$number/failed" "$OUT.body" "$OUT")"
      rm -f "$OUT.body"
      say "external #$number said failed; Oneiroi answered $status"
    fi
  done
}

# A page: fetched as a visitor, converted to markdown. Echoes a reason
# when it could not, and writes work/copy.json when it could.
fetch_web() {
  local url="$1" code type
  code="$(curl -sSL --max-time 60 --max-filesize "$FETCH_BYTES" -A "Mozilla/5.0 (Oneiroi reader)" \
    -o "$WORK/page.raw" -w '%{http_code} %{content_type}' "$url" 2>/dev/null)" || { echo "the page did not answer, or is past $FETCH_BYTES bytes"; return 0; }
  type="${code#* }"
  code="${code%% *}"
  [ "$code" = 200 ] || { echo "the page answered $code"; return 0; }
  # A PDF by its type, or by its first bytes when a server calls it a stream.
  if [ "${type#application/pdf}" != "$type" ] || [ "$(head -c 4 "$WORK/page.raw")" = "%PDF" ]; then
    command -v pdftotext > /dev/null ||
      { echo "a PDF, and poppler is not installed here (brew install poppler tesseract ocrmypdf)"; return 0; }
    python3 -I "$KIT/lib/pdf2md.py" "$WORK/page.raw" > "$WORK/page.json" 2>/dev/null ||
      { echo "the PDF could not be read"; return 0; }
    jq --arg url "$url" '{title: (if .title == "" then $url else .title end), text}' "$WORK/page.json" > "$WORK/copy.json"
    [ "$(jq -r '.text | length' "$WORK/copy.json")" -gt 0 ] || { rm -f "$WORK/copy.json"; echo "the PDF had no words to keep"; }
    return 0
  fi
  case "$type" in
    text/html*|application/xhtml*)
      python3 -I "$KIT/lib/html2md.py" "$WORK/page.raw" > "$WORK/page.json" 2>/dev/null ||
        { echo "the page could not be read as HTML"; return 0; }
      jq '{title, text}' "$WORK/page.json" > "$WORK/copy.json" ;;
    text/*|application/json*|application/xml*)
      jq -n --rawfile text "$WORK/page.raw" --arg title "$url" '{title: $title, text: $text}' > "$WORK/copy.json" ;;
    *)
      echo "the page is not text ($type)"; return 0 ;;
  esac
  [ "$(jq -r '.text | length' "$WORK/copy.json")" -gt 0 ] || { rm -f "$WORK/copy.json"; echo "the page had no words to keep"; }
}

# A GitHub document: the commit its ref names now, then the file raw at
# that commit, so the copy and its commit agree.
fetch_doc() {
  local key="$1" ref="$2" owner repo path sha code
  owner="$(echo "$key" | cut -d/ -f2)"
  repo="$(echo "$key" | cut -d/ -f3)"
  path="$(echo "$key" | cut -d/ -f4-)"
  if echo "$ref" | grep -Eq '^[0-9a-f]{40}$'; then
    sha="$ref"
  else
    sha="$(git ls-remote "https://github.com/$owner/$repo" "$ref" 2>/dev/null | head -n 1 | cut -f1)"
    [ -n "$sha" ] || sha="$(git ls-remote "https://github.com/$owner/$repo" "refs/heads/$ref" "refs/tags/$ref" 2>/dev/null | head -n 1 | cut -f1)"
  fi
  [ -n "$sha" ] || { echo "github.com/$owner/$repo has no ref $ref the reader can see (a private repository is not reachable)"; return 0; }
  code="$(curl -sSL --max-time 60 --max-filesize "$FETCH_BYTES" -o "$WORK/page.raw" -w '%{http_code}' \
    "https://raw.githubusercontent.com/$owner/$repo/$sha/$path" 2>/dev/null)" || { echo "the file did not answer, or is past $FETCH_BYTES bytes"; return 0; }
  [ "$code" = 200 ] || { echo "the file answered $code at $sha"; return 0; }
  jq -n --rawfile text "$WORK/page.raw" --arg path "$path" --arg sha "$sha" \
    '{title: ([$text | split("\n")[] | select(startswith("# ")) | ltrimstr("# ")][0] // $path), text: $text, commit: $sha}' > "$WORK/copy.json" 2>/dev/null ||
    { echo "the file is not text"; return 0; }
}

# Replies (xenia#33): a reply the run reported sent is recorded in
# state/sent/ before any report is posted, and from then on is never
# given to the model again; its report is posted each wait until a 200
# or a 204, or until the approved list, read with a 200, no longer names
# it. A reply is its number, which Oneiroi never gives twice.
send() {
  local status number tries got rc
  lock
  status="$(oneiroi_api GET "/v1/residents/$ONEIROI_RESIDENT/replies" "" "$OUT")"
  [ "$status" = 200 ] || { say "Oneiroi answered $status to the replies"; return 0; }
  cp "$OUT" "$WORK/approved.json"
  touch "$STATE/given-up"
  mkdir -p "$SENT" 2>/dev/null
  # A run killed before its record, or one whose record failed: recorded
  # first, against the outbox beside it; until then nothing is reported
  # and no run starts.
  if [ -e "$WORK/sent.json" ] && [ -e "$WORK/outbox.json" ]; then
    record_sent ||
      { say "the replies a run reported sent could not be recorded in $SENT; nothing is reported or sent until they are"; return 0; }
  fi
  report_sent
  # Only what a standing sink serves (xenia#19): a reply whose route's
  # profile is revoked waits, as one not yet approved does.
  # Against an Oneiroi without routes (`registry` false), every approved one.
  jq '{registry: ((.routes // []) | length > 0),
       served: [(.routes // [])[] | select(.direction == "sink" and .state == "ready" and .runner == "send") | .pending[].number]}' \
    "$WORK/routes.json" > "$WORK/servable.json" 2>/dev/null || echo '{"registry": false, "served": []}' > "$WORK/servable.json"
  recorded_replies > "$WORK/recorded.json"
  jq --rawfile gone "$STATE/given-up" --slurpfile s "$WORK/servable.json" --slurpfile r "$WORK/recorded.json" \
    '($gone | split("\n")) as $g
     | [.[] | select((.number | tostring) as $n | ($g | index([$n])) == null)
            | select(.number as $num | ($r[0] | index([$num])) == null)
            | select(.number as $num | ($s[0].registry | not) or ($s[0].served | index([$num])) != null)
            | {number, platform, account, thread, to, in_reply_to, text}]' \
    "$WORK/approved.json" > "$OUT.outbox" || { rm -f "$OUT.outbox"; return 0; }
  [ "$(jq length "$OUT.outbox")" -gt 0 ] || { rm -f "$OUT.outbox"; return 0; }
  guard substack browser-profile || { rm -f "$OUT.outbox"; return 0; }
  writable "$SENT" ||
    { rm -f "$OUT.outbox"; say "the reader can't write its record of sent replies in $SENT, so nothing is sent"; return 0; }
  rm -f "$WORK/sent.json"
  mv -f "$OUT.outbox" "$WORK/outbox.json"

  model send "Read(/work/outbox.json),Edit(/work/sent.json),$(browser write)$([ -n "$GMAIL_STANDS" ] && echo ,mcp__claude_ai_Gmail__reply)" ||
    say "the send run ended badly"

  hook sent-run send
  [ -e "$WORK/sent.json" ] || echo '[]' > "$WORK/sent.json"
  record_sent ||
    { say "the replies the run reported sent could not be recorded in $SENT; nothing is reported or sent until they are"; return 0; }
  report_sent

  # One the run did not report is tried again later, up to ATTEMPTS times.
  for number in $(jq -r '.[].number' "$WORK/outbox.json"); do
    [ -e "$SENT/reply-$number.json" ] && continue
    tries="$(( $(tries_of "$number" "$STATE/tries") + 1 ))"
    echo "$number" >> "$STATE/tries"
    say "reply #$number not sent (try $tries of $ATTEMPTS)"
    [ "$tries" -lt "$ATTEMPTS" ] || { echo "$number" >> "$STATE/given-up"; say "reply #$number left for the witness"; }
  done
}

# The numbers recorded sent, as a JSON array.
recorded_replies() {
  local f n
  for f in "$SENT"/reply-*.json; do
    [ -e "$f" ] || continue
    n="${f##*/reply-}"
    echo "${n%.json}"
  done | jq -R 'tonumber? // empty' | jq -s .
}

# Every reply in work/sent.json that work/outbox.json gave the run,
# recorded whole with its address and its report owed, all before any
# report; an entry that is no object is passed over, never the list. Fails at the first it cannot write, leaving work/ as it is.
record_sent() {
  local number url
  for number in $(jq -r '.[].number' "$WORK/outbox.json" 2>/dev/null); do
    jq -e --argjson n "$number" 'any(.[]? | objects; .number == $n)' "$WORK/sent.json" > /dev/null 2>&1 || continue
    [ -e "$SENT/reply-$number.json" ] && continue
    url="$(jq -r --argjson n "$number" '[.[]? | objects | select(.number == $n)][0].url // empty' "$WORK/sent.json" 2>/dev/null)"
    jq -n --arg url "$url" 'if $url == "" then {} else {url: $url} end' > "$OUT.record"
    : > "$OUT.owed"
    keep "$SENT/reply-$number.owed" "$OUT.owed" && keep "$SENT/reply-$number.json" "$OUT.record" ||
      { rm -f "$OUT.record" "$OUT.owed" "$SENT/reply-$number.owed"; return 1; }
    rm -f "$OUT.record" "$OUT.owed"
  done
  rm -f "$WORK/sent.json"
  return 0
}

# Each report owed, posted: no count, no model, no browser. A 422 to a
# report that carries an address sends the next without it.
report_sent() {
  local f number got status rc
  for f in "$SENT"/reply-*.owed; do
    [ -e "$f" ] || continue
    number="${f##*/reply-}"
    number="${number%.owed}"
    if ! jq -e --argjson n "$number" 'any(.[]; .number == $n)' "$WORK/approved.json" > /dev/null 2>&1; then
      rm -f "$f"
      continue
    fi
    got="$(reader_api POST "/v1/residents/$ONEIROI_RESIDENT/replies/$number/sent" "$SENT/reply-$number.json" "$OUT")"
    status="${got% *}"
    rc="${got#* }"
    if never_left "$rc"; then
      say "reply #$number sent, but its report never left (curl $rc); it is reported again next time"
      continue
    fi
    say "reply #$number sent; Oneiroi answered $status"
    hook reported "reply-$number"
    if accepted "$status"; then
      rm -f "$f"
    elif [ "$status" = 422 ] && jq -e 'has("url")' "$SENT/reply-$number.json" > /dev/null 2>&1; then
      echo '{}' > "$OUT.record"
      keep "$SENT/reply-$number.json" "$OUT.record" && say "reply #$number: its address was refused, so its next report goes without one"
      rm -f "$OUT.record"
    fi
  done
}

# Presence (xenia#26, #27): the likes, comments and restacks the witness
# approved, each once its jittered release has come and its day's
# delivery is open, sent from his own signed-in profile by
# lib/presence_send.cjs, from the origin that owns each, exactly as
# Oneiroi handed it: no model touches the words. Each is claimed before
# it posts, with an attempt token, and only what this run claimed is
# sent; each is settled after with that token. The sender says whether a
# failure reached Substack: posted: no only when nothing left or Substack
# plainly refused it (a 4xx it names), posted: unknown for anything else
# (a 5xx, a timeout, no answer), and anything but its plain "no" is
# unknown here. Nothing is tried again
# here: a retry is the witness's, and a claim this run never settles
# goes uncertain for him to check.
presence() {
  local status number reason url token posted
  lock
  guard substack browser-profile || return 0
  status="$(oneiroi_api GET "/v1/residents/$ONEIROI_RESIDENT/reader/presence" "" "$WORK/presence.json")"
  [ "$status" = 200 ] || { say "Oneiroi answered $status to presence"; return 0; }
  [ "$(jq length "$WORK/presence.json")" -gt 0 ] || return 0
  [ -d "$READER/node/node_modules/playwright-core" ] ||
    { say "presence needs playwright-core: run install.sh again"; return 0; }

  echo '[]' > "$WORK/presence-claimed.json"
  for number in $(jq -r '.[].number' "$WORK/presence.json"); do
    token="$(od -An -N16 -tx1 /dev/urandom | tr -d ' \n')"
    jq -n --arg t "$token" '{token: $t}' > "$OUT.body"
    status="$(oneiroi_api POST "/v1/residents/$ONEIROI_RESIDENT/reader/presence/$number/claim" "$OUT.body" "$OUT")"
    rm -f "$OUT.body"
    if [ "$status" = 204 ] || [ "$status" = 200 ]; then
      jq --argjson n "$number" --arg t "$token" '. + [{number: $n, token: $t}]' \
        "$WORK/presence-claimed.json" > "$WORK/presence-claimed.next" &&
        mv "$WORK/presence-claimed.next" "$WORK/presence-claimed.json"
    else
      say "interaction #$number not claimed; Oneiroi answered $status"
    fi
  done
  jq --slurpfile c "$WORK/presence-claimed.json" \
    '[.[] | select(.number as $n | $c[0] | any(.number == $n))]' \
    "$WORK/presence.json" > "$WORK/presence-send.json"
  [ "$(jq length "$WORK/presence-send.json")" -gt 0 ] || return 0
  node "$KIT/lib/presence_send.cjs" "$WORK/presence-send.json" "$READER/browser-profile" > "$WORK/presence-sent.json" ||
    { say "the presence send ended badly: its claims go to the witness to settle"; return 0; }

  for number in $(jq -r '.[].number' "$WORK/presence-sent.json"); do
    token="$(jq -r --argjson n "$number" '[.[] | select(.number == $n)][0].token' "$WORK/presence-claimed.json")"
    if jq -e --argjson n "$number" 'any(.[]; .number == $n and .ok)' "$WORK/presence-sent.json" > /dev/null; then
      url="$(jq -r --argjson n "$number" '[.[] | select(.number == $n)][0].url // empty' "$WORK/presence-sent.json")"
      jq -n --arg url "$url" --arg t "$token" 'if $url == "" then {token: $t} else {url: $url, token: $t} end' > "$OUT.body"
      status="$(oneiroi_api POST "/v1/residents/$ONEIROI_RESIDENT/reader/presence/$number/sent" "$OUT.body" "$OUT")"
      say "interaction #$number sent; Oneiroi answered $status"
    else
      reason="$(jq -r --argjson n "$number" '[.[] | select(.number == $n)][0].reason // "not sent"' "$WORK/presence-sent.json")"
      # Only the sender's plain "no" means nothing reached Substack (xenia#27).
      if jq -e --argjson n "$number" 'any(.[]; .number == $n and .posted == "no")' "$WORK/presence-sent.json" > /dev/null; then
        posted=no
      else
        posted=unknown
      fi
      jq -n --arg r "$reason" --arg p "$posted" --arg t "$token" '{reason: $r, posted: $p, token: $t}' > "$OUT.body"
      status="$(oneiroi_api POST "/v1/residents/$ONEIROI_RESIDENT/reader/presence/$number/failed" "$OUT.body" "$OUT")"
      say "interaction #$number failed ($reason, posted: $posted); Oneiroi answered $status"
    fi
    rm -f "$OUT.body"
  done
}

# One approval per model run, at most three tries (seshat/library#12). The lock
# covers reports and the public check too. Only drafting needs Chrome.
publish() {
  local status pub
  [ -n "${SUBSTACK_PUBLICATION:-}" ] ||
    { say "no SUBSTACK_PUBLICATION in reader.conf; the approved writing waits"; return 0; }
  lock
  status="$(oneiroi_api GET "/v1/residents/$ONEIROI_RESIDENT/reader/pieces" "" "$OUT")"
  [ "$status" = 200 ] || { say "Oneiroi answered $status to the pieces"; return 0; }
  pub="${SUBSTACK_PUBLICATION%/}"
  jq '{to_draft: [(.to_draft // [])[] | . + {decided_at: (.decided_at // "")}], to_watch: (.to_watch // [])}' \
    "$OUT" > "$WORK/listed.json" || return 0
  draft_pieces "$pub"
  watch_pieces "$pub" "${1:-scheduled}"
}

draft_pieces() {
  local pub="$1" piece path decided name tries count
  mkdir -p "$DRAFTED" "$TRIES" 2>/dev/null
  # Recover a killed run against its own input before checking the limit.
  if [ -e "$WORK/drafted.json" ] && [ -e "$WORK/pieces.json" ]; then
    record_drafted "$pub" ||
      { say "the drafts a run made could not be recorded in $DRAFTED; nothing is reported or drafted until they are"; return 0; }
  fi
  # Settle all outstanding reports even when the browser is unavailable.
  : > "$WORK/pending.jsonl" || return 0
  while IFS= read -r piece; do
    path="$(jq -r .path <<<"$piece")"
    decided="$(jq -r .decided_at <<<"$piece")"
    name="$(record_name "$path" "$decided")"
    tries="$TRIES/$name.json"
    if [ -f "$DRAFTED/$name.json" ]; then
      report_piece drafted "$DRAFTED/$name.json"
      continue
    fi
    count=0
    if [ -e "$tries" ]; then
      count="$(jq -er '.count | numbers' "$tries")" ||
        { say "$path: cannot read draft count in $tries"; continue; }
    fi
    if [ "$count" -ge 3 ]; then
      report_piece failed "$tries"
    else
      jq -c --arg name "$name" --argjson count "$count" '{piece: ., name: $name, count: ($count+1)}' <<<"$piece" >> "$WORK/pending.jsonl"
    fi
  done < <(jq -c '.to_draft[]' "$WORK/listed.json")

  [ -s "$WORK/pending.jsonl" ] || return 0
  writable "$DRAFTED" || { say "the reader can't write its record of drafts in $STATE, so nothing is drafted"; return 0; }
  while IFS= read -r piece <&3; do
    guard substack browser-profile || return 0
    draft_one "$pub" "$piece" || return 0
  done 3< "$WORK/pending.jsonl"
}

draft_one() {
  local pub="$1" item="$2" name tries path reason rc=0
  name="$(jq -r .name <<<"$item")"
  path="$(jq -r .piece.path <<<"$item")"
  tries="$TRIES/$name.json"
  rm -f "$WORK/undrafted.json" "$WORK/drafted.json" || return 1
  jq --arg pub "$pub" '{publication: $pub, to_draft: [.piece]}' <<<"$item" > "$WORK/pieces.json" || return 1
  # This is also the last reason if the reader dies during the run.
  if ! jq '{count, path: .piece.path, decided_at: .piece.decided_at, reason: "the run was cut off"}' <<<"$item" > "$OUT.try" ||
     ! keep "$tries" "$OUT.try"; then
    say "$path: cannot write draft count in $TRIES; skipping this try"
    rm -f "$OUT.try"
    return 0
  fi
  rm -f "$OUT.try"
  model publish "Read(/work/pieces.json),Edit(/work/drafted.json),Edit(/work/undrafted.json),$(browser write)" 3<&- || rc=$?
  [ "$rc" -eq 0 ] || say "the publish run ended badly (exit $rc)"
  hook publish-run publish
  if [ -e "$WORK/drafted.json" ]; then
    record_drafted "$pub" ||
      { say "the drafts the run made could not be recorded in $DRAFTED; nothing is reported or drafted until they are"; return 1; }
  fi
  if [ -f "$DRAFTED/$name.json" ]; then
    report_piece drafted "$DRAFTED/$name.json"
  elif [ "$(jq .count "$tries")" = 3 ]; then
    # A signal killed the model but spared this script. The count
    # already carries the cut-off reason for the next wait.
    [ "$rc" -lt 128 ] || return 0
    reason="$(jq -es --arg path "$path" '
      select(length == 1) | .[0] | objects | select(keys == ["path","reason"] and .path == $path)
      | .reason | strings | select(test("\\S")) | .[:300]' "$WORK/undrafted.json" 2>/dev/null)" ||
      reason="\"the run ended without a draft and didn't say why\""
    if jq --argjson reason "$reason" '.reason = $reason' "$tries" > "$OUT.try" && keep "$tries" "$OUT.try"; then
      report_piece failed "$tries"
    else
      say "$path: cannot save the last draft reason"
    fi
    rm -f "$OUT.try"
  fi
  return 0
}

# Both reports are tied to the listed approval (seshat/library#11, seshat/library#12).
report_piece() {
  local kind="$1" f="$2" got status
  [ ! -e "${f%.json}.reported" ] || return 0
  jq 'del(.count) | if .decided_at == "" then del(.decided_at) else . end' "$f" > "$OUT.body" || return 1
  got="$(reader_api POST "/v1/residents/$ONEIROI_RESIDENT/reader/pieces/$kind" "$OUT.body" "$OUT")"
  rm -f "$OUT.body"
  status="${got% *}"
  say "$(jq -r .path "$f") $kind; Oneiroi answered $status"
  if accepted "$status"; then : > "${f%.json}.reported"; fi
}

# One public request per hour, including unsuccessful looks. A refused
# report is rediscovered on the next look while the post is still listed.
watch_pieces() {
  local pub="$1" mode="$2" now last status rc match got
  jq -e '.to_watch | length > 0' "$WORK/listed.json" >/dev/null || return 0
  now="$(date +%s)"
  last="$(cat "$STATE/last-look" 2>/dev/null || echo 0)"
  if [ "$mode" != manual ] && [[ "$last" =~ ^[0-9]+$ ]] && (( now - last < 3600 )); then return 0; fi
  echo "$now" > "$STATE/last-look" || { say "cannot record the last Substack look"; return 0; }
  # Disable curlrc too: no cookies, credentials or redirects.
  status="$(curl -q -sS --proto '=https' --max-time 30 -o "$OUT" -w '%{http_code}' \
    "$pub/api/v1/archive?sort=new&limit=20" < /dev/null)"
  rc=$?
  if [ "$rc" != 0 ] || [ "$status" != 200 ]; then
    say "Substack archive: ${status:-no answer} (curl $rc)"
    return 0
  fi
  jq -es 'length == 1' "$OUT" >/dev/null 2>&1 ||
    { say "Substack archive: invalid JSON (possibly HTML)"; return 0; }
  jq -e '.posts | type == "array"' "$OUT" >/dev/null 2>&1 ||
    { say "Substack archive: JSON without a posts list"; return 0; }
  while IFS= read -r match; do
    if ! jq -e '.url | strings | test("^https://[^/[:space:]]+[^[:space:]]*$")' <<<"$match" >/dev/null; then
      say "$(jq -r .path <<<"$match"): no HTTPS canonical_url from Substack"
      continue
    fi
    echo "$match" > "$OUT.body"
    got="$(reader_api POST "/v1/residents/$ONEIROI_RESIDENT/reader/pieces/published" "$OUT.body" "$OUT")"
    rm -f "$OUT.body"
    say "$(jq -r .path <<<"$match") published; Oneiroi answered ${got% *}"
  done < <(published_matches)
}

published_matches() {
  # Both services give UTC instants. Compare fractions separately since
  # jq's fromdateiso8601 only accepts whole seconds.
  jq -c --slurpfile listed "$WORK/listed.json" '
    def instant:
      strings | capture("^(?<base>.*T[0-9:]+)(?<frac>\\.[0-9]+)?Z$")
      | [( (.base + "Z") | fromdateiso8601 ), (("0" + (.frac // "")) | tonumber)];
    [.posts[] | objects] as $posts
    | $listed[0].to_watch[] | objects as $piece
    | ([.draft_url | strings | capture("/(?<id>[0-9]+)/?([?#].*)?$").id][0]) as $id
    | if $id then [$posts[] | select((.id | tostring) == $id)]
      else [ $posts[] | select(.title != null and .title == $piece.title)
             | select(try ((.post_date | instant) > ($piece.decided_at | instant)) catch false) ]
      end
    | select(length == 1) | {path: $piece.path, url: .[0].canonical_url}
  ' "$OUT"
}

# A record's name: a digest of what identifies it.
record_name() { printf '%s\n%s' "$1" "$2" | shasum -a 256 | cut -c1-40; }

# Each piece the run reports drafted that work/pieces.json gave it, by
# path, recorded with the approval it was given; one with no usable
# address is drafted all the same, at the publication's posts page.
record_drafted() {
  local pub="$1" item path decided url name
  jq -c '.[]? | objects | select(.path | type == "string")' "$WORK/drafted.json" 2>/dev/null > "$OUT.items" || : > "$OUT.items"
  while read -r item; do
    path="$(jq -r .path <<<"$item")"
    jq -e --arg p "$path" 'any(.to_draft[]? | objects; .path == $p)' "$WORK/pieces.json" > /dev/null 2>&1 || continue
    decided="$(jq -r --arg p "$path" '[.to_draft[]? | objects | select(.path == $p)][0].decided_at // ""' "$WORK/pieces.json")"
    url="$(jq -r 'if (.url | type == "string") and (.url | test("^https?://")) then .url else "" end' <<<"$item")"
    if [ -z "$url" ]; then
      url="$pub/publish/posts"
      say "$path: the run drafted it but gave no address; it is reported at $url, where its draft is found by its title"
    fi
    name="$(record_name "$path" "$decided")"
    [ -e "$DRAFTED/$name.json" ] && continue
    jq -n --arg path "$path" --arg url "$url" --arg d "$decided" '{path: $path, url: $url, decided_at: $d}' > "$OUT.record"
    keep "$DRAFTED/$name.json" "$OUT.record" || { rm -f "$OUT.record" "$OUT.items"; return 1; }
    rm -f "$OUT.record"
  done < "$OUT.items"
  rm -f "$OUT.items" "$WORK/drafted.json"
  return 0
}

scrape() {
  local since count status
  lock
  guard substack browser-profile || return 0
  since="$(cat "$STATE/last-scrape" 2>/dev/null || date -u -v-2d +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -d '2 days ago' +%Y-%m-%dT%H:%M:%SZ)"
  # Each source only while its profile stands (xenia#19): a revoked one
  # gives the run no account and no tool to read it with.
  [ -n "$SUBSTACK_STANDS" ] || [ -n "$GMAIL_STANDS" ] || { say "both correspondence profiles are revoked; nothing read"; return 0; }
  jq -n --arg since "$since" --arg substack "$([ -n "$SUBSTACK_STANDS" ] && echo "${SUBSTACK_ACCOUNT:-}")" \
    --arg email "$([ -n "$GMAIL_STANDS" ] && echo "${EMAIL_ACCOUNT:-}")" \
    '{since: $since, substack_account: $substack, email_account: $email}' > "$WORK/scrape.json"
  rm -f "$WORK/inbound.json"
  started="$(date -u +%Y-%m-%dT%H:%M:%SZ)"

  model scrape "Read(/work/scrape.json),Edit(/work/inbound.json)$([ -n "$SUBSTACK_STANDS" ] && echo ",$(browser read)")$([ -n "$GMAIL_STANDS" ] && echo ,mcp__claude_ai_Gmail__search_threads,mcp__claude_ai_Gmail__get_thread)" ||
    say "the scrape run ended badly"

  [ -s "$WORK/inbound.json" ] || { say "the scrape wrote nothing; nothing delivered"; return 0; }
  # Held to the delivery's shape here, whatever the run wrote: an id the
  # run did not give is the message's own digest, so a message read
  # twice is one.
  jq -c '[.[]? | select(.platform and .account and .sender and .text and .sent_at)
          | {platform, account, external_id: (.external_id // null | if . == null then null else tostring end),
             sender, sender_name, verified: (.verified == true), thread: (.thread // null | if . == null then null else tostring end),
             subject, text, sent_at}]' \
    "$WORK/inbound.json" > "$WORK/delivery.json" 2>/dev/null || { say "the scrape wrote something that is not a list of messages"; return 0; }
  # A message the run gave no id is named by a digest of what it is.
  jq -r '.[] | if .external_id == null then ([.platform, (.thread // ""), .sender, .sent_at, .text] | @json) else "" end' \
    "$WORK/delivery.json" | while IFS= read -r key; do
    if [ -n "$key" ]; then printf '%s' "$key" | shasum -a 256 | cut -c1-40; else echo ""; fi
  done | jq -R . | jq -s . > "$WORK/digests.json"
  jq --slurpfile d "$WORK/digests.json" \
    '[to_entries[] | .value + (if .value.external_id == null then {external_id: $d[0][.key]} else {} end)]' \
    "$WORK/delivery.json" > "$WORK/delivery.json.tmp" && mv "$WORK/delivery.json.tmp" "$WORK/delivery.json"
  count="$(jq length "$WORK/delivery.json")"
  for start in $(seq 0 40 $((count > 0 ? count - 1 : -1))); do
    jq "{messages: .[$start:$((start + 40))]}" "$WORK/delivery.json" > "$OUT.body"
    status="$(oneiroi_api POST "/v1/residents/$ONEIROI_RESIDENT/correspondence" "$OUT.body" "$OUT")"
    rm -f "$OUT.body"
    [ "$status" = 200 ] || { say "Oneiroi answered $status to a delivery; the window is kept for next time"; return 0; }
  done
  echo "$started" > "$STATE/last-scrape"
  say "$count message(s) delivered"
}

# The browser for this run: Chrome on the reader's own profile,
# headless, held to the allowlist read from reader.conf at the run, so
# the list is edited there and nothing is reinstalled. `*` lifts it.
DEFAULT_ORIGINS="https://substack.com;https://www.substack.com"

browser_config() {
  local origins="$1" profile="$READER/$2"
  jq -n --arg profile "$profile" --arg origins "$origins" '{mcpServers: {playwright: {
    command: "npx",
    args: (["-y", "@playwright/mcp@0.0.84", "--browser", "chrome", "--headless", "--user-data-dir", $profile]
           + (if $origins == "*" then [] else ["--allowed-origins", $origins] end))}}}' > "$WORK/mcp.json"
}

# The browser's tools: reading moves through pages and never types.
browser() {
  local read="mcp__playwright__browser_navigate,mcp__playwright__browser_navigate_back,mcp__playwright__browser_snapshot,mcp__playwright__browser_click,mcp__playwright__browser_wait_for,mcp__playwright__browser_tabs,mcp__playwright__browser_close"
  if [ "$1" = write ]; then
    echo "$read,mcp__playwright__browser_type,mcp__playwright__browser_press_key"
  else
    echo "$read"
  fi
}

# A profile signed in once, by hand: Substack's unless named. A profile
# the witness made on Connections opens on its one origin, from Oneiroi.
# `login --closed [profile]` is the witness's word that a sign-in whose
# login is gone has closed its window (xenia#22).
login() {
  if [ "${1:-}" = --closed ]; then
    login_closed "${2:-substack}"
    return
  fi
  local key="${1:-substack}" profile origin chrome
  if [ "$key" = substack ]; then
    profile="$READER/browser-profile"
    origin="https://substack.com/sign-in"
  else
    setup && sites
    # The sign-in takes no run lock, so it never drops one on its way out.
    trap 'rm -f "$OUT"' EXIT
    profile="$READER/$(jq -r --arg k "$key" '[.profiles[] | select(.key == $k) | .browser][0] // empty' "$WORK/routes.json")"
    origin="$(jq -r --arg k "$key" '[.profiles[] | select(.key == $k) | .origin][0] // empty' "$WORK/routes.json")"
    [ -n "$origin" ] && [ "$profile" != "$READER/" ] || { say "no profile $key with an origin on Oneiroi"; exit 0; }
  fi
  mkdir -p "$profile"
  # Under WSL2 it is Chrome for Linux in the distro, shown through WSLg,
  # the one the headless runs use; Windows' Chrome is never driven
  # (xenia#21). On the Mac, Chrome's own binary, started and waited on,
  # so the sign-in knows when its window ends (xenia#22).
  if [ "$(platform)" = mac ]; then
    chrome="$(mac_chrome)" ||
      { say "Google Chrome was not found (ONEIROI_READER_CHROME, /Applications, ~/Applications, Spotlight): install Google Chrome, then run login again"; exit 2; }
    login_window mac "$chrome" "$key" "$profile" "$origin"
  else
    login_wsl "$key" "$profile" "$origin"
  fi
}

# The platform: ONEIROI_PLATFORM's, else the kernel's (Darwin a Mac,
# anything else WSL2).
platform() {
  local platform="${ONEIROI_PLATFORM:-}"
  [ -n "$platform" ] || { [ "$(uname -s)" = Darwin ] && platform=mac || platform=wsl; }
  echo "$platform"
}

# Proof mode (xenia#22): only when reader.conf's READER_SIGNIN_PROOF names
# the platform this reader runs on, which the witness sets by hand once
# both signs were checked on this machine. Absent, unreadable or naming
# another platform, it is witness mode. Read alone, so a sign-in needs
# no configuration besides.
proof_mode() {
  local named
  named="$(sed -n 's/^READER_SIGNIN_PROOF="\{0,1\}\([a-z]*\)"\{0,1\}[[:space:]]*$/\1/p' "$CONFIG/reader.conf" 2>/dev/null | tail -n 1)"
  [ -n "$named" ] && [ "$named" = "$(platform)" ]
}

# The Mac's Chrome binary: ONEIROI_READER_CHROME when set, else the app
# in /Applications, else in ~/Applications, else the first Google Chrome
# Spotlight knows by its bundle id. Prints nothing and fails with none.
mac_chrome() {
  local inside="Contents/MacOS/Google Chrome" app
  if [ -n "${ONEIROI_READER_CHROME:-}" ]; then
    [ -x "$ONEIROI_READER_CHROME" ] && echo "$ONEIROI_READER_CHROME"
    return
  fi
  for app in "/Applications/Google Chrome.app" "$HOME/Applications/Google Chrome.app"; do
    [ -x "$app/$inside" ] && { echo "$app/$inside"; return 0; }
  done
  command -v mdfind > /dev/null || return 1
  app="$(mdfind "kMDItemCFBundleIdentifier == 'com.google.Chrome'" 2>/dev/null | head -n 1)"
  [ -n "$app" ] && [ -x "$app/$inside" ] && echo "$app/$inside"
}

# The suite's hooks: a named point and what it concerns, so a test can
# pause a run or a sign-in there. Unset, nothing.
hook() { [ -z "${ONEIROI_READER_HOOK:-}" ] || "$ONEIROI_READER_HOOK" "$@"; }

# The marks (xenia#22, xenia#23) live under the reader's state folder,
# never in a Chrome profile: `signin-<key>.<login pid>`,
# `run-<key>.<pid>` and `closing-<key>.<pid>`. A mark reads
#   key=<key>
#   pid=<the pid in its name>
#   holder=<pid>        (a sign-in's Chrome, and any it passed to)
#   end
# and one that does not is unreadable, which counts as held.
MARKS="$READER/state"

# The profile's key, as the route registry names it: `browser-profile`
# is substack's, `research-profile` research's, `profile-<key>` its own.
profile_key() {
  case "$1" in
    browser-profile) echo substack ;;
    research-profile) echo research ;;
    profile-*) echo "${1#profile-}" ;;
    *) echo "$1" ;;
  esac
}

# Publishes a mark whole: written under a dot name no mark matches, then
# linked to its name, which never replaces a file already there. NAME KEY
# [HOLDER…]. Fails 2 when the name is taken, 1 when it cannot write.
mark_publish() {
  local name="$1" key="$2" tmp holder
  shift 2
  mkdir -p "$MARKS" && chmod 700 "$MARKS" || return 1
  tmp="$MARKS/.mark-$$-$RANDOM"
  hook mark-writing "$name"
  { echo "key=$key"; echo "pid=${name##*.}"; for holder in "$@"; do echo "holder=$holder"; done; echo end; } > "$tmp" ||
    { rm -f "$tmp"; return 1; }
  hook mark-written "$name"
  if ln "$tmp" "$MARKS/$name" 2> /dev/null; then
    MARK_PUBLISHED="$name"
    rm -f "$tmp"
    hook mark-published "$name"
    return 0
  fi
  rm -f "$tmp"
  [ -e "$MARKS/$name" ] || [ -L "$MARKS/$name" ] && return 2
  return 1
}

# The pids a whole mark names, its own first, one a line. FILE KEY.
# Fails on a mark that cannot be read or is not whole.
mark_pids() {
  local file="$1" key="$2" own="${1##*.}" body
  case "$own" in '' | *[!0-9]*) return 1 ;; esac
  body="$(cat "$file" 2> /dev/null)" || return 1
  [ "$(printf '%s\n' "$body" | sed -n 1p)" = "key=$key" ] || return 1
  [ "$(printf '%s\n' "$body" | sed -n 2p)" = "pid=$own" ] || return 1
  [ "$(printf '%s\n' "$body" | sed -n '$p')" = end ] || return 1
  [ -z "$(printf '%s\n' "$body" | sed '1,2d;$d' | grep -v '^holder=[0-9][0-9]*$')" ] || return 1
  echo "$own"
  printf '%s\n' "$body" | sed -n 's/^holder=//p'
}

# Adds a holder to the sign-in's own mark by a whole-mark replace: the
# whole mark read, a whole new one written beside it with every pid kept,
# then renamed over it. Only its login ever writes it. Fails, leaving the
# mark as it was, when its own mark cannot be read. NAME KEY PID.
mark_add() {
  local name="$1" key="$2" pid="$3" pids tmp
  hook mark-reading "$name"
  pids="$(mark_pids "$MARKS/$name" "$key")" || return 1
  printf '%s\n' "$pids" | grep -qx "$pid" && return 0
  tmp="$MARKS/.mark-$$-$RANDOM"
  { echo "key=$key"; echo "pid=${name##*.}"; printf '%s\n' "$pids" | sed '1d; s/^/holder=/'; echo "holder=$pid"; echo end; } > "$tmp" ||
    { rm -f "$tmp"; return 1; }
  hook mark-replace-written "$name"
  mv -f "$tmp" "$MARKS/$name" || { rm -f "$tmp"; return 1; }
  hook mark-replaced "$name"
}

# A run's or a closing's mark: live while the pid in its name is,
# unreadable when not whole (held), else stale. FILE KEY.
pid_mark_state() {
  mark_pids "$1" "$2" > /dev/null || { echo unreadable; return; }
  if alive "${1##*.}"; then echo live; else echo stale; fi
}

# A sign-in mark (xenia#23): live while any pid it names is alive;
# unreadable (held) when not whole; with every pid gone, stale only on
# proof that the profile's window ended, held while a holder lives or
# nothing can tell, and in witness mode waiting on the witness. FILE KEY
# PROFILE.
signin_state() {
  local pids pid
  pids="$(mark_pids "$1" "$2")" || { echo unreadable; return; }
  for pid in $pids; do alive "$pid" && { echo live; return; }; done
  proof_mode || { echo waiting; return; }
  if window_ended "$3" > /dev/null; then echo stale; else echo live; fi
}

# Whether a profile's window has ended (xenia#22): in one check, in
# proof mode, its SingletonLock absent or naming a pid that is not alive,
# and no live process here with the profile as its --user-data-dir.
# Prints any live holders. Returns 0 ended, 1 held by them, 2 cannot tell
# (a lock or a process table it cannot read, another host's lock, or
# witness mode).
window_ended() {
  local profile="$1" lock pid holders
  proof_mode || return 2
  if [ -e "$profile/SingletonLock" ] || [ -L "$profile/SingletonLock" ]; then
    lock="$(readlink "$profile/SingletonLock" 2> /dev/null)" || return 2
    [ "${lock%-*}" = "$(uname -n)" ] || return 2
    pid="${lock##*-}"
    case "$pid" in '' | *[!0-9]*) return 2 ;; esac
    alive "$pid" && holders="$pid"
  fi
  pid="$(profile_processes "$profile")" || return 2
  holders="$(printf '%s\n%s\n' "${holders:-}" "$pid" | grep -v '^$' | sort -un)"
  [ -z "$holders" ] && return 0
  echo "$holders"
  return 1
}

# The live processes with the profile's folder as their --user-data-dir,
# one pid a line, from the process table: /proc under WSL2, ps on the
# Mac (or ONEIROI_READER_PROCESSES, a command printing "<pid> <command
# line>" lines, for the suite). Fails when the table cannot be read.
profile_processes() {
  local profile="$1" table line pid args
  table="$(process_table)" || return 1
  printf '%s\n' "$table" | while IFS= read -r line; do
    line="${line#"${line%%[! ]*}"}"
    pid="${line%% *}"
    args=" ${line#* } "
    case "$pid" in '' | *[!0-9]*) continue ;; esac
    case "$args" in
      *" --user-data-dir=$profile "* | *" --user-data-dir $profile "*) alive "$pid" && echo "$pid" ;;
    esac
  done
  return 0
}

process_table() {
  local proc
  if [ -n "${ONEIROI_READER_PROCESSES:-}" ]; then
    "$ONEIROI_READER_PROCESSES"
    return
  fi
  if [ "$(platform)" = mac ]; then
    ps -axww -o pid=,args=
    return
  fi
  [ -r /proc/self/cmdline ] || return 1
  for proc in /proc/[0-9]*; do
    [ -r "$proc/cmdline" ] || continue
    printf '%s %s\n' "${proc#/proc/}" "$(tr '\0' ' ' < "$proc/cmdline" 2> /dev/null)"
  done
}

# Whether the profile's SingletonLock is there but cannot be read as
# Chrome writes it (`<host>-<pid>`): counted as a live Chrome.
lock_unreadable() {
  local lock
  [ -e "$1/SingletonLock" ] || [ -L "$1/SingletonLock" ] || return 1
  lock="$(readlink "$1/SingletonLock" 2> /dev/null)" || return 0
  case "${lock##*-}" in '' | *[!0-9]*) return 0 ;; esac
  [ "$lock" = "${lock%-*}" ] && return 0
  return 1
}

# A run's guard (xenia#23), after it takes the run lock and before it
# starts a browser: it marks the profile for the run's whole life, then
# stands down from a sign-in on it or a live Chrome there. KEY FOLDER.
# Fails, having said why, when the run must wait; the job then returns 0
# having counted no try, reported nothing and moved nothing.
guard() {
  local key="$1" profile="$READER/$2" name="run-$1.$$" file state holder rc
  case " ${RUN_MARKS[*]+${RUN_MARKS[*]}} " in
    *" $MARKS/$name "*) ;;
    *)
      mark_publish "$name" "$key"
      rc=$?
      # Its own pid's name already there is a leftover of a process
      # long gone that had this pid: this run is that pid now.
      [ "$rc" -eq 2 ] && rm -f "$MARKS/$name" && { mark_publish "$name" "$key"; rc=$?; }
      [ "$rc" -eq 0 ] || { say "this run could not mark the $key profile in $MARKS; this run waits for next time"; return 1; }
      RUN_MARKS+=("$MARKS/$name")
      ;;
  esac
  hook run-marked "$name"
  for file in "$MARKS/signin-$key".*; do
    [ -e "$file" ] || [ -L "$file" ] || continue
    state="$(signin_state "$file" "$key" "$profile")"
    case "$state" in
      live) say "a sign-in is open on the $key profile; this run waits for next time"; return 1 ;;
      waiting)
        say "a sign-in mark on the $key profile is waiting on the witness: if no sign-in window is open on it, run reader.sh login --closed $key or remove $file; this run waits for next time"
        return 1
        ;;
      unreadable) say "the $key profile's sign-in mark at $file can't be read, so this run treats it as held and waits: remove it if no sign-in is open"; return 1 ;;
      stale) rm -f "$file" ;;
    esac
  done
  if lock_unreadable "$profile"; then
    say "the $key profile's Chrome lock at $profile/SingletonLock can't be read, so this run treats it as held and waits: remove it if no sign-in is open"
    return 1
  fi
  holder="$(profile_holder "$profile")"
  [ -z "$holder" ] && return 0
  say "a Chrome (pid $holder) is running on the $key profile, not a sign-in this reader opened; this run waits for next time"
  return 1
}

# Who holds a profile, read off Chrome's own lock: `SingletonLock` is a
# symlink to `<host>-<pid>` of the Chrome running on that folder. Prints
# the pid when that Chrome is on this host and alive, else nothing. It
# only reads: no signal to that process, and the lock is never removed.
profile_holder() {
  local lock pid
  lock="$(readlink "$1/SingletonLock" 2>/dev/null)" || return 0
  [ "${lock%-*}" = "$(uname -n)" ] || return 0
  pid="${lock##*-}"
  case "$pid" in '' | *[!0-9]*) return 0 ;; esac
  alive "$pid" && echo "$pid"
}

# Whether any of the pids given is alive.
any_alive() {
  local pid
  for pid in "$@"; do alive "$pid" && return 0; done
  return 1
}

# A process still running: listed, and not a zombie waiting to be reaped.
alive() {
  local stat
  stat="$(ps -o stat= -p "$1" 2>/dev/null)"
  [ -n "$stat" ] && [ "${stat#Z}" = "$stat" ]
}

# Under WSL2, Chrome for Linux and a display before anything else: with
# no Chrome for Linux it exits 2, with neither display variable set 4,
# and never starts Chrome (xenia#21). The rest is the sign-in's window.
login_wsl() {
  local key="$1" profile="$2" origin="$3" chrome
  local check="check that DISPLAY or WAYLAND_DISPLAY is set, that GUI apps are not turned off in .wslconfig, and run wsl --update"
  chrome="$(command -v google-chrome || command -v google-chrome-stable || true)"
  [ -n "$chrome" ] || { say "Chrome for Linux is not installed in this distro; the reader's runs need it too: install google-chrome-stable"; exit 2; }
  if [ -z "${DISPLAY:-}" ] && [ -z "${WAYLAND_DISPLAY:-}" ]; then
    say "WSLg cannot show a window: neither DISPLAY nor WAYLAND_DISPLAY is set, so Chrome was not started; $check"
    exit 4
  fi
  login_window wsl "$chrome" "$key" "$profile" "$origin"
}

# The sign-in's window, on both platforms (xenia#21, xenia#22). It marks
# the profile first, refuses while a run, a closing or another sign-in
# holds it (7 a run, 8 a sign-in or a closing), refuses a Chrome already
# there (3), and in witness mode opens only on the witness's yes (else
# 7). Then it starts Chrome and waits on it. The success line is printed
# only once the Chrome it started held the profile itself and exited 0;
# every other ending is said for what it is: 3 a Chrome already on the
# profile, 4 no window from WSLg, 5 its own Chrome ended badly, 6 its
# Chrome never seen holding the profile. Its mark ends only with proof
# that the window ended, or the witness's word. It never touches a
# Chrome it did not start, and Chrome's output, both streams, is kept in
# work/login-<key>.log.
login_window() {
  local platform="$1" chrome="$2" key="$3" profile="$4" origin="$5" mine="signin-$3.$$" log child status ending
  local check="check that DISPLAY or WAYLAND_DISPLAY is set, that GUI apps are not turned off in .wslconfig, and run wsl --update"
  local already="a Chrome is already open on the $key profile, so no new window was opened: close that Chrome and run login again"
  # From its mark until Chrome is started, an interrupt opens nothing:
  # login removes its own mark, if it published it, and exits 7. The
  # trap is cleared just before the launch, so no removal reaches past
  # it: from then on the mark follows the window, interrupted or not.
  LOGIN_MINE="$mine"
  trap login_interrupted INT TERM HUP
  mark_publish "$mine" "$key"
  case $? in
    0) ;;
    2) say "a sign-in mark named $mine is already in $MARKS and this login did not make it, so nothing was written and no window was opened"; exit 8 ;;
    *) say "login could not write its sign-in mark in $MARKS, so no window was opened"; exit 8 ;;
  esac
  hook login-published "$mine"
  login_checks "$key" "$profile" "$mine"
  # A Chrome already on the profile, before Chrome is started: refused.
  if lock_unreadable "$profile"; then
    rm -f "$MARKS/$mine"
    say "the $key profile's Chrome lock at $profile/SingletonLock can't be read, so login treats it as a Chrome already open and opened no window"
    exit 3
  fi
  if [ -n "$(profile_holder "$profile")" ] || { proof_mode && [ -n "$(profile_processes "$profile" 2> /dev/null)" ]; }; then
    rm -f "$MARKS/$mine"
    say "$already"
    exit 3
  fi
  # Finding none is proof only in proof mode with a table it could read.
  if ! proof_mode || ! profile_processes "$profile" > /dev/null 2>&1; then
    login_ask "$key" "$profile" "$mine"
  fi
  mkdir -p "$READER/work"
  log="$READER/work/login-$key.log"
  if [ "$platform" = mac ]; then
    say "opening Chrome on the $key profile: sign in, then quit Chrome (Cmd-Q)"
  else
    say "opening Chrome on the $key profile through WSLg: sign in, then close the window"
  fi
  trap - INT TERM HUP
  "$chrome" --user-data-dir="$profile" --no-first-run "$origin" > "$log" 2>&1 &
  child=$!
  mark_add "$mine" "$key" "$child" ||
    say "the $key profile's sign-in mark at $MARKS/$mine can't be read, so login leaves it as it is"
  # Wait for its own Chrome to take hold of the profile, or to end first.
  # A Chrome that ends first never held it: it handed the address to one
  # already there, or it could not start.
  local bound="${ONEIROI_READER_LOGIN_HOLD_SECONDS:-30}" ticks=0 held=""
  while alive "$child"; do
    [ "$(profile_holder "$profile")" = "$child" ] && { held=yes; hook login-held "$mine"; break; }
    ticks=$((ticks + 1))
    [ "$ticks" -eq $((bound * 10)) ] &&
      say "Chrome has not taken hold of the $key profile after ${bound}s, so login cannot tell its window is its own; it waits for it and claims nothing unless it does"
    sleep 0.1
  done
  wait "$child"
  status=$?
  if [ -n "$held" ]; then
    ending=5
    [ "$status" -eq 0 ] && ending=0
  else
    local holder
    holder="$(profile_holder "$profile")"
    if grep -q "Opening in existing browser session" "$log" 2> /dev/null || { [ -n "$holder" ] && [ "$holder" != "$child" ]; } ||
      { [ "$status" -eq 0 ] && [ "$ticks" -lt $((bound * 10)) ]; }; then
      ending=3
    elif [ "$platform" = wsl ] && [ "$ticks" -lt $((bound * 10)) ]; then
      ending=4
    else
      ending=6
    fi
  fi
  # The mark follows the window, not the launch: Chrome exiting is not
  # its window ending.
  login_follow "$key" "$profile" "$mine"
  rm -f "$MARKS/$mine"
  case "$ending" in
    0) say "the window is closed; the $key profile keeps whatever you signed in to"; return 0 ;;
    3) say "$already" ;;
    4)
      say "Chrome could not open a window (status $status); WSLg may not be showing windows: $check. The last lines Chrome wrote (all of it is in $log):"
      tail -n 5 "$log" | sed 's/^/  /'
      ;;
    5) say "Chrome ended with status $status; login cannot tell whether the sign-in was saved: run login again to see (Chrome's output is in $log)" ;;
    6) say "Chrome ended with status $status and login never saw it hold the $key profile; it cannot tell whether the sign-in was saved: run login again to see (Chrome's output is in $log)" ;;
  esac
  exit "$ending"
}

# After publishing its mark, what refuses a window (xenia#22): a live
# run lock, or a live or unreadable run mark on the profile (7); a live or
# unreadable closing mark, or another live, waiting or unreadable sign-in
# mark on its key (8). Each refusal removes only its own mark. Stale
# marks are passed over and may be removed. KEY PROFILE MINE.
login_checks() {
  local key="$1" profile="$2" mine="$3" file state
  if [ -d "$MARKS/lock" ] && [ -z "$(find "$MARKS/lock" -maxdepth 0 -mmin +60 2> /dev/null)" ]; then
    login_refuse 7 "a reader run is in progress, so no window was opened: run login again once it ends"
  fi
  for file in "$MARKS/run-$key".*; do
    [ -e "$file" ] || [ -L "$file" ] || continue
    case "$(pid_mark_state "$file" "$key")" in
      live) login_refuse 7 "a reader run is in progress on the $key profile, so no window was opened: run login again once it ends" ;;
      unreadable) login_refuse 7 "a reader run's mark at $file can't be read, so login treats it as a run in progress and opened no window: remove it if no run is going" ;;
      stale) rm -f "$file" ;;
    esac
  done
  for file in "$MARKS/closing-$key".*; do
    [ -e "$file" ] || [ -L "$file" ] || continue
    case "$(pid_mark_state "$file" "$key")" in
      live) login_refuse 8 "the witness is closing sign-ins on the $key profile (reader.sh login --closed), so no window was opened: run login again once that ends" ;;
      unreadable) login_refuse 8 "a closing mark at $file can't be read, so login treats it as held and opened no window: remove it if no closing is going" ;;
      stale) rm -f "$file" ;;
    esac
  done
  for file in "$MARKS/signin-$key".*; do
    [ "$file" = "$MARKS/$mine" ] && continue
    [ -e "$file" ] || [ -L "$file" ] || continue
    state="$(signin_state "$file" "$key" "$profile")"
    case "$state" in
      live) login_refuse 8 "a sign-in is already open on the $key profile, so no new window was opened" ;;
      waiting) login_refuse 8 "a sign-in mark on the $key profile is waiting on the witness, so no new window was opened: if no sign-in window is open on it, run reader.sh login --closed $key or remove $file" ;;
      unreadable) login_refuse 8 "the $key profile's sign-in mark at $file can't be read, so login treats it as held and opened no window: remove it if no sign-in is open" ;;
      stale) rm -f "$file" ;;
    esac
  done
  return 0
}

# An interrupt (INT, TERM or HUP) between login's mark and its Chrome:
# no window was opened, so its own mark goes, and nothing else.
login_interrupted() {
  trap - INT TERM HUP
  [ "${MARK_PUBLISHED:-}" = "$LOGIN_MINE" ] && rm -f "$MARKS/$LOGIN_MINE"
  say "interrupted before Chrome was started: no window was opened, and login leaves no sign-in mark of its own"
  exit 7
}

login_refuse() {
  hook login-refusing "$mine"
  rm -f "$MARKS/$mine"
  say "$2"
  exit "$1"
}

# In witness mode, or with a process table it cannot read, finding no
# Chrome proves nothing: login shows what it found and opens a window
# only on the witness's explicit yes. Anything else, no answer or no
# terminal included, removes its mark and exits 7. KEY PROFILE MINE.
login_ask() {
  local key="$1" profile="$2" mine="$3" runs answer
  runs="$(cd "$MARKS" && ls -d "run-$key".* 2> /dev/null | tr '\n' ' ')"
  say "login cannot prove that no reader browser is running on the $key profile (READER_SIGNIN_PROOF does not name this machine's platform, $(platform), or the process table could not be read). It found: run lock: $([ -d "$MARKS/lock" ] && echo "present" || echo none); run marks: ${runs:-none}; Chrome lock: $(readlink "$profile/SingletonLock" 2> /dev/null || echo none)"
  printf 'Type yes if no reader browser is running on the %s profile: ' "$key"
  read -r answer || answer=""
  [ "$answer" = yes ] && return 0
  rm -f "$MARKS/$mine"
  say "no window was opened: the answer was not yes"
  exit 7
}

# The mark follows the window (xenia#22): when the Chrome it started
# exits, login asks for proof at once. Proof: done. Live holders: each
# added to the mark, waited on, and asked again. Cannot tell: the mark
# stays and login waits for the witness's Enter; with no answer it
# leaves the mark and exits 8. KEY PROFILE MINE.
login_follow() {
  local key="$1" profile="$2" mine="$3" holders pid rc
  while :; do
    holders="$(window_ended "$profile")"
    rc=$?
    if [ "$rc" -eq 1 ]; then
      for pid in $holders; do
        mark_add "$mine" "$key" "$pid" ||
          { say "the $key profile's sign-in mark at $MARKS/$mine can't be read, so login leaves it as it is"; rc=2; break; }
      done
    fi
    if [ "$rc" -eq 1 ]; then
      say "the window passed to Chrome pid $(echo "$holders" | head -n 1); login keeps the $key profile marked until it ends"
      while any_alive $holders; do sleep 0.1; done
      continue
    fi
    [ "$rc" -eq 0 ] && return 0
    say "login can't tell whether the window on the $key profile is closed, so the profile stays marked"
    printf 'Press Enter once every sign-in window on the %s profile is closed: ' "$key"
    read -r _ && return 0
    say "no answer: the $key profile stays marked; once every sign-in window on it is closed, run reader.sh login --closed $key"
    exit 8
  done
}

# The witness's close (xenia#22): it marks its closing first, then lists
# the key's sign-in marks and offers only those whose login is gone. On
# his exact yes it removes each offered file by its name, only if it
# still reads byte for byte as shown and its login is still gone; then
# its closing mark. 0 when done, 8 when he did not say yes.
login_closed() {
  local key="$1" mine="closing-$1.$$" file pid pids n=0 answer i listed=""
  local -a offered=()
  case "$key" in '' | *[!a-z0-9-]*) say "no profile $key"; exit 8 ;; esac
  mark_publish "$mine" "$key"
  case $? in
    0) ;;
    2) say "a closing mark named $mine is already in $MARKS and this command did not make it; nothing was written"; exit 8 ;;
    *) say "could not write a closing mark in $MARKS"; exit 8 ;;
  esac
  for file in "$MARKS/signin-$key".*; do
    [ -e "$file" ] || [ -L "$file" ] || continue
    listed=yes
    pid="${file##*.}"
    if alive "$pid"; then
      say "$file: its login (pid $pid) is running; that sign-in is its own to end, so it is left"
      continue
    fi
    if pids="$(mark_pids "$file" "$key")"; then
      say "$file: its login (pid $pid) is gone; it names $(for i in $pids; do alive "$i" && printf '%s (alive) ' "$i" || printf '%s (gone) ' "$i"; done)"
    else
      say "$file: its login (pid $pid) is gone, and the mark is not whole"
    fi
    cp "$file" "$MARKS/.closing-$$.$n" 2> /dev/null ||
      { say "$file can't be read: remove it by hand if no sign-in window is open"; continue; }
    offered+=("$file")
    n=$((n + 1))
  done
  hook closed-listed "$mine"
  if [ "$n" -eq 0 ]; then
    rm -f "$MARKS/$mine"
    say "$([ -n "$listed" ] && echo "no sign-in mark on the $key profile to remove" || echo "no sign-in mark on the $key profile")"
    exit 0
  fi
  printf 'Type yes if no sign-in window is open on the %s profile, to remove the marks offered: ' "$key"
  read -r answer || answer=""
  if [ "$answer" != yes ]; then
    rm -f "$MARKS/$mine" "$MARKS/.closing-$$".*
    say "nothing was removed: the answer was not yes"
    exit 8
  fi
  hook closed-confirmed "$mine"
  i=0
  while [ "$i" -lt "$n" ]; do
    file="${offered[$i]}"
    if cmp -s "$MARKS/.closing-$$.$i" "$file" && ! alive "${file##*.}"; then
      rm -f "$file"
      say "removed $file"
    else
      say "$file changed or its login is running again, so it is left"
    fi
    i=$((i + 1))
  done
  rm -f "$MARKS/$mine" "$MARKS/.closing-$$".*
  exit 0
}

case "${1:-}" in
  login) login "${2:-}" "${3:-}" ;;
  wait) setup && sites && wait_for_work ;;
  send) setup && sites && send ;;
  scrape) setup && sites && scrape ;;
  research) setup && sites && research ;;
  fetch) setup && fetch ;;
  digest) setup && sites && digest ;;
  publish) setup && sites && publish manual ;;
  route) setup && route ;;
  presence) setup && presence ;;
  *) echo "usage: reader.sh wait|send|scrape|research|fetch|digest|publish|route|presence|login [--closed] [profile]" >&2; exit 2 ;;
esac
