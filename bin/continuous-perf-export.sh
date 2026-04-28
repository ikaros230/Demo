#!/bin/sh
# Export overlapping perf segments for a time window and build a flame graph.
set -eu

ROOT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
# shellcheck source=../lib/continuous-perf-common.sh
. "$ROOT_DIR/lib/continuous-perf-common.sh"

STATE_DIR=${STATE_DIR:-/var/lib/continuous-perf}
PERF_BIN=${PERF_BIN:-perf}
FLAMEGRAPH_ROOT=${FLAMEGRAPH_ROOT:-}
FROM_EPOCH=""
TO_EPOCH=""
AT_EPOCH=""
EXPORT_ID=""
DO_TAR=0

usage() {
	printf '%s\n' "Usage: $0 --state-dir DIR [--from EPOCH] [--to EPOCH] | [--at EPOCH] [--export-id ID] [--flamegraph-dir DIR] [--tarball]" >&2
	exit 2
}

while [ "$#" -gt 0 ]; do
	case "$1" in
	--state-dir)
		STATE_DIR=${2:?}
		shift 2
		;;
	--from)
		FROM_EPOCH=${2:?}
		shift 2
		;;
	--to)
		TO_EPOCH=${2:?}
		shift 2
		;;
	--at)
		AT_EPOCH=${2:?}
		shift 2
		;;
	--export-id)
		EXPORT_ID=${2:?}
		shift 2
		;;
	--flamegraph-dir)
		FLAMEGRAPH_ROOT=${2:?}
		shift 2
		;;
	--tarball)
		DO_TAR=1
		shift
		;;
	-h | --help)
		usage
		;;
	*)
		die "unknown arg: $1"
		;;
	esac
done

require_linux
require_cmd "$PERF_BIN"

if [ -n "$AT_EPOCH" ]; then
	FROM_EPOCH=$AT_EPOCH
	TO_EPOCH=$AT_EPOCH
fi
if [ -z "$FROM_EPOCH" ] || [ -z "$TO_EPOCH" ]; then
	usage
fi

if [ -z "$EXPORT_ID" ]; then
	EXPORT_ID="export-$(date -u +"%Y%m%dT%H%M%SZ")"
fi

STACKCOLLAPSE=""
FLAMEGRAPH_PL=""
if [ -n "$FLAMEGRAPH_ROOT" ]; then
	STACKCOLLAPSE="$FLAMEGRAPH_ROOT/stackcollapse-perf.pl"
	FLAMEGRAPH_PL="$FLAMEGRAPH_ROOT/flamegraph.pl"
fi
if [ -z "$FLAMEGRAPH_ROOT" ] || [ ! -f "$STACKCOLLAPSE" ] || [ ! -f "$FLAMEGRAPH_PL" ]; then
	# try PATH
	STACKCOLLAPSE=$(command -v stackcollapse-perf.pl 2>/dev/null || true)
	FLAMEGRAPH_PL=$(command -v flamegraph.pl 2>/dev/null || true)
fi

_idx="$STATE_DIR/index.jsonl"
[ -f "$_idx" ] || die "missing index: $_idx"

if [ -z "$STACKCOLLAPSE" ] || [ ! -f "$STACKCOLLAPSE" ]; then
	die "stackcollapse-perf.pl not found; clone FlameGraph and set FLAMEGRAPH_ROOT=/path/to/FlameGraph or use tools/bootstrap-flamegraph.sh"
fi

OUT_ROOT="${EXPORT_ROOT:-$STATE_DIR/exports}"
OUT_DIR="$OUT_ROOT/$EXPORT_ID"
mkdir -p "$OUT_DIR" || die "cannot mkdir $OUT_DIR"

_tmpdir="$OUT_DIR/.work.$$"
mkdir -p "$_tmpdir" || die "cannot mkdir work"

_select_segments() {
	_from="$1"
	_to="$2"
	while IFS= read -r _line; do
		[ -n "$_line" ] || continue
		_s=$(printf '%s\n' "$_line" | sed -n 's/.*"start_epoch":\([0-9][0-9]*\).*/\1/p')
		_e=$(printf '%s\n' "$_line" | sed -n 's/.*"end_epoch":\([0-9][0-9]*\).*/\1/p')
		_p=$(printf '%s\n' "$_line" | sed -n 's/.*"segment_path":"\([^"]*\)".*/\1/p')
		[ -n "$_s" ] && [ -n "$_e" ] && [ -n "$_p" ] || continue
		if [ "$_s" -le "$_to" ] && [ "$_e" -ge "$_from" ]; then
			printf '%s\n' "$_p"
		fi
	done <"$_idx"
}

SEG_LIST="$_tmpdir/segments.list"
: >"$SEG_LIST"
_select_segments "$FROM_EPOCH" "$TO_EPOCH" | sort -u >"$SEG_LIST" || true
if ! [ -s "$SEG_LIST" ]; then
	die "no segments overlap window [$FROM_EPOCH, $TO_EPOCH]"
