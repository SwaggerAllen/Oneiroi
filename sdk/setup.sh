#!/usr/bin/env bash
# Oneiroi on your computer, a Mac or WSL2 on Windows, for one resident,
# the same steps for the first or the fifth (dioscuri#8, dioscuri#13; the
# witness, 2026-11-16: "setting up one resident vs setting up two would
# ideally have identical steps"). Served by Oneiroi
# at /setup.sh with its own address filled in; the client's Connections
# screen gives the command with the resident's slug and id:
#
#   bash <(curl -fsSL <oneiroi>/setup.sh) writer --slug <slug> --resident <id>
#   bash <(curl -fsSL <oneiroi>/setup.sh) coder --runtime <claude-code|codex> \
#     [--role primary|secondary] --slug <slug> --resident <id>
#   bash <(curl -fsSL <oneiroi>/setup.sh) reader --slug <slug> --resident <id> \
#     [--substack <handle>] [--email <address>]
#   bash <(curl -fsSL <oneiroi>/setup.sh) runner --slug <slug> --resident <id>
#
# Downloads the kit (the Claude Code plugin, its marketplace, the reader,
# the runner) from the same Oneiroi into ~/.oneiroi/kit, then runs the
# one asked for:
#
#   writer  her writing room, ~/Oneiroi/<slug>-writing, under her own
#           Claude Code configuration (~/.claude-<slug>): sdk/claude-code/writer.sh
#   coder   her coder, ~/Oneiroi/<slug>-code, with the shell and the
#           files, one runtime at a time, each with a home for when it is
#           primary and a worker home for when it is secondary, its
#           launcher, oneiroi-delegate and the truss daemon (dioscuri#15
#           to #18): sdk/coder/setup-coder.sh. There is no default
#           runtime: without --runtime it writes nothing and lists them.
#   reader  her reader, ~/.oneiroi/readers/<slug>, with its own jobs:
#           sdk/reader/install.sh
#   runner  her runner, ~/.oneiroi/runners/<slug>, taking her turns on
#           this computer's Claude subscription (dioscuri#12): sdk/runner/install.sh
#
# The command is the same on both machines; the script finds which it is
# on and says so (dioscuri#13): a Darwin kernel is a Mac (launchd jobs),
# a Linux kernel with a WSL marker and WSL2 in its release is WSL2
# (systemd user units, dioscuri#14). WSL1, Linux outside WSL and native
# Windows are refused, as is a reader or a runner under WSL2 with no
# systemd user session, before anything is downloaded or written.
# ONEIROI_PLATFORM=mac|wsl forces the shape and skips the detection (tests
# and CI); under wsl it also skips the session check, and says so.
#
# The token is asked for without echo when it is needed (the one shown
# on Connections), or taken from ONEIROI_TOKEN; never an argument.
set -euo pipefail

URL="${ONEIROI_URL:-__ONEIROI_URL__}"
URL="${URL%/}"

die() {
  echo "setup.sh: $*" >&2
  exit 2
}

what="${1:-}"
[ $# -gt 0 ] && shift
SLUG="" RESIDENT="" SUBSTACK="" EMAIL="" RUNTIME="" ROLE=""
RUNTIMES="claude-code codex"
while [ $# -gt 0 ]; do
  case "$1" in
    --runtime) RUNTIME="$2"; shift 2 ;;
    --role) ROLE="$2"; shift 2 ;;
    --slug) SLUG="$2"; shift 2 ;;
    --resident) RESIDENT="$2"; shift 2 ;;
    --substack) SUBSTACK="$2"; shift 2 ;;
    --email) EMAIL="$2"; shift 2 ;;
    *) die "unknown option $1" ;;
  esac
done

case "$what" in writer | coder | reader | runner) ;; *) die "say writer, coder, reader or runner first" ;; esac
if [ "$what" = coder ]; then
  # No default runtime (dioscuri#16): name one, and nothing is written until then.
  case " $RUNTIMES " in
    *" $RUNTIME "*) [ -n "$RUNTIME" ] || die "coder needs --runtime, one of: $RUNTIMES (nothing was written)" ;;
    *) die "coder needs --runtime, one of: $RUNTIMES (nothing was written)" ;;
  esac
  case "$ROLE" in "" | primary | secondary) ;; *) die "--role is primary or secondary" ;; esac
fi
[ -n "$SLUG" ] && [ -n "$RESIDENT" ] || die "--slug and --resident are both needed"
printf '%s' "$SLUG" | grep -Eq '^[a-z][a-z0-9-]{1,39}$' || die "--slug is the resident's slug"

