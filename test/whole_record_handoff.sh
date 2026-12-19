#!/usr/bin/env bash
set -eu
export MIX_ENV=test
: "${PGDATABASE:?set a disposable test database}"
[[ "$PGDATABASE" == oneiroi_test_* ]]
export ONEIROI_TEST_HANDOFF=$(mktemp -d)
trap 'rm -rf "$ONEIROI_TEST_HANDOFF"' EXIT
file=test/oneiroi/sima_qian/whole_test.exs
mix test "$file" --only export_recall
mix test "$file" --only import_recall
