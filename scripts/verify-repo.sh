#!/bin/sh
# Static verification when Docker/Linux e2e is unavailable.
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
cd "$ROOT"

for _f in bin/*.sh lib/*.sh tools/*.sh scripts/*.sh; do
	[ -f "$_f" ] || continue
	sh -n "$_f"
done

for _need in \
	README.md \
	docs/DATA_LAYOUT.md \
	bin/continuous-perf-daemon.sh \
	bin/continuous-perf-export.sh \
	lib/continuous-perf-common.sh \
	systemd/continuous-perf.service \
	etc/continuous-perf.env.example \
	Dockerfile.smoke \
	.cursor/skills/continuous-linux-cpu-profiling/SKILL.md
do
	test -f "$_need" || exit 1
done

# parse_segment_times (POSIX sh)
. "$ROOT/lib/continuous-perf-common.sh"
set -- $(parse_segment_times "perf-10-20.data")
[ "$1" = 10 ] && [ "$2" = 20 ] || exit 1

printf 'verify-repo OK\n'
