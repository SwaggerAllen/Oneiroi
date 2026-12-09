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

#   reader.sh publish   drafts the approved writing on Substack, never
#                       publishing it, and brings back the URL once the
#                       witness has (seshat#42)
#   reader.sh route     does the runs asked of the resident's own routes
#                       (xenia#19): read-only, through the route's profile
#   reader.sh login [profile]  opens a profile's browser, visible, to sign
#                     in once: Substack as the resident unless named; under
#                     WSL2, Chrome for Linux through WSLg, saying the
#                     window closed only once its own Chrome held the
#                     profile and exited 0, and any other ending for
#                     what it is (xenia#21)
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
  mkdir -p "$STATE" "$WORK" && chmod 700 "$STATE" "$WORK"
  OUT="$(mktemp)"
  trap 'rm -f "$OUT"; rmdir "$STATE/lock" 2>/dev/null' EXIT
}

# One run at a time: the browser profile is one Chrome's. A lock older
# than an hour is a run that died holding it.
lock() {
  find "$STATE/lock" -maxdepth 0 -mmin +60 -exec rmdir {} \; 2>/dev/null
  mkdir "$STATE/lock" 2>/dev/null || { say "another run holds the lock; later"; trap 'rm -f "$OUT"' EXIT; exit 0; }
}

