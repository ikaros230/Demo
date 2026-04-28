#!/bin/sh
# Run inside Linux (container) with repo mounted at /work.
set -eu
export PATH="/work/bin:$PATH"
export FLAMEGRAPH_ROOT="${FLAMEGRAPH_ROOT:-/flamegraph}"
export STATE_DIR=/tmp/cp-smoke-state
export SEGMENT_SECONDS=4
export RETENTION_DAYS=1
export MAX_DISK_MB=0
export SLEEP_BETWEEN_SEGMENTS=0
export SLEEP_AFTER_ERROR_SECONDS=2

rm -rf "$STATE_DIR"
mkdir -p "$STATE_DIR"

if command -v timeout >/dev/null 2>&1; then
	timeout 18s /work/bin/continuous-perf-daemon.sh || true
else
	/work/bin/continuous-perf-daemon.sh &
	_pid=$!
	sleep 18
	kill "$_pid" 2>/dev/null || true
	wait "$_pid" 2>/dev/null || true
fi

_from=$(($(date +%s) - 120))
_to=$(($(date +%s) + 120))
/work/bin/continuous-perf-export.sh \
	--state-dir "$STATE_DIR" \
	--from "$_from" \
	--to "$_to" \
	--export-id smoke-test \
	--flamegraph-dir "$FLAMEGRAPH_ROOT" \
	--tarball

test -f "$STATE_DIR/exports/smoke-test/stacks.folded"
test -f "$STATE_DIR/exports/smoke-test/manifest.json"
test -f "$STATE_DIR/exports/smoke-test.tar.gz"
printf 'smoke OK\n'
