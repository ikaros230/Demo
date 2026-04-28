#!/bin/sh
# Clone Brendan Gregg's FlameGraph next to this repo (or into tools/).
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
TARGET="${FLAMEGRAPH_CLONE_DIR:-$ROOT/third_party/FlameGraph}"
if [ -d "$TARGET/.git" ] || [ -f "$TARGET/stackcollapse-perf.pl" ]; then
	printf 'FlameGraph already present at %s\n' "$TARGET"
	printf 'export FLAMEGRAPH_ROOT=%s\n' "$TARGET"
	exit 0
fi
mkdir -p "$(dirname "$TARGET")"
git clone --depth 1 https://github.com/brendangregg/FlameGraph.git "$TARGET"
printf 'export FLAMEGRAPH_ROOT=%s\n' "$TARGET"