# Headless Claude Code in this folder, on the witness's plan, with the
# reader's prompt and only the tools named. A run's output file is
# granted as Edit(path): Claude Code matches file permissions by Edit
# rules alone, and a Write(path) rule is refused with a warning, so the
# run could read but never write its answer (2026-11-04, Claude Code
# 2.1.316: four research questions lost a try each). Anything else is refused,
# since a headless run asks nobody.
model() {
  local prompt="$1" tools="$2" origins="${3:-$SCRAPE_ORIGINS}" profile="${4:-browser-profile}" turns="${5:-${ONEIROI_READER_TURNS:-80}}"
  browser_config "$origins" "$profile"
  (cd "$READER" && "${ONEIROI_CLAUDE:-claude}" -p "$(cat "$KIT/prompts/$prompt.md")" \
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
  status="$(oneiroi_api GET "/v1/residents/$ONEIROI_RESIDENT/reader/routes" "" "$WORK/routes.json")"
  if [ "$status" = 200 ]; then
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
  local status fresh asked
  status="$(oneiroi_api GET "/v1/residents/$ONEIROI_RESIDENT/waiting" "" "$OUT")"
  [ "$status" = 200 ] || { say "Oneiroi answered $status to what waits"; return 0; }
  touch "$STATE/given-up" "$STATE/research-given-up" "$STATE/fetch-given-up"
  fresh="$(jq -r --rawfile gone "$STATE/given-up" \
    '($gone | split("\n")) as $g | [.replies[] | select((.number | tostring) as $n | ($g | index([$n])) == null)] | length' \
    "$OUT" 2>/dev/null)"
  asked="$(jq -r --rawfile gone "$STATE/research-given-up" \
    '($gone | split("\n")) as $g | [(.research // [])[] | select((.number | tostring) as $n | ($g | index([$n])) == null)] | length' \
    "$OUT" 2>/dev/null)"
  if [ "${fresh:-0}" -gt 0 ]; then
    say "$fresh approved repl$([ "$fresh" = 1 ] && echo y || echo ies) to send"
    send
    rmdir "$STATE/lock" 2>/dev/null
  fi
  if [ "${asked:-0}" -gt 0 ]; then
    say "$asked research question(s) open"
    research
    rmdir "$STATE/lock" 2>/dev/null
  fi
  if [ "$(jq -r '(.pieces // []) | length' "$OUT" 2>/dev/null || echo 0)" -gt 0 ]; then
    say "writing to draft or watch"
    publish
    rmdir "$STATE/lock" 2>/dev/null
    status="$(oneiroi_api GET "/v1/residents/$ONEIROI_RESIDENT/waiting" "" "$OUT")"
  fi
  if [ "$(jq -r --rawfile gone "$STATE/fetch-given-up" \
      '($gone | split("\n")) as $g | [(.externals // [])[] | select((.number | tostring) as $n | ($g | index([$n])) == null)] | length' \
      "$OUT" 2>/dev/null || echo 0)" -gt 0 ]; then
    say "external sources to fetch"
    fetch
    rmdir "$STATE/lock" 2>/dev/null
    status="$(oneiroi_api GET "/v1/residents/$ONEIROI_RESIDENT/waiting" "" "$OUT")"
  fi
  if [ "$(jq -r '(.digests // []) | length' "$OUT" 2>/dev/null || echo 0)" -gt 0 ]; then
    say "a digest is asked"
    digest
    rmdir "$STATE/lock" 2>/dev/null
  fi
  if [ "$(jq -r '(.presence // []) | length' "$OUT" 2>/dev/null || echo 0)" -gt 0 ]; then
    say "presence interactions due"
    presence
    rmdir "$STATE/lock" 2>/dev/null
  fi
  status="$(oneiroi_api GET "/v1/residents/$ONEIROI_RESIDENT/waiting" "" "$OUT")"
  touch "$STATE/route-given-up"
  if [ "$(jq -r --rawfile gone "$STATE/route-given-up" \
      '($gone | split("\n")) as $g | [(.routes // [])[] | select((.number | tostring) as $n | ($g | index([$n])) == null)] | length' \
      "$OUT" 2>/dev/null || echo 0)" -gt 0 ]; then
    say "a route of hers is asked"
    route
  fi
}

# Her own routes (xenia#19): each run asked, read through its route's
# profile and nothing else, read-only. The request is the route's text,
# handed as data; the sites and the browser are the profile's, from
# Oneiroi, never from the request; where the notes land is Oneiroi's.
# A run that writes nothing is tried twice, then said failed.
route() {
  local number status tries sites browser
  lock
  sites
  touch "$STATE/route-given-up"
  for number in $(jq -r '[.routes[] | select(.built_in | not) | select(.state == "ready") | .pending[].number] | .[]' "$WORK/routes.json"); do
    grep -qx "$number" "$STATE/route-given-up" && continue
    jq --argjson n "$number" '[.routes[].pending[]? | select(.number? == $n and has("prompt"))][0]
      | {number, request: .prompt, sites}' "$WORK/routes.json" > "$WORK/route.json"
    sites="$(jq -r --argjson n "$number" '[.routes[].pending[]? | select(.number? == $n and has("prompt"))][0] | .sites | join(";")' "$WORK/routes.json")"
    browser="$(jq -r --argjson n "$number" '[.routes[].pending[]? | select(.number? == $n and has("prompt"))][0] | .browser // empty' "$WORK/routes.json")"
    rm -f "$WORK/landed.json"
    if [ -n "$browser" ] && [ -n "$sites" ]; then
      model route "Read(/work/route.json),Edit(/work/landed.json),$(browser read)" "$sites" "$browser" ||
        say "route run #$number ended badly"
    else
      say "route run #$number: its profile has no browser and sites to read through"
    fi
    if jq -e '(.text | type == "string") and (.text != "")' "$WORK/landed.json" > /dev/null 2>&1; then
      jq '{title, text}' "$WORK/landed.json" > "$OUT.body"
      status="$(oneiroi_api POST "/v1/residents/$ONEIROI_RESIDENT/reader/routes/runs/$number/landed" "$OUT.body" "$OUT")"
      rm -f "$OUT.body"
      say "route run #$number landed; Oneiroi answered $status"
    else
      tries="$(( $(tries_of "$number" "$STATE/route-tries") + 1 ))"
      echo "$number" >> "$STATE/route-tries"
      say "route run #$number wrote nothing (try $tries of 2)"
      if [ "$tries" -ge 2 ]; then
        echo "$number" >> "$STATE/route-given-up"
        jq -n '{reason: "the reader ran twice and wrote nothing"}' > "$OUT.body"
        status="$(oneiroi_api POST "/v1/residents/$ONEIROI_RESIDENT/reader/routes/runs/$number/failed" "$OUT.body" "$OUT")"
        rm -f "$OUT.body"
        say "route run #$number said failed; Oneiroi answered $status"
      fi
    fi
  done
}

# The digest (seshat#40): asked, never on a clock. What reached her
# mailbox since the instant Oneiroi gives (newsletters, Substack's posts
# and notes, what she subscribes to), read through the Gmail connector
# and, for a post's page, the correspondence allowlist; a summary and an
# item per piece, in the reader's words. Tried twice, then said failed.
digest() {
  local number since status tries
  lock
  status="$(oneiroi_api GET "/v1/residents/$ONEIROI_RESIDENT/digests" "" "$OUT")"
  [ "$status" = 200 ] || { say "Oneiroi answered $status to the digests"; return 0; }
  number="$(jq -r '.[0].number // empty' "$OUT")"
  [ -n "$number" ] || return 0
  [ -n "$GMAIL_STANDS" ] || { say "the Gmail profile is revoked; the digest waits"; return 0; }
  since="$(jq -r '.[0].since' "$OUT")"
  jq -n --arg since "$since" --arg email "${EMAIL_ACCOUNT:-}" --arg substack "${SUBSTACK_ACCOUNT:-}" \
    '{since: $since, email_account: $email, substack_account: $substack}' > "$WORK/digest.json"
  rm -f "$WORK/digested.json"

  model digest "Read(/work/digest.json),Edit(/work/digested.json),$(browser read),mcp__claude_ai_Gmail__search_threads,mcp__claude_ai_Gmail__get_thread" \
    "$SCRAPE_ORIGINS" browser-profile "${ONEIROI_READER_DIGEST_TURNS:-150}" ||
    say "the digest run ended badly"

  if jq -e '(.summary | type == "string") and (.items | type == "array")' "$WORK/digested.json" > /dev/null 2>&1; then
    jq '{summary, items: [.items[] | {source, title, link, notes}]}' "$WORK/digested.json" > "$OUT.body"
    status="$(oneiroi_api POST "/v1/residents/$ONEIROI_RESIDENT/digests/$number/answer" "$OUT.body" "$OUT")"
    rm -f "$OUT.body"
    say "digest #$number compiled; Oneiroi answered $status"
  else
    tries="$(( $(tries_of "$number" "$STATE/digest-tries") + 1 ))"
    echo "$number" >> "$STATE/digest-tries"
    say "digest #$number not compiled (try $tries of 2)"
    if [ "$tries" -ge 2 ]; then
      jq -n '{reason: "the reader ran twice and wrote no digest"}' > "$OUT.body"
      status="$(oneiroi_api POST "/v1/residents/$ONEIROI_RESIDENT/digests/$number/failed" "$OUT.body" "$OUT")"
      rm -f "$OUT.body"
      say "digest #$number said failed; Oneiroi answered $status"
    fi
  fi
}

# Research (seshat#38): each open question in turn, in its own profile
# signed in nowhere, held to the research allowlist. An answer is the
# notes it wrote; a question it could not answer is tried twice, then
# said failed with the reason.
research() {
  local number status tries
  lock
  [ -n "$RESEARCH_ORIGINS" ] || { say "no research allowlist; the witness sets it on Connections"; return 0; }
  status="$(oneiroi_api GET "/v1/residents/$ONEIROI_RESIDENT/research" "" "$OUT")"
  [ "$status" = 200 ] || { say "Oneiroi answered $status to the research"; return 0; }
  touch "$STATE/research-given-up"
  cp "$OUT" "$WORK/open-research.json"
  for number in $(jq -r '.[].number' "$WORK/open-research.json"); do
    grep -qx "$number" "$STATE/research-given-up" && continue
    jq --argjson n "$number" --arg sites "$RESEARCH_ORIGINS" \
      '[.[] | select(.number == $n)][0] | {number, question, urls, sites: ($sites | split(";"))}' \
      "$WORK/open-research.json" > "$WORK/research.json"
    rm -f "$WORK/found.json"

    model research "Read(/work/research.json),Edit(/work/found.json),$(browser write)" \
      "$RESEARCH_ORIGINS" research-profile "${ONEIROI_READER_RESEARCH_TURNS:-200}" ||
      say "the research run ended badly"

    if jq -e '(.summary | type == "string") and (.sources | type == "array")' "$WORK/found.json" > /dev/null 2>&1; then
      jq '{summary, sources: [.sources[] | {url, title, notes}]}' "$WORK/found.json" > "$OUT.body"
      status="$(oneiroi_api POST "/v1/residents/$ONEIROI_RESIDENT/research/$number/answer" "$OUT.body" "$OUT")"
      say "research #$number answered; Oneiroi answered $status"
      rm -f "$OUT.body"
    else
      tries="$(( $(tries_of "$number" "$STATE/research-tries") + 1 ))"
      echo "$number" >> "$STATE/research-tries"
      say "research #$number not answered (try $tries of 2)"
      if [ "$tries" -ge 2 ]; then
        echo "$number" >> "$STATE/research-given-up"
        jq -n '{reason: "the reader ran twice and wrote no notes"}' > "$OUT.body"
        status="$(oneiroi_api POST "/v1/residents/$ONEIROI_RESIDENT/research/$number/failed" "$OUT.body" "$OUT")"
        rm -f "$OUT.body"
        say "research #$number said failed; Oneiroi answered $status"
      fi
    fi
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

send() {
  local status number tries url
  lock
  status="$(oneiroi_api GET "/v1/residents/$ONEIROI_RESIDENT/replies" "" "$OUT")"
  [ "$status" = 200 ] || { say "Oneiroi answered $status to the replies"; return 0; }
  touch "$STATE/given-up"
  # Only what a standing sink serves (xenia#19): a reply whose route's
  # profile is revoked waits, as one not yet approved does.
  # Against an Oneiroi without routes (`registry` false), every approved one.
  jq '{registry: ((.routes // []) | length > 0),
       served: [(.routes // [])[] | select(.direction == "sink" and .state == "ready" and .runner == "send") | .pending[].number]}' \
    "$WORK/routes.json" > "$WORK/servable.json" 2>/dev/null || echo '{"registry": false, "served": []}' > "$WORK/servable.json"
  jq --rawfile gone "$STATE/given-up" --slurpfile s "$WORK/servable.json" \
    '($gone | split("\n")) as $g
     | [.[] | select((.number | tostring) as $n | ($g | index([$n])) == null)
            | select(.number as $num | ($s[0].registry | not) or ($s[0].served | index([$num])) != null)
            | {number, platform, account, thread, to, in_reply_to, text}]' \
    "$OUT" > "$WORK/outbox.json" || return 0
  [ "$(jq length "$WORK/outbox.json")" -gt 0 ] || return 0
  rm -f "$WORK/sent.json"

  model send "Read(/work/outbox.json),Edit(/work/sent.json),$(browser write)$([ -n "$GMAIL_STANDS" ] && echo ,mcp__claude_ai_Gmail__reply)" ||
    say "the send run ended badly"

  # Each reply the run says it sent is marked sent with where it is now;
  # one it did not is tried again later, up to ATTEMPTS times.
  for number in $(jq -r '.[].number' "$WORK/outbox.json"); do
    url="$(jq -r --argjson n "$number" '[.[]? | select(.number == $n)][0].url // empty' "$WORK/sent.json" 2>/dev/null)"
    if jq -e --argjson n "$number" 'any(.[]?; .number == $n)' "$WORK/sent.json" > /dev/null 2>&1; then
      jq -n --arg url "$url" 'if $url == "" then {} else {url: $url} end' > "$OUT.body"
      status="$(oneiroi_api POST "/v1/residents/$ONEIROI_RESIDENT/replies/$number/sent" "$OUT.body" "$OUT")"
      say "reply #$number sent; Oneiroi answered $status"
      rm -f "$OUT.body"
    else
      tries="$(( $(tries_of "$number" "$STATE/tries") + 1 ))"
      echo "$number" >> "$STATE/tries"
      say "reply #$number not sent (try $tries of $ATTEMPTS)"
      [ "$tries" -lt "$ATTEMPTS" ] || { echo "$number" >> "$STATE/given-up"; say "reply #$number left for the witness"; }
    fi
  done
}

# Presence (xenia#20): the likes, comments and restacks the witness
# approved, each once its jittered release has come, sent from his own
# signed-in profile by lib/presence_send.cjs, from the origin that owns
# each, exactly as Oneiroi handed it: no model touches the words. What
# Substack refuses is failed with its answer; what never reached it is
# tried again, up to ATTEMPTS times.
presence() {
  local status number reason url tries
  lock
  status="$(oneiroi_api GET "/v1/residents/$ONEIROI_RESIDENT/reader/presence" "" "$WORK/presence.json")"
  [ "$status" = 200 ] || { say "Oneiroi answered $status to presence"; return 0; }
  [ "$(jq length "$WORK/presence.json")" -gt 0 ] || return 0
  [ -d "$READER/node/node_modules/playwright-core" ] ||
    { say "presence needs playwright-core: run install.sh again"; return 0; }
  node "$KIT/lib/presence_send.cjs" "$WORK/presence.json" "$READER/browser-profile" > "$WORK/presence-sent.json" ||
    { say "the presence send ended badly"; return 0; }

  for number in $(jq -r '.[].number' "$WORK/presence-sent.json"); do
    if jq -e --argjson n "$number" 'any(.[]; .number == $n and .ok)' "$WORK/presence-sent.json" > /dev/null; then
      url="$(jq -r --argjson n "$number" '[.[] | select(.number == $n)][0].url // empty' "$WORK/presence-sent.json")"
      jq -n --arg url "$url" 'if $url == "" then {} else {url: $url} end' > "$OUT.body"
      status="$(oneiroi_api POST "/v1/residents/$ONEIROI_RESIDENT/reader/presence/$number/sent" "$OUT.body" "$OUT")"
      say "interaction #$number sent; Oneiroi answered $status"
    else
      reason="$(jq -r --argjson n "$number" '[.[] | select(.number == $n)][0].reason // "not sent"' "$WORK/presence-sent.json")"
      tries="$(( $(tries_of "p$number" "$STATE/presence-tries") + 1 ))"
      echo "p$number" >> "$STATE/presence-tries"
      # Substack's own refusal is final; a send that never reached it is tried again.
      if jq -e --argjson n "$number" 'any(.[]; .number == $n and .status != null)' "$WORK/presence-sent.json" > /dev/null ||
         [ "$tries" -ge "$ATTEMPTS" ]; then
        jq -n --arg r "$reason" '{reason: $r}' > "$OUT.body"
        status="$(oneiroi_api POST "/v1/residents/$ONEIROI_RESIDENT/reader/presence/$number/failed" "$OUT.body" "$OUT")"
        say "interaction #$number failed ($reason); Oneiroi answered $status"
      else
        say "interaction #$number not sent (try $tries of $ATTEMPTS): $reason"
      fi
    fi
    rm -f "$OUT.body"
  done
}

# The writing gate (seshat#42): a piece her witness approved is typed into
# a new Substack post and left a draft; he presses Publish himself. A
# drafted piece is watched until it is live, and its public URL goes back
# to Oneiroi, which writes it into the piece. Draft-first by the
# witness's and her call: a post is public under her name.
publish() {
  local status path url
  [ -n "${SUBSTACK_PUBLICATION:-}" ] ||
    { say "no SUBSTACK_PUBLICATION in reader.conf; the approved writing waits"; return 0; }
  lock
  status="$(oneiroi_api GET "/v1/residents/$ONEIROI_RESIDENT/reader/pieces" "" "$OUT")"
  [ "$status" = 200 ] || { say "Oneiroi answered $status to the pieces"; return 0; }
  jq --arg pub "${SUBSTACK_PUBLICATION%/}" '{publication: $pub, to_draft, to_watch}' "$OUT" > "$WORK/pieces.json" || return 0
  [ "$(jq '(.to_draft | length) + (.to_watch | length)' "$WORK/pieces.json")" -gt 0 ] || return 0
  rm -f "$WORK/drafted.json" "$WORK/published.json"

  model publish "Read(/work/pieces.json),Edit(/work/drafted.json),Edit(/work/published.json),$(browser write)" ||
    say "the publish run ended badly"

  for kind in drafted published; do
    [ -r "$WORK/$kind.json" ] || continue
    jq -c '.[]? | select((.path | type == "string") and (.url | type == "string"))' "$WORK/$kind.json" 2>/dev/null |
      while read -r item; do
        path="$(jq -r .path <<<"$item")"
        printf '%s' "$item" > "$OUT.body"
        status="$(oneiroi_api POST "/v1/residents/$ONEIROI_RESIDENT/reader/pieces/$kind" "$OUT.body" "$OUT")"
        say "$path $kind; Oneiroi answered $status"
        rm -f "$OUT.body"
      done
  done
}

scrape() {
  local since count status
  lock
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
login() {
  local key="${1:-substack}" profile origin
  if [ "$key" = substack ]; then
    profile="$READER/browser-profile"
    origin="https://substack.com/sign-in"
  else
    setup && sites
    profile="$READER/$(jq -r --arg k "$key" '[.profiles[] | select(.key == $k) | .browser][0] // empty' "$WORK/routes.json")"
    origin="$(jq -r --arg k "$key" '[.profiles[] | select(.key == $k) | .origin][0] // empty' "$WORK/routes.json")"
    [ -n "$origin" ] && [ "$profile" != "$READER/" ] || { say "no profile $key with an origin on Oneiroi"; exit 0; }
  fi
  mkdir -p "$profile"
  # Under WSL2 it is Chrome for Linux in the distro, shown through WSLg,
  # the one the headless runs use; Windows' Chrome is never driven
  # (xenia#21). ONEIROI_PLATFORM names the shape, else the kernel does.
  local platform="${ONEIROI_PLATFORM:-}"
  [ -n "$platform" ] || { [ "$(uname -s)" = Darwin ] && platform=mac || platform=wsl; }
  if [ "$platform" = mac ]; then
    say "opening Chrome on the $key profile: sign in, then quit Chrome (Cmd-Q)"
    open -na "Google Chrome" --args --user-data-dir="$profile" --no-first-run "$origin"
  else
    login_wsl "$key" "$profile" "$origin"
  fi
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

# A process still running: listed, and not a zombie waiting to be reaped.
alive() {
  local stat
  stat="$(ps -o stat= -p "$1" 2>/dev/null)"
  [ -n "$stat" ] && [ "${stat#Z}" = "$stat" ]
}

# Under WSL2 the success line is printed only once the Chrome this
# started held the profile itself and then exited 0 (xenia#21). Every
# other ending is said for what it is, with its own exit: 2 no Chrome
# for Linux, 3 a Chrome already on the profile, 4 no window from WSLg,
# 5 its own Chrome ended badly, 6 its Chrome never seen holding the
# profile. It takes no run lock and never touches a Chrome it did not
# start. Chrome's output, both streams, is kept in work/login-<key>.log.
login_wsl() {
  local key="$1" profile="$2" origin="$3" chrome holder log child status
  local check="check that DISPLAY or WAYLAND_DISPLAY is set, that GUI apps are not turned off in .wslconfig, and run wsl --update"
  chrome="$(command -v google-chrome || command -v google-chrome-stable || true)"
  [ -n "$chrome" ] || { say "Chrome for Linux is not installed in this distro; the reader's runs need it too: install google-chrome-stable"; exit 2; }
  if [ -z "${DISPLAY:-}" ] && [ -z "${WAYLAND_DISPLAY:-}" ]; then
    say "WSLg cannot show a window: neither DISPLAY nor WAYLAND_DISPLAY is set, so Chrome was not started; $check"
    exit 4
  fi
  holder="$(profile_holder "$profile")"
  if [ -n "$holder" ]; then
    say "a Chrome is already open on the $key profile, so no new window was opened: close that Chrome and run login again"
    exit 3
  fi
  mkdir -p "$READER/work"
  log="$READER/work/login-$key.log"
  say "opening Chrome on the $key profile through WSLg: sign in, then close the window"
  "$chrome" --user-data-dir="$profile" --no-first-run "$origin" > "$log" 2>&1 &
  child=$!
  # Wait for its own Chrome to take hold of the profile, or to end first.
  # A Chrome that ends first never held it: it handed the address to one
  # already there, or it could not start.
  local bound="${ONEIROI_READER_LOGIN_HOLD_SECONDS:-30}" ticks=0 held=""
  while alive "$child"; do
    [ "$(profile_holder "$profile")" = "$child" ] && { held=yes; break; }
    ticks=$((ticks + 1))
    [ "$ticks" -eq $((bound * 10)) ] &&
      say "Chrome has not taken hold of the $key profile after ${bound}s, so login cannot tell its window is its own; it waits for it and claims nothing unless it does"
    sleep 0.1
  done
  if [ -n "$held" ]; then
    wait "$child"; status=$?
    if [ "$status" -eq 0 ]; then
      say "the window is closed; the $key profile keeps whatever you signed in to"
      return 0
    fi
    say "Chrome ended with status $status; login cannot tell whether the sign-in was saved: run login again to see (Chrome's output is in $log)"
    exit 5
  fi
  wait "$child"; status=$?
  holder="$(profile_holder "$profile")"
  if grep -q "Opening in existing browser session" "$log" 2>/dev/null || { [ -n "$holder" ] && [ "$holder" != "$child" ]; } ||
    { [ "$status" -eq 0 ] && [ "$ticks" -lt $((bound * 10)) ]; }; then
    say "a Chrome is already open on the $key profile, so no new window was opened: close that Chrome and run login again"
    exit 3
  fi
  if [ "$ticks" -lt $((bound * 10)) ]; then
    say "Chrome could not open a window (status $status); WSLg may not be showing windows: $check. The last lines Chrome wrote (all of it is in $log):"
    tail -n 5 "$log" | sed 's/^/  /'
    exit 4
  fi
  say "Chrome ended with status $status and login never saw it hold the $key profile; it cannot tell whether the sign-in was saved: run login again to see (Chrome's output is in $log)"
  exit 6
}

case "${1:-}" in
  login) login "${2:-}" ;;
  wait) setup && sites && wait_for_work ;;
  send) setup && sites && send ;;
  scrape) setup && sites && scrape ;;
  research) setup && sites && research ;;
  fetch) setup && fetch ;;
  digest) setup && sites && digest ;;
  publish) setup && sites && publish ;;
  route) setup && route ;;
  presence) setup && presence ;;
  *) echo "usage: reader.sh wait|send|scrape|research|fetch|digest|publish|route|presence|login [profile]" >&2; exit 2 ;;
esac