# The platform (dioscuri#13), before anything is downloaded or written:
# each refusal names its check.
OVERRIDE="${ONEIROI_PLATFORM:-}"
case "$OVERRIDE" in
  mac | wsl) PLATFORM="$OVERRIDE" ;;
  "")
    kernel="$(uname -s 2> /dev/null || echo unknown)"
    case "$kernel" in
      Darwin) PLATFORM=mac ;;
      Linux)
        release="$(uname -r 2> /dev/null || echo unknown)"
        # WSL1 sets both markers too, so they say WSL, not WSL2.
        if [ -n "${WSL_DISTRO_NAME:-}" ] ||
          compgen -G "${ONEIROI_BINFMT_DIR:-/proc/sys/fs/binfmt_misc}/WSLInterop*" > /dev/null; then
          case "$release" in
            *WSL2*) PLATFORM=wsl ;;
            *-Microsoft) die "WSL1 found (kernel $release); WSL2 is required: wsl --set-version <distro> 2 from Windows" ;;
            *) die "WSL found, but its kernel release ($release) does not say WSL2, as WSL1's and a custom kernel's do not; WSL2 is required. If this is WSL2 on a kernel of your own, set ONEIROI_PLATFORM=wsl" ;;
          esac
        else
          die "Linux outside WSL found (kernel $release): Oneiroi sets up on a Mac or under WSL2 on Windows"
        fi
        ;;
      MINGW* | MSYS* | CYGWIN* | Windows_NT) die "native Windows found ($kernel): run this in a WSL2 shell" ;;
      *) die "$kernel found: Oneiroi sets up on a Mac or under WSL2 on Windows" ;;
    esac
    ;;
  *) die "ONEIROI_PLATFORM is mac or wsl, not $OVERRIDE" ;;
esac
case "$PLATFORM" in
  mac) echo "platform: mac (launchd)${OVERRIDE:+, from ONEIROI_PLATFORM}" ;;
  wsl) echo "platform: wsl2 (systemd --user)${OVERRIDE:+, from ONEIROI_PLATFORM}" ;;
esac
# The reader's and the runner's jobs are systemd user units under WSL2,
# so a user session must answer; the writer and the coder install no job.
if [ "$PLATFORM" = wsl ] && { [ "$what" = reader ] || [ "$what" = runner ]; }; then
  if [ -n "$OVERRIDE" ]; then
    echo "session check skipped: ONEIROI_PLATFORM=wsl"
  else
    systemctl --user show-environment > /dev/null 2>&1 ||
      die "no systemd user session (systemctl --user show-environment failed): the $what runs as a systemd user unit; put [boot] systemd=true in /etc/wsl.conf, run wsl --shutdown from Windows and open this shell again"
  fi
fi
needed="curl tar jq claude"
if [ "$what" = coder ]; then
  # tmux holds a Claude Code primary for the daemon's wake (dioscuri#16,
  # dioscuri#19); a Codex primary runs in a plain terminal and needs
  # none. Under Linux socat is the hooks' way to the daemon's socket, and
  # Claude Code's sandbox needs it and bubblewrap, or it turns itself off
  # with only a warning (Gate B).
  needed="curl tar jq git openssl"
  case "$RUNTIME" in claude-code) needed="$needed tmux claude" ;; codex) needed="$needed codex" ;; esac
  if [ "$PLATFORM" = wsl ]; then
    needed="$needed socat"
    [ "$RUNTIME" = claude-code ] && needed="$needed bwrap"
  fi
fi
for tool in $needed; do
  command -v "$tool" > /dev/null || die "$tool is needed and is not on PATH"
done

# The kit, fresh from this Oneiroi each time: what it runs is what it serves.
KIT="${ONEIROI_KIT_DIR:-$HOME/.oneiroi/kit}"
mkdir -p "$KIT.new"
curl -fsSL "$URL/setup/kit.tar.gz" | tar -xz -C "$KIT.new" || die "the kit did not download from $URL"
[ -f "$KIT.new/sdk/claude-code/install.sh" ] || die "the kit from $URL is not whole"
rm -rf "$KIT.old"
[ -d "$KIT" ] && mv "$KIT" "$KIT.old"
mv "$KIT.new" "$KIT"
rm -rf "$KIT.old"

case "$what" in
  writer)
    room="${ONEIROI_ROOMS_DIR:-$HOME/Oneiroi}/$SLUG-writing"
    exec bash "$KIT/sdk/claude-code/writer.sh" "$room" "$SLUG" "$RESIDENT" "$URL"
    ;;
  coder)
    [ -f "$KIT/sdk/coder/setup-coder.sh" ] || die "the kit from $URL has no coder per runtime yet"
    exec bash "$KIT/sdk/coder/setup-coder.sh" --runtime "$RUNTIME" ${ROLE:+--role "$ROLE"} \
      --slug "$SLUG" --resident "$RESIDENT" --url "$URL" --platform "$PLATFORM"
    ;;
  reader)
    ONEIROI_PLATFORM="$PLATFORM" exec bash "$KIT/sdk/reader/install.sh" --name "$SLUG" --url "$URL" --resident "$RESIDENT" \
      --substack "$SUBSTACK" --email "$EMAIL"
    ;;
  runner)
    [ -f "$KIT/sdk/runner/install.sh" ] || die "the kit from $URL has no runner yet"
    ONEIROI_PLATFORM="$PLATFORM" exec bash "$KIT/sdk/runner/install.sh" --name "$SLUG" --url "$URL" --resident "$RESIDENT"
    ;;
esac
