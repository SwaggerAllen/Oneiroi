#!/usr/bin/env bash
# Her coder, one runtime at a time (dioscuri#16 to #18): what
# `setup.sh coder --runtime <name>` runs once the kit is down.
#
# Usage: setup-coder.sh --runtime <claude-code|codex> [--role primary|secondary]
#                       --slug <slug> --resident <id> --url <oneiroi> --platform <mac|wsl>
#
# 1. The folder, ~/Oneiroi/<slug>-code, shared by every runtime: its
#    AGENTS.md and CLAUDE.md neutral (oneiroi-folder; a hand-edited file
#    carrying the identity marker stops setup here, before anything else
#    is written).
# 2. The token (adapter coder-<runtime>, from Connections), from
#    ONEIROI_TOKEN or asked for without echo, kept 0600 in
#    ~/.config/oneiroi/coders/<slug>/ (0700), beside coder.json (the
#    address, the resident and the folder: nothing secret).
# 3. Both homes of this runtime: the primary's, with the hooks, the MCP
#    server and the token from the launcher (Claude Code: the plugin under
#    ~/.claude-<slug>-code; Codex: config.toml and hooks.json under
#    ~/.codex-<slug>-code), and the worker home a secondary run uses
#    (~/.claude-<slug>-worker, ~/.codex-<slug>-worker): no token, no MCP
#    server, no plugin, no instructions file, no session-start hook, the
#    runtime's own memory and goals off, and only the attempt recorder
#    and the permission relay, its sandbox denying reads of the coders'
#    tokens, the daemon's token and the primary homes. Another runtime's
#    homes are never touched.
# 4. The launcher (~/.local/bin/oneiroi-<runtime>) and oneiroi-delegate.
# 5. The truss daemon, when the machine has none (truss#3): the release
#    for this machine from this Oneiroi, its SHA-256 checked against the
#    kit's pin, and its job written and never started (launchd on a Mac;
#    a systemd user unit under WSL2 when systemd answers, otherwise the
#    launcher starts it); its configuration lists this coder.
# 6. The roles are the witness's, set in Settings (sunna#218): this only
#    asks the platform which role it records and says whether it agrees.
#
# Every hook's command carries its script's content hash (`--kit <sha>`),
# so a changed script changes the definition and Codex asks for trust
# again (dioscuri#16). The witness trusts Codex's hooks himself, by
# `/hooks`; the bypass is never used.
set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
kit="$(cd "$here/../.." && pwd)"
plugin="$kit/sdk/claude-code"
scripts="$plugin/scripts"

die() {
  echo "setup.sh: $*" >&2
  exit 2
}

runtime="" role="" slug="" resident="" url="" platform=""
while [ $# -gt 0 ]; do
  case "$1" in
    --runtime) runtime="${2:-}" ;;
    --role) role="${2:-}" ;;
    --slug) slug="${2:-}" ;;
    --resident) resident="${2:-}" ;;
    --url) url="${2:-}" ;;
    --platform) platform="${2:-}" ;;
    *) die "unknown option $1" ;;
  esac
  shift 2 || die "$1 needs a value"
done
case "$runtime" in claude-code | codex) ;; *) die "--runtime is claude-code or codex" ;; esac
case "$role" in "" | primary | secondary) ;; *) die "--role is primary or secondary" ;; esac
[ -n "$slug" ] && [ -n "$resident" ] && [ -n "$url" ] || die "--slug, --resident and --url are needed"
url="${url%/}"
version="$(jq -r '.version' "$plugin/.claude-plugin/plugin.json")"

rooms="${ONEIROI_ROOMS_DIR:-$HOME/Oneiroi}"
folder="$rooms/$slug-code"
coders_root="${ONEIROI_CODERS_DIR:-$HOME/.config/oneiroi/coders}"
coders="$coders_root/$slug"
bindir="${ONEIROI_BIN_DIR:-$HOME/.local/bin}"
truss="$HOME/.config/oneiroi/truss"

