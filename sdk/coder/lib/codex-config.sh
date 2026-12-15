# shellcheck shell=bash
# Codex's managed block, one writer for setup (sdk/coder/setup-coder.sh),
# the launcher and the delegate (dioscuri#16, dioscuri#19). Sourced, never
# run.
#
#   oneiroi_codex_config TEMPLATE DEST SLUG VERSION URL DENY_LINES APPROVAL MODEL NETWORK
#
# Writes DEST again from TEMPLATE: every line above "# Codex's own state"
# is the kit's, written from the template; what Codex keeps below it (hook
# and project trust, its own notices) is carried over, so a rewrite keeps
# the witness's trust. Codex itself writes a new table above that line
# when it is the file's last (the marker is a trailing comment to it), so
# its own tables found above it ([hooks.state], [projects.*], [tui*],
# [notice*]) are carried over too, and land below the line from then on;
# any other table above it is the kit's and is written from the template.
# The card's values fill the template: APPROVAL (`never` or
# `on-request`), MODEL (a `model = "<m>"` line, or no line when empty),
# NETWORK (`true` or `false`). A file already holding exactly this is
# left untouched.

oneiroi_codex_config() {
  local template="$1" dest="$2" slug="$3" version="$4" url="$5" deny="${6:-}"
  local approval="$7" model="$8" network="$9" kept="" line tmp
  case "$approval" in never | on-request) ;; *) return 1 ;; esac
  case "$network" in true | false) ;; *) return 1 ;; esac
  if [ -f "$dest" ]; then
    kept="$(awk '
      /^# Codex.s own state$/ { after = 1; next }
      after { below = below $0 "\n"; next }
      /^\[/ { carry = ($0 ~ /^\[(hooks\.state|projects|tui|notice)(\.|])/) }
      carry { above = above $0 "\n" }
      END { printf "%s%s", above, below }' "$dest")"
  fi
  mkdir -p "$(dirname "$dest")"
  tmp="$dest.new.$$"
  {
    while IFS= read -r line || [ -n "$line" ]; do
      case "$line" in
        @@DENY@@) printf '%s\n' "$deny" ;;
        @@MODEL@@) if [ -n "$model" ]; then printf 'model = "%s"\n' "$model"; fi ;;
        *)
          line="${line//@@SLUG@@/$slug}"
          line="${line//@@VERSION@@/$version}"
          line="${line//@@URL@@/$url}"
          line="${line//@@APPROVAL@@/$approval}"
          line="${line//@@NETWORK@@/$network}"
          printf '%s\n' "$line"
          ;;
      esac
    done < "$template"
    if [ -n "$kept" ]; then printf '%s\n' "$kept"; fi
  } > "$tmp"
  if [ -f "$dest" ] && cmp -s "$tmp" "$dest"; then
    rm -f "$tmp"
  else
    mv "$tmp" "$dest"
  fi
}

# What a worker run's sandbox never reads (dioscuri#17): the coders'
# tokens, the daemon's token, the primary homes; never the daemon's
# socket. CODERS_ROOT SLUG; prints the permission profile's lines.
oneiroi_codex_deny_lines() {
  local p
  for p in "$1" "$HOME/.config/oneiroi/truss/token" "$HOME/.claude-$2-code" "$HOME/.codex-$2-code"; do
    printf '"%s" = "deny"\n' "$p"
  done
}

# The card's mode as Codex's approval policy: Auto never asks, Ask me
# asks on request.
oneiroi_codex_approval() {
  if [ "$1" = ask ]; then printf 'on-request'; else printf 'never'; fi
}
