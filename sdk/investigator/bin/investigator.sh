#!/usr/bin/env bash
# Kvasir's investigator (kvasir#37), on the investigator's own machine:
#
#   investigator.sh keygen --url https://oneiroi.onrender.com
#   investigator.sh credential <id>
#   investigator.sh submit request.json [more.json ...]
#   investigator.sh status|release|read <submission>
#   investigator.sh mcp          # the local MCP server, on stdio
#
# The key is kept in ~/.config/oneiroi/investigator/<profile>/key.json at
# 0600 and read by the tool alone. The work is `mix oneiroi.investigator`
# in the SDK's mix project; this builds it first with its output on
# stderr, so stdout carries only the answer (or, for `mcp`, the protocol).
# The build lives outside the repository: under iCloud a _build stalls
# the compiler (CLAUDE.md).
set -euo pipefail

KIT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SDK="$(cd "$KIT/.." && pwd)"
command -v mix > /dev/null || { echo "mix is not on PATH: install Elixir (the repo's .tool-versions)" >&2; exit 2; }

export MIX_ENV="${MIX_ENV:-dev}"
export MIX_BUILD_PATH="${MIX_BUILD_PATH:-${XDG_CACHE_HOME:-$HOME/.cache}/oneiroi/investigator/_build}"

cd "$SDK"
[ -e deps/credo ] || mix deps.get 1>&2
mix compile 1>&2
exec mix oneiroi.investigator "$@"
