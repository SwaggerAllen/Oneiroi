#!/usr/bin/env bash
# Installs Oneiroi's runner on a Mac for one resident (dioscuri#12; see
# README.md). Oneiroi's setup.sh runs it for you:
#
#   setup.sh runner --slug <her slug> --resident <id>
#   install.sh --name <her slug> --url https://oneiroi.onrender.com --resident <id> [--dir <folder>]
#
# The token is her runner adapter's (brain#155), issued once, asked for
# without echo (or ONEIROI_TOKEN) and kept in
# ~/.config/oneiroi/runners/<slug>/runner.json, readable by you alone.
# This writes:
#
#   ~/.oneiroi/runners/<slug>        the kit, its log and `work/`, the
#                                    empty folder every run works in
#   ~/.config/oneiroi/runners/<slug> runner.conf, runner.json (the token)
#                                    and mcp.json (the platform's MCP
#                                    server, with the token): outside the
#                                    folder runs work in, and beyond the
#                                    tools a run is allowed
#   ~/.claude-<slug>-runner          the runner's own Claude Code
#                                    configuration: no plugin, no hook
#
# and one launch agent, kept alive, which it does not load: the last
# lines it prints are the command that does, and the one-time sign-in
# that puts the witness's subscription in that configuration.
set -euo pipefail

KIT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DIR="" NAME="" URL="" RESIDENT=""

while [ $# -gt 0 ]; do
  case "$1" in
    --url) URL="$2"; shift 2 ;;
    --resident) RESIDENT="$2"; shift 2 ;;
    --dir) DIR="$2"; shift 2 ;;
    --name) NAME="$2"; shift 2 ;;
    *) echo "unknown option $1" >&2; exit 2 ;;
  esac
done

[ -n "$URL" ] && [ -n "$RESIDENT" ] || { echo "--url and --resident are required" >&2; exit 2; }
[ -n "$NAME" ] || { echo "--name is required: the resident's slug" >&2; exit 2; }
printf '%s' "$NAME" | grep -Eq '^[a-z][a-z0-9-]{1,39}$' ||
  { echo "--name is the resident's slug: lowercase letters, digits and hyphens" >&2; exit 2; }
URL="${URL%/}"
# Not under ~/Documents, ~/Desktop or ~/Downloads: macOS keeps those from
# a launchd job (the reader's first install, 2026-11-04).
DIR="${DIR:-${ONEIROI_RUNNERS_DIR:-$HOME/.oneiroi/runners}/$NAME}"
CFG="${ONEIROI_RUNNER_CONFIG_ROOT:-$HOME/.config/oneiroi/runners}/$NAME"
CLAUDE_CFG="${ONEIROI_RUNNER_CLAUDE_CONFIG:-$HOME/.claude-$NAME-runner}"
AGENTS="${ONEIROI_LAUNCH_AGENTS:-$HOME/Library/LaunchAgents}"
LABEL="io.oneiroi.runner.$NAME"
command -v jq > /dev/null || { echo "jq is not on PATH" >&2; exit 2; }
command -v claude > /dev/null || { echo "claude is not on PATH" >&2; exit 2; }

# The token: kept from an install before, or taken now, and written
# where only you can read it.
if [ ! -s "$CFG/runner.json" ]; then
  token="${ONEIROI_TOKEN:-}"
  if [ -z "$token" ]; then
    [ -t 0 ] || { echo "no token: set ONEIROI_TOKEN or run this in a terminal" >&2; exit 2; }
    read -r -s -p "Her runner's token (shown once on Connections): " token
    echo
  fi
  [ -n "$token" ] || { echo "no token given" >&2; exit 2; }
  mkdir -p "$CFG"
  chmod 700 "$CFG"
  (umask 077 && printf '%s' "$token" | jq -R '{token: .}' > "$CFG/runner.json")
fi
token="$(jq -r '.token' "$CFG/runner.json")"

mkdir -p "$DIR"/{bin,log,work} "$AGENTS" "$CLAUDE_CFG"
cp "$KIT/bin/runner.sh" "$DIR/bin/runner.sh"
chmod +x "$DIR/bin/runner.sh"
printf '%s\n' "$CFG" > "$DIR/.config-dir"

umask 077
cat > "$CFG/runner.conf" <<EOF
ONEIROI_URL=$URL
ONEIROI_RESIDENT=$RESIDENT
RUNNER_SLUG=$NAME
RUNNER_BACKEND=claude-code
RUNNER_CLAUDE_CONFIG=$CLAUDE_CFG
RUNNER_WORK=$DIR/work
EOF
# The platform's MCP server, and no other (`--strict-mcp-config`): her
# tools, under her runner token, named mcp__oneiroi__*.
jq -n --arg url "$URL/mcp" --arg auth "Bearer $token" \
  '{mcpServers: {oneiroi: {type: "http", url: $url, headers: {Authorization: $auth}}}}' \
  > "$CFG/mcp.json"
umask 022

# The runner's Claude Code settings: no plugin (the Oneiroi plugin's
# hooks would assemble her context a second time, and its MCP server
# would want a brain token), no hook, nothing but her tools, and none of
# the tools that reach files, the shell or the web.
jq -n '{enabledPlugins: {"oneiroi@oneiroi": false},
        disableAllHooks: true,
        permissions: {allow: ["mcp__oneiroi__*"],
                      deny: ["Bash", "Edit", "Write", "Read", "Glob", "Grep", "NotebookEdit",
                             "WebFetch", "WebSearch", "Task"]}}' > "$CLAUDE_CFG/settings.json"

# launchd runs with a bare PATH: give it the one claude and jq are on.
PATHS="$(dirname "$(command -v claude)"):$(dirname "$(command -v jq)"):/usr/local/bin:/opt/homebrew/bin:/usr/bin:/bin:/usr/sbin:/sbin"

cat > "$AGENTS/$LABEL.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>$LABEL</string>
  <key>ProgramArguments</key>
  <array><string>/bin/bash</string><string>$DIR/bin/runner.sh</string><string>run</string></array>
  <key>EnvironmentVariables</key>
  <dict><key>PATH</key><string>$PATHS</string><key>HOME</key><string>$HOME</string><key>ONEIROI_RUNNER_CONFIG</key><string>$CFG</string></dict>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><true/>
  <key>ThrottleInterval</key><integer>30</integer>
  <key>StandardOutPath</key><string>$DIR/log/runner.log</string>
  <key>StandardErrorPath</key><string>$DIR/log/runner.log</string>
</dict>
</plist>
EOF

echo "Installed the runner in $DIR."
echo "Next: sign in once with the subscription her turns will use:"
echo "  CLAUDE_CONFIG_DIR=$CLAUDE_CFG claude /login"
echo "Then load the job:"
echo "  launchctl load -w $AGENTS/$LABEL.plist"
echo "Her runtime is set to the runner on her settings page; until then the runner only heartbeats."
