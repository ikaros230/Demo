# Data layout and schemas

## State directory (`STATE_DIR`)

Default: `/var/lib/continuous-perf` (override with env or systemd `Environment=`).

```
STATE_DIR/
  segments/           # perf.data segment files (binary)
    perf-<start>-<end>.data
  index.jsonl         # one JSON object per line, newest segments appended
  daemon.log          # optional file log (systemd journal is primary)
```

### Segment filenames

Pattern: `perf-<start_epoch>-<end_epoch>.data`

- `start_epoch`, `end_epoch`: UTC seconds since Unix epoch (integer).
- Written only after `perf record` completes so the file is self-describing for retention and index rebuild.

### `index.jsonl` (append-only)

Each line is a single JSON object (no pretty printing). Fields:

| Field | Type | Required | Meaning |
|-------|------|----------|---------|
| `schema_version` | int | yes | Currently `1` |
| `seq` | int | yes | Monotonic segment sequence (daemon lifetime) |
| `start_epoch` | int | yes | Segment wall start (UTC seconds) |
| `end_epoch` | int | yes | Segment wall end (UTC seconds) |
| `segment_path` | string | yes | Path relative to `STATE_DIR`, e.g. `segments/perf-...data` |
| `bytes` | int | yes | File size in bytes after close |
| `hostname` | string | yes | `hostname` at index rebuild time |

Retention pruning may **rewrite** `index.jsonl` to match remaining files under `segments/` (same schema).

## Export directory (`exports/<export_id>/`)

Created by `continuous-perf-export.sh`.

```
exports/<export_id>/
  manifest.json       # export metadata (see below)
  README.txt          # human-readable summary of request and commands
  stacks.folded       # merged folded stacks (FlameGraph input)
  flamegraph.svg      # SVG flame graph (if flamegraph.pl succeeded)
```

### `manifest.json`

| Field | Type | Meaning |
|-------|------|---------|
| `schema_version` | int | `1` |
| `export_id` | string | Directory name / incident id |
| `created_epoch` | int | UTC seconds when export ran |
| `state_dir` | string | Source `STATE_DIR` |
| `window` | object | `start_epoch`, `end_epoch` (inclusive/exclusive per README) |
| `query` | object | Original CLI flags (`at` and/or `from`/`to`) |
| `perf_version` | string | `perf --version` first line, if available |
| `segments` | array | Objects: `segment_path`, `start_epoch`, `end_epoch`, `bytes` |
| `flamegraph` | object | `stackcollapse`, `flamegraph_pl` paths used, or `skipped` reason |
