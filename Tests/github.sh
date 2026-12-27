#!/bin/bash
# Runs a part of the unit tests on GitHub and shows only what matters there: one line when all is well, the errors when not.
#
#   Tests/github.sh --filter VersoLogicTests
set -euo pipefail
export LC_ALL=C
log=${RUNNER_TEMP:-/tmp}/tests.log
: > "$log"

# These Macs have frozen in the middle of a test, and the file is gone with them. A line a minute shows where that was.
( while sleep "${EVERY:-60}" > /dev/null 2>&1; do echo "Still at: $(tail -n 1 "$log" | cut -c1-200)"; done ) &
trap "kill $! 2> /dev/null || true" EXIT

if ! swift test --skip-build --no-parallel "$@" > "$log" 2>&1; then
    grep -aE '✘|Fatal error|error:' "$log" | cut -c1-600 | head -100 || true
    echo "The last lines:"
    tail -n 15 "$log" | cut -c1-600
    exit 1
fi
# A filter that finds nothing must not look like success.
grep -aE 'Test run with [1-9][0-9]* tests?' "$log" | tail -1
