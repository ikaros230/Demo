#!/bin/sh
# Shared helpers for continuous-perf (POSIX sh).

CP_SCHEMA_VERSION=1

log_msg() {
	printf '%s %s\n' "$(date -u +"%Y-%m-%dT%H:%M:%SZ")" "$*" >&2
}

die() {
	log_msg "ERROR: $*"
	exit 1
}

require_linux() {
	# shellcheck disable=SC2039
	case "$(uname -s 2>/dev/null)" in
	Linux) ;;
	*) die "continuous-perf runs on Linux only (perf requires Linux kernel)." ;;
	esac
}

require_cmd() {
	command -v "$1" >/dev/null 2>&1 || die "missing command: $1"
}

ensure_layout() {
	_state="${1:?state dir}"
	mkdir -p "$_state/segments" || die "cannot mkdir $_state/segments"
	: >>"$_state/index.jsonl" || die "cannot touch $_state/index.jsonl"
	: >>"$_state/daemon.log" || die "cannot touch $_state/daemon.log"
}

# Parse perf-START-END.data basename -> echo START END
parse_segment_times() {
	_base="${1##*/}"
	_base="${_base%.data}"
	# perf-123-456
	_start="${_base#perf-}"
	_end="${_start#*-}"
	_start="${_start%%-*}"
	printf '%s %s\n' "$_start" "$_end"
}

rebuild_index_from_disk() {
	_state="${1:?state dir}"
	_idx="$_state/index.jsonl"
	_segdir="$_state/segments"
	_host="$(hostname 2>/dev/null || echo unknown)"
	_seq=0
	_tmp="${_idx}.tmp.$$"
	_list="${_tmp}.sort"
	: >"$_list" || die "cannot write $_list"
	for _f in "$_segdir"/perf-*.data; do
		[ -f "$_f" ] || continue
		_base="${_f##*/}"
		case "$_base" in
		perf-*-*.data) ;;
		*) continue ;;
		esac
		set -- $(parse_segment_times "$_f")
		_s="$1"
		printf '%s %s\n' "$_s" "$_base" >>"$_list"
	done
	: >"$_tmp" || die "cannot write $_tmp"
	_sorted="${_list}.sorted"
	sort -n "$_list" >"$_sorted" 2>/dev/null || true
	while IFS=' ' read -r _s _base; do
		[ -n "$_base" ] || continue
		_f="$_segdir/$_base"
		[ -f "$_f" ] || continue
		set -- $(parse_segment_times "$_f")
		_s="$1"
		_e="$2"
		_sz=$(wc -c <"$_f" | tr -d ' ')
		_seq=$((_seq + 1))
		printf '{"schema_version":%s,"seq":%s,"start_epoch":%s,"end_epoch":%s,"segment_path":"segments/%s","bytes":%s,"hostname":"%s"}\n' \
			"$CP_SCHEMA_VERSION" "$_seq" "$_s" "$_e" "$_base" "$_sz" "$_host" >>"$_tmp"
	done <"$_sorted"
	rm -f "$_list" "$_sorted"
	mv "$_tmp" "$_idx" || die "cannot replace index"
}

prune_segments() {
	_state="${1:?state dir}"
	_retention_days="${2:-2}"
	_max_mb="${3:-0}"
	_now=$(date +%s)
	_cut=$((_now - _retention_days * 86400))
	_segdir="$_state/segments"
	for _f in "$_segdir"/perf-*.data; do
		[ -f "$_f" ] || continue
		_base="${_f##*/}"
		case "$_base" in
		perf-*-*.data) ;;
		*) continue ;;
		esac
		set -- $(parse_segment_times "$_f")
		_end="$2"
		if [ "$_end" -lt "$_cut" ] 2>/dev/null; then
			rm -f "$_f" || log_msg "WARN: rm failed $_f"
		fi
	done
	if [ "${_max_mb}" -gt 0 ] 2>/dev/null; then
		prune_by_total_mb "$_state" "$_max_mb"
	fi
	rebuild_index_from_disk "$_state"
}

# Remove oldest segments until total bytes under cap (rough, by filename sort).
prune_by_total_mb() {
	_state="${1:?}"
	_cap_mb="${2:?}"
	_segdir="$_state/segments"
	_cap_bytes=$((_cap_mb * 1048576))
	while :; do
		_total=0
		for _f in "$_segdir"/perf-*.data; do
			[ -f "$_f" ] || continue
			_sz=$(wc -c <"$_f" | tr -d ' ')
			_total=$((_total + _sz))
		done
		[ "$_total" -le "$_cap_bytes" ] && break
		_oldest=""
		for _f in "$_segdir"/perf-*.data; do
			[ -f "$_f" ] || continue
			if [ -z "$_oldest" ]; then
				_oldest="$_f"
				continue
			fi
			set -- $(parse_segment_times "$_f")
			_e="$2"
			set -- $(parse_segment_times "$_oldest")
			_oe="$2"
			if [ "$_e" -lt "$_oe" ] 2>/dev/null; then
				_oldest="$_f"
			fi
		done
		[ -n "$_oldest" ] || break
		rm -f "$_oldest" || break
	done
}