fi

_perf_ver=""
if _pv=$("$PERF_BIN" --version 2>/dev/null | head -n1); then
	_perf_ver="$_pv"
fi

_i=0
while IFS= read -r rel; do
	[ -n "$rel" ] || continue
	_abs="$STATE_DIR/$rel"
	[ -f "$_abs" ] || {
		log_msg "WARN: missing file, skip: $_abs"
		continue
	}
	_i=$((_i + 1))
	"$PERF_BIN" script -i "$_abs" 2>/dev/null | "$STACKCOLLAPSE" >"$_tmpdir/part.$_i.folded" || {
		if [ ! -f "$STACKCOLLAPSE" ]; then
			die "stackcollapse-perf.pl not found; set FLAMEGRAPH_ROOT or install FlameGraph"
		fi
		die "perf script / stackcollapse failed for $_abs"
	}
done <"$SEG_LIST"

if [ "$_i" -eq 0 ]; then
	die "no segment files found on disk for this window"
fi

FOLDED="$OUT_DIR/stacks.folded"
: >"$FOLDED.tmp"
for _f in "$_tmpdir"/part.*.folded; do
	[ -f "$_f" ] || continue
	cat "$_f" >>"$FOLDED.tmp" || die "cat failed"
done
awk 'NF >= 2 {
	c = $NF
	NF--
	stack = $0
	a[stack] += c
}
END {
	for (k in a) print k " " a[k]
}' "$FOLDED.tmp" >"$FOLDED" || die "merge folded failed"
rm -f "$FOLDED.tmp"

SVG="$OUT_DIR/flamegraph.svg"
if [ -f "$FLAMEGRAPH_PL" ]; then
	"$FLAMEGRAPH_PL" "$FOLDED" >"$SVG" || die "flamegraph.pl failed"
else
	log_msg "WARN: flamegraph.pl not found; skipped SVG (folded stacks at $FOLDED)"
	SVG=""
fi

README="$OUT_DIR/README.txt"
{
	printf 'continuous-perf export\n'
	printf 'state_dir=%s\n' "$STATE_DIR"
	printf 'window_from_epoch=%s\n' "$FROM_EPOCH"
	printf 'window_to_epoch=%s\n' "$TO_EPOCH"
	printf 'export_id=%s\n' "$EXPORT_ID"
	printf 'perf=%s\n' "$_perf_ver"
	printf '\nSegments:\n'
	cat "$SEG_LIST"
	printf '\nOpen SVG in a browser, or inspect stacks.folded.\n'
} >"$README"

MANIFEST="$OUT_DIR/manifest.json"
{
	printf '{\n'
	printf '  "schema_version": 1,\n'
	printf '  "export_id": "%s",\n' "$EXPORT_ID"
	printf '  "created_epoch": %s,\n' "$(date +%s)"
	printf '  "state_dir": "%s",\n' "$STATE_DIR"
	printf '  "window": {"start_epoch": %s, "end_epoch": %s},\n' "$FROM_EPOCH" "$TO_EPOCH"
	printf '  "perf_version": "%s",\n' "$(printf '%s' "$_perf_ver" | sed 's/"/\\"/g')"
	printf '  "segments": [\n'
	_first=1
	while IFS= read -r rel; do
		[ -n "$rel" ] || continue
		_abs="$STATE_DIR/$rel"
		[ -f "$_abs" ] || continue
		set -- $(parse_segment_times "$_abs")
		_sz=$(wc -c <"$_abs" | tr -d ' ')
		if [ "$_first" -eq 1 ]; then _first=0; else printf ',\n'; fi
		printf '    {"segment_path": "%s", "start_epoch": %s, "end_epoch": %s, "bytes": %s}' "$rel" "$1" "$2" "$_sz"
	done <"$SEG_LIST"
	printf '\n  ],\n'
	if [ -n "$SVG" ] && [ -f "$SVG" ]; then
		printf '  "flamegraph": {"svg": "flamegraph.svg", "stackcollapse": "%s", "flamegraph_pl": "%s"}\n' "$STACKCOLLAPSE" "$FLAMEGRAPH_PL"
	else
		printf '  "flamegraph": {"skipped": "flamegraph.pl not available"}\n'
	fi
	printf '}\n'
} >"$MANIFEST"

rm -rf "$_tmpdir"

if [ "$DO_TAR" -eq 1 ]; then
	_tar="$OUT_ROOT/${EXPORT_ID}.tar.gz"
	( cd "$OUT_ROOT" && tar czf "$_tar" "$EXPORT_ID" ) || die "tar failed"
	log_msg "wrote $_tar"
fi

log_msg "export complete: $OUT_DIR"