sha256() {
  if command -v sha256sum > /dev/null 2>&1; then sha256sum | cut -d' ' -f1; else shasum -a 256 | cut -d' ' -f1; fi
}

# A hook's command: the script by its absolute path in the kit, then its
# arguments, then the hash of what it runs (the script and common.sh).
hook_cmd() {
  local script="$1" hash
  shift
  hash="$(cat "$scripts/$script" "$scripts/common.sh" | sha256)"
  printf '"%s"%s --kit %s' "$scripts/$script" "${*:+ $*}" "$hash"
}

# Codex's configuration, written again from its template; the state
# Codex keeps in it (hook and project trust, its own notices: every
# table after the template's last line) is carried over, so a re-run
# keeps the witness's trust. TEMPLATE DEST DENY_LINES.
codex_config() {
  local template="$1" dest="$2" deny="${3:-}" kept=""
  if [ -f "$dest" ]; then
    kept="$(awk 'f; /^# Codex.s own state$/ {f = 1}' "$dest")"
  fi
  mkdir -p "$(dirname "$dest")"
  {
    while IFS= read -r line || [ -n "$line" ]; do
      case "$line" in
        @@DENY@@) printf '%s\n' "$deny" ;;
        *)
          line="${line//@@SLUG@@/$slug}"
          line="${line//@@VERSION@@/$version}"
          line="${line//@@URL@@/$url}"
          printf '%s\n' "$line"
          ;;
      esac
    done < "$template"
    [ -n "$kept" ] && printf '%s\n' "$kept"
  } > "$dest.new"
  mv "$dest.new" "$dest"
}

# What a worker run's sandbox never reads (dioscuri#17; contract §2.4):
# the coders' tokens, the daemon's token, the primary homes. Never the
# daemon's socket.
denied=("$coders_root" "$truss/token" "$HOME/.claude-$slug-code" "$HOME/.codex-$slug-code")

# 1. The folder's instructions; a marked file stops setup before anything else.
set +e
bash "$here/bin/oneiroi-folder" "$folder"
rc=$?
set -e
[ "$rc" = 0 ] || exit "$rc"

