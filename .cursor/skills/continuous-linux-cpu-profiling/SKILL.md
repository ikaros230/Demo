---
name: continuous-linux-cpu-profiling
description: Use the continuous-perf Linux daemon and export CLI after an incident to pull CPU samples by time window and produce flame graphs.
---

# Continuous Linux CPU profiling (continuous-perf)

Use this skill when debugging **Linux production CPU** issues and you need **historical perf samples** captured by the `continuous-perf` tool (systemd + segmented `perf record`).

## Preconditions

- Service runs on **Linux** under systemd (`continuous-perf.service`).
- State directory defaults to `/var/lib/continuous-perf` (override via `/etc/default/continuous-perf`).
- Export needs **FlameGraph** (`stackcollapse-perf.pl`, `flamegraph.pl`) on the machine where you run export (set `FLAMEGRAPH_ROOT`).

## Incident workflow

1. **Confirm the daemon**: `systemctl status continuous-perf` and `journalctl -u continuous-perf -n 200`.
2. **Pick a time window** in **Unix epoch seconds** (UTC) covering the incident; a single instant can use `--at EPOCH` on the export script.
3. **Inspect coverage**: `grep /var/lib/continuous-perf/index.jsonl` or read `index.jsonl` and confirm segment `start_epoch` / `end_epoch` overlap your window.
4. **Export** (run as a user that can read `STATE_DIR` and execute `perf script`):

   ```sh
   export FLAMEGRAPH_ROOT=/path/to/FlameGraph
   sudo /usr/local/lib/continuous-perf/bin/continuous-perf-export.sh \
     --state-dir /var/lib/continuous-perf \
     --from <START_EPOCH> --to <END_EPOCH> \
     --export-id <ticket-or-incident-id> \
     --flamegraph-dir "$FLAMEGRAPH_ROOT" \
     --tarball
   ```

5. **Deliverables**: Under `STATE_DIR/exports/<export_id>/` (or `EXPORT_ROOT`): `manifest.json`, `README.txt`, `stacks.folded`, `flamegraph.svg`, and optional `<export_id>.tar.gz` for attachment.

## Reading results

- Open `flamegraph.svg` in a browser; width ≈ samples on-CPU for that merged window.
- If stacks are mostly `[kernel.kallsyms]` or missing symbols, expect **debuginfo / build-id** and matching `perf` userland tools — document gaps in the ticket; do not assume the collector is broken.

## Repository reference

Full install, sysctl notes, retention knobs, and design: project **README.md** and **docs/DATA_LAYOUT.md**. Prefer linking maintainers to those files instead of duplicating long copy here.
