#!/bin/sh
# Continuous perf record daemon: fixed-length segments + index + retention.
set -eu

ROOT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
# shellcheck source=../lib/continuous-perf-common.sh
. "$ROOT_DIR/lib/continuous-perf-common.sh"

STATE_DIR=${STATE_DIR:-/var/lib/continuous-perf}
SEGMENT_SECONDS=${SEGMENT_SECONDS:-600}
PERF_FREQ=${PERF_FREQ:-99}
RETENTION_DAYS=${RETENTION_DAYS:-2}
MAX_DISK_MB=${MAX_DISK_MB:-0}
PERF_BIN=${PERF_BIN:-perf}

_log() {
	log_msg "$@"
	printf '%s %s\n' "$(date -u +"%Y-%m-%dT%H:%M:%SZ")" "$*" >>"$STATE_DIR/daemon.log"
}

_one_segment() {
	_tmp="segments/incomplete-$$.data"
	_start=$(date +%s)
	_log "segment start epoch=$_start"
	if ! "$PERF_BIN" record -a -g -F "$PERF_FREQ" -o "$_tmp" -- sleep "$SEGMENT_SECONDS"; then
		_log "WARN: perf record failed (check permissions and perf_event_paranoid)"
		rm -f "$STATE_DIR/$_tmp" 2>/dev/null || true
		return 1
	fi
	_end=$(date +%s)
	_final="segments/perf-${_start}-${_end}.data"
	mv "$STATE_DIR/$_tmp" "$STATE_DIR/$_final" || {
		_log "ERROR: mv failed"
		return 1
	}
	_bytes=$(wc -c <"$STATE_DIR/$_final" | tr -d ' ')
	rebuild_index_from_disk "$STATE_DIR"
	_log "segment closed $_final bytes=$_bytes"
	return 0
}

main() {
	require_linux
	require_cmd "$PERF_BIN"
	ensure_layout "$STATE_DIR"
	_log "daemon start STATE_DIR=$STATE_DIR SEGMENT_SECONDS=$SEGMENT_SECONDS PERF_FREQ=$PERF_FREQ RETENTION_DAYS=$RETENTION_DAYS MAX_DISK_MB=$MAX_DISK_MB"
	cd "$STATE_DIR" || die "cannot cd $STATE_DIR"

	while :; do
		if _one_segment; then
			sleep "${SLEEP_BETWEEN_SEGMENTS:-0}"
		else
			sleep "${SLEEP_AFTER_ERROR_SECONDS:-30}"
		fi
		prune_segments "$STATE_DIR" "$RETENTION_DAYS" "$MAX_DISK_MB"
	done
}

main "$@"