# The role this one takes when not named: the first runtime set up is
# primary, a later one secondary (sunna#218); the platform's record,
# which the witness sets, is what counts.
if [ -z "$role" ]; then
  role=primary
  for other in "$coders"/*.token; do
    [ -e "$other" ] || continue
    [ "$(basename "$other" .token)" = "$runtime" ] || role=secondary
  done
fi

# 2. The token and the coder's values.
token="${ONEIROI_TOKEN:-}"
if [ -z "$token" ]; then
  read -r -s -p "Adapter token for coder-$runtime (shown once on Connections): " token
  echo
fi
[ -n "$token" ] || die "the token is needed"
umask 077
mkdir -p "$coders"
chmod 700 "$coders_root" "$coders"
printf '%s\n' "$token" > "$coders/$runtime.token"
chmod 600 "$coders/$runtime.token"
jq -n --arg u "$url" --arg r "$resident" --arg s "$slug" --arg f "$folder" \
  '{url: $u, resident: $r, slug: $s, folder: $f}' > "$coders/coder.json"
umask 022

# 3. The homes.
case "$runtime" in
  claude-code)
    ONEIROI_TOKEN="$token" bash "$plugin/coder.sh" "$folder" "$slug" "$resident" "$url"
    worker="$HOME/.claude-$slug-worker"
    mkdir -p "$worker"
    reads="$(printf '%s\n' "${denied[@]}" | jq -R . | jq -s .)"
    jq -n --argjson paths "$reads" --arg relay "$(hook_cmd permission.sh --runtime claude-code)" '{
      permissions: {deny: ($paths | map("Read(/" + . + "/**)"))},
      sandbox: {enabled: true, failIfUnavailable: true, allowUnsandboxedCommands: false,
                filesystem: {denyRead: $paths}},
      autoMemoryEnabled: false,
      enableAllProjectMcpServers: false,
      hooks: {PermissionRequest: [{hooks: [{type: "command", command: $relay, timeout: 720}]}]}
    }' > "$worker/settings.json"
    ;;
  codex)
    primary="$HOME/.codex-$slug-code"
    codex_config "$here/templates/codex-config.toml" "$primary/config.toml"
    jq -n \
      --arg start "$(hook_cmd session-start.sh 1 1)" --arg turn "$(hook_cmd turn-start.sh)" \
      --arg stop "$(hook_cmd capture.sh)" --arg interrupt "$(hook_cmd interrupt.sh)" \
      --arg end "$(hook_cmd session-end.sh)" --arg attempt "$(hook_cmd attempt.sh)" \
      --arg relay "$(hook_cmd permission.sh --runtime codex)" '
      def one($c; $t): [{hooks: [{type: "command", command: $c, timeout: $t}]}];
      def whole($c): [{hooks: [{type: "command", command: $c, timeout: 30, additionalContextLimit: 0}]}];
      {hooks: {
        SessionStart: [{matcher: "startup|resume|clear|compact|fork",
                        hooks: [{type: "command", command: $start, timeout: 30, additionalContextLimit: 0}]}],
        UserPromptSubmit: whole($turn),
        Stop: one($stop; 30),
        Interrupt: one($interrupt; 3),
        SessionEnd: one($end; 30),
        PostModelRequest: one($attempt; 3),
        PermissionRequest: one($relay; 720)}}' > "$primary/hooks.json"
    worker="$HOME/.codex-$slug-worker"
    deny_lines="$(for p in "${denied[@]}"; do printf '"%s" = "deny"\n' "$p"; done)"
    codex_config "$here/templates/codex-worker-config.toml" "$worker/config.toml" "$deny_lines"
    jq -n --arg attempt "$(hook_cmd attempt.sh)" --arg relay "$(hook_cmd permission.sh --runtime codex)" '
      {hooks: {
        PostModelRequest: [{hooks: [{type: "command", command: $attempt, timeout: 3}]}],
        PermissionRequest: [{hooks: [{type: "command", command: $relay, timeout: 720}]}]}}' > "$worker/hooks.json"
    ;;
esac

# 4. The launcher and the delegating command.
mkdir -p "$bindir"
printf '#!/usr/bin/env bash\nexec "%s" %s "$@"\n' "$here/bin/oneiroi-coder" "$runtime" > "$bindir/oneiroi-$runtime"
printf '#!/usr/bin/env bash\nexec "%s" "$@"\n' "$here/bin/oneiroi-delegate" > "$bindir/oneiroi-delegate"
chmod 755 "$bindir/oneiroi-$runtime" "$bindir/oneiroi-delegate"

# 5. The truss daemon.
umask 077
mkdir -p "$truss"
chmod 700 "$truss"
cfg="$truss/config.json"
[ -f "$cfg" ] || jq -n '{coders: []}' > "$cfg"
jq --arg u "$url" --arg id "$(jq -r '.daemon_id // empty' "$cfg")" --arg new "$(bash -c ". '$scripts/common.sh'; oneiroi_uuid")" \
  --arg m "$(hostname 2>/dev/null || echo machine)" --arg s "$slug" --arg r "$resident" --arg rt "$runtime" '
  .url = $u | .daemon_id = (if $id == "" then $new else $id end) | .machine = (.machine // $m)
  | .coders = ([(.coders // [])[] | select(.slug != $s or .runtime != $rt)] + [{slug: $s, resident: $r, runtime: $rt}])' \
  "$cfg" > "$cfg.new" && mv "$cfg.new" "$cfg"
if [ ! -s "$truss/token" ] && [ -n "${ONEIROI_TRUSS_TOKEN:-}" ]; then
  printf '%s\n' "$ONEIROI_TRUSS_TOKEN" > "$truss/token"
fi
umask 022

truss_note=""
if command -v oneiroi-truss > /dev/null 2>&1 || [ -x "$bindir/oneiroi-truss" ]; then
  truss_note="The truss daemon is installed here already."
else
  case "$(uname -s)-$(uname -m)" in
    Darwin-arm64) target=darwin-arm64 ;;
    Darwin-x86_64) target=darwin-x86_64 ;;
    Linux-x86_64) target=linux-x86_64 ;;
    Linux-aarch64 | Linux-arm64) target=linux-arm64 ;;
    *) target="" ;;
  esac
  pins="${ONEIROI_TRUSS_RELEASES:-$kit/truss/releases.json}"
  pin=""
  rel_version=""
  if [ -n "$target" ] && [ -f "$pins" ]; then
    # The pin, written by the same build that made the binaries this
    # Oneiroi serves, as {"version", "targets": {<target>: <sha256> | null}}
    # (truss#3); a target given as {"sha256"} is read too, a form never
    # written.
    pin="$(jq -r --arg t "$target" '(.targets // .)[$t] | if type == "object" then .sha256 else . end | strings' "$pins" 2> /dev/null || true)"
    rel_version="$(jq -r '.version // "current"' "$pins" 2> /dev/null || echo current)"
  fi
  if [ -z "$target" ]; then
    truss_note="The truss daemon is not installed: no release is built for $(uname -s) $(uname -m)."
  elif [ -z "$pin" ]; then
    truss_note="The truss daemon is not installed: this kit pins no release for $target yet, so wakes and the phone's permission prompts wait for it."
  else
    dl="$(mktemp)"
    # One binary a target, at a path naming its version (truss#3). A
    # download by curl carries no quarantine mark, so macOS runs it
    # unsigned without asking; a browser's download asks once.
    if curl -fsSL "$url/setup/truss/$rel_version/$target" -o "$dl" 2> /dev/null && [ "$(sha256 < "$dl")" = "$pin" ]; then
      dest="$HOME/.oneiroi/truss/$rel_version"
      rm -rf "$dest" && mkdir -p "$dest"
      mv "$dl" "$dest/oneiroi-truss" && chmod 0755 "$dest/oneiroi-truss"
      if [ -x "$dest/oneiroi-truss" ]; then
        ln -sfn "$rel_version" "$HOME/.oneiroi/truss/current"
        ln -sf "$HOME/.oneiroi/truss/current/oneiroi-truss" "$bindir/oneiroi-truss"
        truss_note="Installed the truss daemon $rel_version for $target (its hash checked); it keeps itself at the release this Oneiroi serves."
        jobs="${ONEIROI_JOB_DIR:-}"
        if [ "$platform" = mac ]; then
          jobs="${jobs:-$HOME/Library/LaunchAgents}"
          mkdir -p "$jobs"
          cat > "$jobs/com.oneiroi.truss.plist" << EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>com.oneiroi.truss</string>
  <key>ProgramArguments</key><array><string>$bindir/oneiroi-truss</string></array>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><true/>
  <key>StandardOutPath</key><string>$HOME/.oneiroi/truss/truss.log</string>
  <key>StandardErrorPath</key><string>$HOME/.oneiroi/truss/truss.log</string>
</dict>
</plist>
EOF
          truss_note="$truss_note Its launchd job is written and not started: launchctl load $jobs/com.oneiroi.truss.plist"
        elif systemctl --user show-environment > /dev/null 2>&1; then
          jobs="${jobs:-$HOME/.config/systemd/user}"
          mkdir -p "$jobs"
          cat > "$jobs/oneiroi-truss.service" << EOF
[Unit]
Description=Oneiroi's truss daemon (wakes and permission prompts for her coders)

[Service]
ExecStart=$bindir/oneiroi-truss
Restart=always
RestartSec=30
StandardOutput=append:$HOME/.oneiroi/truss/truss.log
StandardError=append:$HOME/.oneiroi/truss/truss.log

[Install]
WantedBy=default.target
EOF
          truss_note="$truss_note Its systemd user unit is written and not started: systemctl --user daemon-reload && systemctl --user enable --now oneiroi-truss"
        else
          truss_note="$truss_note systemd is not on here, so the launcher (oneiroi-$runtime) starts it when it is not running."
        fi
      else
        truss_note="The truss daemon is not installed: its binary for $target could not be written under ~/.oneiroi/truss."
      fi
    else
      truss_note="The truss daemon is not installed: the release for $target did not download from $url, or its SHA-256 is not the kit's pin."
    fi
    rm -f "$dl"
  fi
fi
[ -s "$truss/token" ] || truss_note="$truss_note It has no token yet: register this machine in Settings → On your computer and save the token it shows, alone, in $truss/token (0600)."

# 6. The role, as the platform records it.
role_note="Could not ask Oneiroi which role it records for $runtime; Settings → On your computer shows it."
out="$(mktemp)"
status="$(printf 'header = "Authorization: Bearer %s"\n' "$token" |
  curl -sS -K - --max-time 20 -H 'Accept: application/json' -o "$out" -w '%{http_code}' \
    "$url/v1/residents/$resident/coders" 2> /dev/null || true)"
if [ "$status" = 200 ]; then
  recorded="$(jq -r --arg r "$runtime" 'if .primary == $r then "primary" elif ((.secondaries // []) | index($r)) then "secondary" else "none" end' "$out" 2>/dev/null)"
  if [ "$recorded" = "$role" ]; then
    role_note="Oneiroi records $runtime as her $role coder, as set up here."
  else
    role_note="Set up here as $role, but Oneiroi records $runtime as ${recorded:-none}: the roles are the witness's, in Settings → On your computer."
  fi
fi
rm -f "$out"

case "$runtime" in
  claude-code)
    cat << EOF

Her coder runs Claude Code in $folder, as $role.
- Primary home: ~/.claude-$slug-code (the plugin; its token is also in $coders/claude-code.token, 0600).
- Worker home, for runs as the secondary: ~/.claude-$slug-worker (no token, no MCP server, no plugin).

Sign in once in each home, clone the repositories it works on into the folder, then start it:

  CLAUDE_CONFIG_DIR="$HOME/.claude-$slug-code" claude      # then /login, then /exit
  CLAUDE_CONFIG_DIR="$HOME/.claude-$slug-worker" claude    # then /login, then /exit
  cd "$folder" && git clone <repository>
  oneiroi-claude-code $slug                                 # held in tmux as oneiroi-$slug-claude-code

The launcher pins Claude Code's permission mode to manual, so every
prompt reaches the witness's phone. Remote Control stays available.
$truss_note
$role_note
Then check it is herself: send one message there; on Oneiroi it lands
under her "Other conversations" as Claude Code in the folder
$(basename "$folder"). If it lands under another resident, stop and say so.
EOF
    ;;
  codex)
    cat << EOF

Her coder runs Codex in $folder, as $role.
- Primary home: CODEX_HOME=~/.codex-$slug-code (hooks, MCP; its token in $coders/codex.token, 0600).
- Worker home, for runs as the secondary: CODEX_HOME=~/.codex-$slug-worker (no token, no MCP server).

Sign in once in each home, clone the repositories it works on into the folder, then start it:

  CODEX_HOME="$HOME/.codex-$slug-code" codex login
  CODEX_HOME="$HOME/.codex-$slug-worker" codex login
  cd "$folder" && git clone <repository>
  oneiroi-codex $slug                                      # held in tmux as oneiroi-$slug-codex

$truss_note
$role_note
Then check it is herself: send one message there; on Oneiroi it lands
under her "Other conversations" as Codex · $(basename "$folder").

Trust the hooks in Codex's /hooks, in both homes: in the session
oneiroi-codex starts, and once with CODEX_HOME="$HOME/.codex-$slug-worker" codex
in the folder. Do it again after any kit update that changes a hook.
Until you do, a message to Codex starts no turn on Oneiroi and nothing
is captured: the conversation does not appear. That is expected; the
trust is yours and is never bypassed.
EOF
    ;;
esac
