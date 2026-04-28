# continuous-perf — Linux 持续 CPU Profiling

在 Linux 上以 **systemd** 常驻运行 `perf record`，按固定时长切分 `perf.data`，写入轻量索引；故障时按 **时间点或时间窗** 导出折叠栈与 **火焰图 SVG**（可选 `tar.gz`），便于离线分析。

本地可在 **macOS** 上做脚本静态检查；**真实采集与导出必须在 Linux**（`perf` 依赖内核）。

---

## 使用说明

### 前置条件

- Linux 内核、`perf`（如 Debian/Ubuntu: `linux-tools-generic` / `linux-tools-$(uname -r)`；RHEL: `perf`）。
- 全系统采样 `-a` 通常需要足够权限，例如：
  - `kernel.perf_event_paranoid <= 1`（视发行版与场景而定），或
  - 以 `root` 运行，或为 `perf` 配置 capability（见发行版文档）。
- 火焰图工具链：[FlameGraph](https://github.com/brendangregg/FlameGraph) 中的 `stackcollapse-perf.pl` 与 `flamegraph.pl`。可用本仓库脚本拉取：

```sh
sh tools/bootstrap-flamegraph.sh
# 按提示 export FLAMEGRAPH_ROOT=.../third_party/FlameGraph
```

### 安装

```sh
sudo make install PREFIX=/usr/local
sudo cp etc/continuous-perf.env.example /etc/default/continuous-perf
# 按需编辑 /etc/default/continuous-perf
sudo install -m644 systemd/continuous-perf.service /etc/systemd/system/continuous-perf.service
# 若 PREFIX 非 /usr/local，请同步修改 unit 内 ExecStart 路径
sudo systemctl daemon-reload
sudo systemctl enable --now continuous-perf
```

### 配置项（`/etc/default/continuous-perf`）

| 变量 | 含义 | 默认 |
|------|------|------|
| `STATE_DIR` | 状态根目录 | `/var/lib/continuous-perf` |
| `SEGMENT_SECONDS` | 每段采集时长（秒） | `600` |
| `PERF_FREQ` | 采样频率（Hz） | `99` |
| `RETENTION_DAYS` | 按段 **结束时间** 保留天数 | `2` |
| `MAX_DISK_MB` | 可选，总占用上限（MB），超出删最旧段；`0` 关闭 | `0` |
| `PERF_BIN` | perf 可执行文件 | `perf` |
| `SLEEP_AFTER_ERROR_SECONDS` | 单次 `perf record` 失败后休眠 | `30` |
| `SLEEP_BETWEEN_SEGMENTS` | 成功段之间的额外休眠 | `0` |

### 目录布局与索引

见 [docs/DATA_LAYOUT.md](docs/DATA_LAYOUT.md)。运行时：

- `STATE_DIR/segments/perf-<start>-<end>.data`：分段二进制数据。
- `STATE_DIR/index.jsonl`：每行一段元数据（JSON）。
- `STATE_DIR/exports/`：导出结果根目录（可改 `EXPORT_ROOT` 环境变量覆盖默认 `STATE_DIR/exports`）。

### 导出（按时间窗或时间点）

```sh
export FLAMEGRAPH_ROOT=/path/to/FlameGraph

# 按 Unix 纪元秒（与 index 中 start/end 一致）
sudo ./bin/continuous-perf-export.sh \
  --state-dir /var/lib/continuous-perf \
  --from 1714000000 \
  --to 1714003600 \
  --export-id incident-20250428 \
  --flamegraph-dir "$FLAMEGRAPH_ROOT" \
  --tarball
```

单点时刻：

```sh
sudo ./bin/continuous-perf-export.sh \
  --state-dir /var/lib/continuous-perf \
  --at 1714000123 \
  --export-id at-one-shot \
  --flamegraph-dir "$FLAMEGRAPH_ROOT"
```

**时间窗语义**：与某段 `[start_epoch, end_epoch]` 有交集的段会被选中；多段会先分别 `perf script | stackcollapse-perf.pl`，再按栈合并计数后生成一张火焰图。

产物目录：`STATE_DIR/exports/<export_id>/`（或 `EXPORT_ROOT`）：

- `manifest.json`：段列表、perf 版本、窗口等。
- `README.txt`：人类可读摘要。
- `stacks.folded`：合并后的折叠栈。
- `flamegraph.svg`：若 `flamegraph.pl` 可用。
- 使用 `--tarball` 时额外生成 `exports/<export_id>.tar.gz`。

### 故障排查

| 现象 | 方向 |
|------|------|
| `perf record` 立刻失败 | 权限、`perf_event_paranoid`、是否安装匹配内核的 `linux-tools` |
| 火焰图无用户态符号 | 需 debuginfo / 未剥离的二进制；本工具不自动拉取 debuginfo |
| 磁盘增长过快 | 降低 `PERF_FREQ`、增大 `SEGMENT_SECONDS`、减小 `RETENTION_DAYS` 或设置 `MAX_DISK_MB` |
| 容器内未覆盖 | 本仓库主路径为 **systemd + 物理机/VM**；容器内需特权与宿主内核匹配策略，此处不展开 |

### macOS 开发

```sh
command -v shellcheck >/dev/null && shellcheck -x bin/*.sh lib/*.sh tools/*.sh scripts/*.sh
```

行为验证请在 Linux 或 Docker 中进行（见下文 smoke）。

### Linux / Docker 冒烟

需 Docker，且 **建议 `--privileged`**（否则 `perf -a` 常失败）：

```sh
docker build -f Dockerfile.smoke -t continuous-perf-smoke .
docker run --rm --privileged continuous-perf-smoke
```

成功则打印 `smoke OK`，并在镜像内 `/tmp/cp-smoke-state/exports/` 下生成样例产物（构建时已将仓库拷入 `/work`）。

若本机 Docker 守护进程未运行，可先执行静态校验：

```sh
./scripts/verify-repo.sh
```

---

## 设计说明

### 目标

- **7x24 黑盒采集**：`continuous-perf-daemon.sh` 在循环中对全核做 `perf record -a -g -F <freq>`，每段固定 `sleep` 控制时长，落地独立 `perf.data`，避免单文件无限膨胀。
- **时间点取证**：索引记录每段墙钟起止；导出时扫描 `index.jsonl`，选取与请求窗口 **相交** 的所有段。
- **可运维**：POSIX `sh` + `perf`，便于审计；systemd 负责拉起与重启；保留策略按天与可选总容量裁剪。

### 数据流

```mermaid
flowchart LR
  systemd[systemd]
  daemon[daemon_sh]
  perf[perf_record]
  seg[segments_dir]
  idx[index_jsonl]
  systemd --> daemon
  daemon --> perf
  perf --> seg
  daemon --> idx
  export[export_sh]
  seg --> export
  idx --> export
  export --> folded[stacks_folded]
  export --> svg[flamegraph_svg]
```

### 轮转与保留

- 每段文件名含 **起止 epoch**，保留与索引重建可直接基于文件名与文件系统。
- 每次 `prune_segments`：先按 `RETENTION_DAYS` 删除过期文件；若 `MAX_DISK_MB>0`，再按总字节删 **结束时间最早** 的段，直到低于上限；最后 **重写** `index.jsonl` 与磁盘一致。

### 安全与资源

- 降低干扰：`Nice=10`（unit 中）；可按需加 `CPUQuota`（注意与 perf 自身开销的平衡）。
- 建议使用专用系统用户运行服务，并最小化权限（capabilities / sudoers 由平台决定）。
- 采样率与分段时长决定磁盘与 CPU 开销；生产应显式评估默认值。

### 已知限制

- 符号解析、内核栈与用户栈版本与 `linux-tools` / 内核一致性相关；不自动安装 debuginfo。
- 多段合并为近似合并（按折叠栈字符串相加计数），极端符号不一致时解读需谨慎。
- macOS 不支持本采集路径；仅作开发与文档环境。

---

## 仓库结构

| 路径 | 说明 |
|------|------|
| `bin/continuous-perf-daemon.sh` | 采集守护进程 |
| `bin/continuous-perf-export.sh` | 导出与火焰图 |
| `lib/continuous-perf-common.sh` | 共享函数 |
| `systemd/continuous-perf.service` | systemd 单元示例 |
| `etc/continuous-perf.env.example` | 环境变量模板 |
| `docs/DATA_LAYOUT.md` | 目录与 JSON schema |
| `.cursor/skills/continuous-linux-cpu-profiling/SKILL.md` | Cursor Skill（事故排障流程） |
