#!/usr/bin/env bash
# The WSL2 job shape checked by systemd itself (dioscuri#14), on CI's
# Ubuntu: the runner's and the reader's installers run as `wsl` into a
# fake home, and every unit and timer they write must pass
# `systemd-analyze verify`, and every `OnCalendar=` line
# `systemd-analyze calendar`. The SDK's ExUnit tests assert what the files
# say; only systemd can say a unit is one it would load.
#
# The form: the offline `systemd-analyze verify` over the files, with the
# fake home's paths present, never `--user verify`: `--user` starts a test
# user manager, which wants the user's runtime directory and refuses
# without it ("Failed to lookup RuntimeDirectory path", on systemd 255 in
# Ubuntu 24.04 with no session), and CI's runner cannot be counted on to
# have one. The offline form loads the same unit parser with no manager.
# It exits 0 on a setting it cannot parse, printing a warning and ignoring
# the line, so any output about these files is a refusal here.
#
# The check is proven by breaking it (conventions §9): a unit with a
# setting systemd cannot parse and a calendar line it cannot read must
# each fail, or this script fails.
#
#   bash sdk/test/systemd_units.sh
set -euo pipefail

SDK="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
command -v systemd-analyze > /dev/null || { echo "systemd-analyze is not on PATH" >&2; exit 2; }
command -v jq > /dev/null || { echo "jq is not on PATH" >&2; exit 2; }

systemd-analyze --version | head -1
ROOT="$(mktemp -d)"
trap 'rm -rf "$ROOT"' EXIT
HOME_DIR="$ROOT/home"
UNITS="$ROOT/units"
BIN="$ROOT/bin"
TOKEN="tok-UNITS-NEVER-IN-A-JOB-FILE"
mkdir -p "$HOME_DIR" "$UNITS" "$BIN"
# `claude` answers, `npm` declines: nothing reaches the network.
printf '#!/bin/sh\nexit 0\n' > "$BIN/claude"
printf '#!/bin/sh\nexit 1\n' > "$BIN/npm"
chmod +x "$BIN/claude" "$BIN/npm"

install() {
  env HOME="$HOME_DIR" PATH="$BIN:$PATH" ONEIROI_PLATFORM=wsl ONEIROI_JOB_DIR="$UNITS" \
    ONEIROI_TOKEN="$TOKEN" bash "$SDK/$1/install.sh" --name lily --url https://oneiroi.test \
    --resident res-1 > /dev/null 2>&1 || { echo "the $1 installer failed" >&2; exit 1; }
}
install runner
install reader

expected="oneiroi-reader-lily-scrape.service oneiroi-reader-lily-scrape.timer oneiroi-reader-lily-wait.service oneiroi-reader-lily-wait.timer oneiroi-runner-lily.service"
found="$(cd "$UNITS" && ls | sort | tr '\n' ' ' | sed 's/ $//')"
[ "$found" = "$expected" ] || { echo "units written: $found; expected: $expected" >&2; exit 1; }
if grep -rq "$TOKEN" "$UNITS"; then echo "the token is in a unit" >&2; exit 1; fi

# Only what verify says of these files counts: it loads the host's own
# units too, and CI's image warns of some of them (`CPUAccounting=` on
# 2026-12-06), which says nothing of ours. Its exit status counts whole.
verify() {
  local out rc=0
  out="$(cd "$1" && systemd-analyze verify --man=no ./*.service ./*.timer 2>&1)" || rc=$?
  printf '%s\n' "$out" | grep -F -e "$1/" -e "oneiroi-" || true
  return "$rc"
}

calendars() {
  local ok=0 line
  while IFS= read -r line; do
    systemd-analyze calendar "${line#OnCalendar=}" > /dev/null 2>&1 || { echo "calendar refused: $line"; ok=1; }
  done < <(grep -h '^OnCalendar=' "$1"/*.timer)
  return "$ok"
}

if ! out="$(verify "$UNITS")" || [ -n "$out" ]; then
  echo "systemd-analyze verify refused the units:" >&2
  echo "$out" >&2
  exit 1
fi
[ "$(cat "$UNITS"/*.timer | grep -c '^OnCalendar=')" = 2 ] ||
  { echo "the scrape timer carries two OnCalendar= lines" >&2; exit 1; }
calendars "$UNITS" || exit 1
echo "verified: $found"

# The probe: one unit broken, each check must refuse it.
BROKEN="$ROOT/broken"
cp -R "$UNITS" "$BROKEN"
sed -i.bak 's/^Restart=always$/Restart=sometimes/' "$BROKEN/oneiroi-runner-lily.service"
sed -i.bak 's/^OnCalendar=\*-\*-\* 21:30:00$/OnCalendar=*-*-* 25:61:00/' "$BROKEN/oneiroi-reader-lily-scrape.timer"
rm -f "$BROKEN"/*.bak
if out="$(verify "$BROKEN")" && [ -z "$out" ]; then
  echo "the probe: verify passed a unit with Restart=sometimes" >&2
  exit 1
fi
if calendars "$BROKEN" > /dev/null; then
  echo "the probe: calendar passed 25:61:00" >&2
  exit 1
fi
echo "the probe: a malformed unit and a malformed calendar line are refused"
