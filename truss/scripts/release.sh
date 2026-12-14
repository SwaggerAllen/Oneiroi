#!/bin/sh
# The truss daemon's releases (truss#3), built by a stage of the app's own
# Dockerfile: Burrito cross-builds one binary per target from Linux, and
# this script writes them under OUT with the releases.json the app serves
# and the kit pins (`{version, targets: {<target>: <sha256>}}`).
#
#   truss/scripts/release.sh OUT
#
# Run from the repository's root, with zig and xz on PATH. The version is
# truss/mix.exs's, with a build id after a `+`: the first 12 hex of a
# SHA-256 over the daemon's sources (truss/ and the contract library), so
# the same sources keep one version and one path, and a change makes a
# new one. OUT/<version>/oneiroi-truss-<target> are the binaries.
set -eu

out="${1:?usage: truss/scripts/release.sh OUT}"
targets="darwin-arm64 darwin-x86_64 linux-x86_64 linux-arm64"

build="$(find truss components/truss_contract -type f \
  \( -path '*/_build/*' -o -path '*/deps/*' -o -path '*/burrito_out/*' -o -name '*.dump' \) -prune -o \
  -type f -print | LC_ALL=C sort | xargs sha256sum | sha256sum | cut -c1-12)"
export TRUSS_BUILD="$build"
export MIX_ENV=prod

(
  cd truss
  mix deps.get --only prod
  mix release --overwrite
)

base="$(sed -n 's/^  @version "\([^"]*\)"$/\1/p' truss/mix.exs)"
[ -n "$base" ] || { echo "release.sh: no @version in truss/mix.exs" >&2; exit 1; }
version="$base+$build"

mkdir -p "$out/$version"
pins="{}"
for target in $targets; do
  bin="truss/burrito_out/oneiroi_truss_$target"
  [ -f "$bin" ] || { echo "release.sh: Burrito wrote no binary for $target" >&2; exit 1; }
  cp "$bin" "$out/$version/oneiroi-truss-$target"
  chmod 0755 "$out/$version/oneiroi-truss-$target"
  sum="$(sha256sum "$out/$version/oneiroi-truss-$target" | cut -d' ' -f1)"
  pins="$(printf '%s' "$pins" | jq -c --arg t "$target" --arg s "$sum" '. + {($t): $s}')"
done

jq -n --arg v "$version" --argjson t "$pins" '{version: $v, targets: $t}' > "$out/releases.json"
cat "$out/releases.json"
