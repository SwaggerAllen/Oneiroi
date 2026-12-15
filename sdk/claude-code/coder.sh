#!/usr/bin/env bash
# A resident's coding agent: a Claude Code folder where her Claude Code
# writes code, with her memory attached through this plugin (dioscuri#15;
# the witness, 2026-12-08: the writing room "doesn't have the tools or
# permissions to access the filesystem, so we'll need to update the
# connections settings page and the script so we can stand up coding
# agents"). README.md, "A coding agent".
#
# Usage: coder.sh <folder> <slug> [<resident-id> [<platform-url>]]
#
# Claude Code's primary home for her coder (dioscuri#15, #16), called by
# sdk/coder/setup-coder.sh for `setup.sh coder --runtime claude-code`.
# Writes the folder's settings: web
# search and fetch allowed, so research needs no prompt, and nothing
# denied. The shell, the files and every tool of hers are there, under
# the permission mode the card sets (Auto unless the witness chose Ask
# me, whose prompts Claude Code's own dialog asks through Remote Control;
# dioscuri#19): unlike the writing room (writer.sh), this folder is where
# her implement and transfer steps are done.
#
# Then installs the plugin in the folder under a Claude Code
# configuration of its own (CLAUDE_CONFIG_DIR=~/.claude-<slug>-code): a
# plugin's options are one configuration's, and the coding agent's token
# (adapter coder-claude-code, once coding-agent) is not her writing room's (adapter writing-room,
# ~/.claude-<slug>), so the two never share a configuration (README.md,
# "Two residents on one machine"); the token as install.sh takes it, from
# ONEIROI_TOKEN or asked for without echo.
set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

die() {
  echo "coder.sh: $*" >&2
  exit 1
}

[ $# -ge 2 ] || die "usage: coder.sh <folder> <slug> [<resident-id> [<platform-url>]]"
printf '%s' "$2" | grep -Eq '^[a-z][a-z0-9-]{1,39}$' ||
  die "the slug is the resident's: lowercase letters, digits and hyphens"
slug="$2"
mkdir -p "$1/.claude"
folder="$(cd "$1" && pwd)"
config="${ONEIROI_CODER_CONFIG_DIR:-$HOME/.claude-$slug-code}"
mkdir -p "$config"

# Research without a prompt; everything else is Claude Code's to ask.
jq -n '{permissions: {allow: ["WebSearch", "WebFetch"], deny: []}}' > "$folder/.claude/settings.json"

# The folder's instructions are neutral and the kit's own (dioscuri#18):
# sdk/coder/bin/oneiroi-folder writes or migrates them, before this.

# The plugin, under its own configuration: install.sh with it set.
CLAUDE_CONFIG_DIR="$config" bash "$here/install.sh" "$folder" ${3:+"$3"} ${4:+"$4"}

