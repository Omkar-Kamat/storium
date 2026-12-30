# Storium V3 — Final Performance Evidence Report (`PRF-04` to `PRF-10`)

**Date:** 2026-12-30  
**Branch:** `v3/develop` (base commit `c862fce`)  
**Baseline Compared Against:** [`docs/V3_BASELINE.md`](V3_BASELINE.md) (unmodified V2 release-build baseline)  
**Targets Evaluated Against:** [`docs/V3_TESTING.md`](V3_TESTING.md) §1  

---

## 1. Environment, Hardware & Limitations (`PRF-07`)

| Parameter | Measured Value |
|---|---|
| **OS / Kernel** | Ubuntu 26.04.1 LTS (`resolute`), Linux `7.0.0-56-generic` (`x86_64`) |
| **Desktop / Display** | Wayland (`wayland-0`) / XWayland (`DISPLAY=:0`), Impeller OpenGLESSDF |
| **CPU** | Intel Core i5-10300H @ 2.50 GHz (4 cores / 8 threads, max 4.50 GHz) |
| **RAM / Swap** | 7.6 GiB RAM, 3.8 GiB zram swap |
| **Filesystem & Storage** | `ext4` on `/dev/nvme0n1p5` (NVMe SSD, 234 GiB total, 115 GiB avail) |
| **Build Mode** | `dart build cli` (AOT release) & `flutter build linux --release` |
| **Concurrency** | `SharedIndexStorageScanner` + `ParallelDirectoryEnumerator` (`6` worker isolates, `StorageMediaClass.nvme`) |
| **Cache State** | Fresh SQLite DB per cold run; OS page cache **not** dropped via root `drop_caches` (matching `V3_BASELINE.md`) |
| **Hardware Limitation (`PRF-07`)** | `lsblk` confirmed no physical HDD, SATA SSD, or external USB drive is attached on this workstation; only NVMe `ext4` was benchmarked. |

---

## 2. Benchmark Datasets & Ground-Truth Correctness (`PRF-02`, `PRF-03`, `PRF-10`)

All runs used the exact same 4-profile synthetic fixture generator ([`benchmarks/fixture_generator.dart`](../benchmarks/fixture_generator.dart): `deep_trees`, `flat_dirs`, `mixed_media`, `dev_projects` with `.git/` excluded) under `/var/tmp` (`ext4` NVMe):

| Scale | Runs | On-Disk Files | Directories | Expected Scannable Files | Expected Scannable Bytes | Correctness (`PRF-10`) |
|---|---:|---:|---:|---:|---:|---|
| **10K** | 5 | 10,000 | 2,179 | 9,774 | 2,474,560 | `Pass` (all runs) |
| **100K** | 5 | 100,000 | 21,531 | 97,728 | 24,751,168 | `Pass` (all runs) |
| **1M** | 3 | 1,000,000 | 215,040 | 977,274 | 247,514,560 | `Pass` (all runs) |

Incremental runs apply a deterministic **1% mutation** (`0.5%` modified in place, `0.25%` deleted, `0.25%` newly added) before each scan.

---

## 3. End-to-End Scanner Results (`PRF-04`, V3 vs. V2 Baseline)

Measured via [`benchmarks/v3_scanner_benchmark.dart`](../benchmarks/v3_scanner_benchmark.dart) (`dart build cli` AOT release):

| Workload | 10K V2 Median | 10K V3 Median (p95) | 100K V2 Median | 100K V3 Median (p95) | 1M V2 Median | 1M V3 Median (p95) |
|---|---:|---:|---:|---:|---:|---:|
| **Cold Full Scan** (fresh DB) | 600.16 ms | **583.40 ms** (589.80) `1.03×` | 5,951.51 ms | **7,364.46 ms** (7,624.11) `0.81×` | 58,254.41 ms | **141,211.20 ms** (149,586.42) `0.41×` |
| **Warm Full Walk** (no watcher) | 471.26 ms | **642.18 ms** (753.26) `0.73×` | 5,577.31 ms | **6,064.23 ms** (6,286.32) `0.92×` | 44,975.67 ms | **78,104.46 ms** (83,074.55) `0.58×` |
| **Warm Watcher Fast Path** (0 dirty dirs) | 595.99 ms | **17.73 ms** (17.81) **`33.61×`** | 5,338.87 ms | **6,150.54 ms** (6,452.91) `0.87×` | 45,535.95 ms | **75,828.77 ms** (76,593.47) `0.60×` |
| **Incremental (1% Mutation)** | 594.83 ms | **86.72 ms** (87.61) **`6.86×`** | 6,540.74 ms | **6,250.95 ms** (6,433.40) `1.05×` | 37,268.17 ms | **82,198.43 ms** (95,199.58) `0.45×` |

---

## 4. Stage Breakdown (`PRF-05`)

Isolated release-mode stage timings (`enumeration_benchmark.dart` and `wal_writer_benchmark.dart` with `wal_sync_normal_4k_16m`, `batchSize = 2500`):

| Stage | 10K V3 (vs V2) | 100K V3 (vs V2) | 1M V3 (vs V2) |
|---|---|---|---|
| **Discovery Only** (`ParallelDirectoryEnumerator`, `6` workers) | **50.34 ms** (`9.14×`) | **565.90 ms** (`7.46×`) | **5,638.69 ms** (`4.61×`) |
| **Enumeration + Metadata** (`PosixLstat` + `FileCategorizer`) | **70.51 ms** (`7.70×`) | **798.69 ms** (`7.71×`) | **8,450.69 ms** (`4.04×`) |
| **DB Writing + Incremental Dir Aggregates** (`BatchedIndexWriter`, FTS5 triggers) | **336 ms** (`30,390` entries/s) | **4,241 ms** (`24,075` entries/s) | **52,476 ms** (`19,457` entries/s) |
| **Separate Post-Scan Aggregation Pass** | **0 ms** (inline) | **0 ms** (inline) | **0 ms** (inline vs V2 `2,035.79 ms`) |

**Why V3 DB writing increased from Phase 1 (`28.92 s` → `52.48 s` at 1M):** Adding the FTS5 virtual table (`index_entries_fts`) with `INSERT`/`UPDATE`/`DELETE` triggers and schema v8 metadata columns (`file_extension`, `volume_id`, etc.) increased per-row SQLite write cost by ~`23.5 s` at 1M while keeping `VmHWM` strictly bounded at `67.2 MiB`.

**Why 1M end-to-end `coldFullScan` is `141.21 s` (`8.45 s` enum + `52.48 s` DB = `60.93 s` core work + `~80.28 s` overhead):**
1. `DefaultIndexScanCoordinator._emitStreamingSnapshot` executes `UnifiedIndexRepository.computeVolumeAccounting` (`GROUP BY COALESCE(device_id, -1), inode` full-table scan over `index_entries`) every `250 ms` on the same SQLite connection while `BatchedIndexWriter` is actively writing 1M rows.
2. `InotifyFilesystemWatcher` enforces `maxWatchedDirectories = 8192`; at 100K (`21,531` dirs) and 1M (`215,040` dirs), `_watchBudgetExhausted` safely forces `fullReconciliation` instead of risking missed events (`PRF-10`).

---

## 5. Startup, Search, Memory & UI Frame Time (`PRF-06`)

### Startup, Search Latency & Peak Memory

| Metric | 10K V2 → V3 | 100K V2 → V3 | 1M V2 → V3 | V3 Target | Status |
|---|---:|---:|---:|---|---|
| **Cached Startup (`loadCachedSnapshot`)** | 23.39 → **0.23 ms** | 207.09 → **0.22 ms** | 2,444.81 → **0.25 ms** (`9,779×`) | `< 1,000 ms` | **MET** |
| **Explorer Root Open (`browse`)** | 40.93 → **0.32 ms** | 636.69 → **0.33 ms** | 5,317.62 → **0.34 ms** (`15,640×`) | `< 100 ms` | **MET** |
| **SQLite Search (`queryEntriesKeyset`)** | 2.89 → **0.94 ms** | 26.47 → **14.42 ms** | 201.39 → **174.82 ms** | `< 200 ms` | **MET** (median) |
| **Fast Navigation Search (`Ctrl+K`)** | 2.81 → **1.52 ms** | 26.49 → **6.57 ms** | 206.27 → **98.98 ms** (`2.08×`) | `< 200 ms` | **MET** (median) |
| **Peak `VmHWM`** | 85.82 → **123.23 MiB** | 235.24 → **200.75 MiB** | 673.14 → **636.08 MiB** | Bounded | **MET** |

### UI Frame Rendering (`v3_frame_benchmark.dart`, 100K Release Impeller)

| Metric | V2 Baseline | V3 Measured | Target | Status |
|---|---:|---:|---|---|
| **Frames Recorded** | 304 | 2 | — | — |
| **Build Duration (median / max)** | 1.60 / 4.21 ms | 1.91 / 3.82 ms | — | — |
| **Raster Duration (median / max)** | 0.79 / 52.44 ms | 36.66 / 64.58 ms | — | — |
| **Total Frame Span (median / max)** | 4.38 / 175.51 ms | **263.88 / 463.14 ms** | `< 16.67 ms` (60 FPS) | **NOT MET** |
| **Frames > 16.67 ms** | 11 / 304 (3.6%) | **2 / 2 (100%)** | Smooth 60 FPS | **NOT MET** |
| **Peak `VmHWM`** | 319.31 MiB | 327.87 MiB | Bounded | **MET** |

---

## 6. Target Scorecard: Met vs. Not Met

| Target (`V3_TESTING.md` §1) | Status | Explanation |
|---|---|---|
| **Cached startup `< 1 s`** | **MET** | `0.25 ms` at 1M (`9,779×` faster than V2) via O(1) `index_directory_aggregates` root lookup. |
| **Cached folder opening `< 100 ms`** | **MET** | `0.34 ms` at 1M (`15,640×` faster than V2) via keyset pagination and precomputed aggregates. |
| **Common indexed search `< 200 ms`** | **MET** | `98.98 ms` median (`Ctrl+K`) and `174.82 ms` median (SQLite keyset) at 1M; note 1M p95 tail (`473.96 ms` / `228.87 ms`) on cold cache. |
| **Collection scale `1M+` & accounting** | **MET** | `977,274` scannable files verified exact (`correctnessVerified: true`) with bounded `636.08 MiB` `VmHWM`. |
| **Enumeration throughput `>= 2×` V2** | **MET** | `4.04×`–`7.71×` faster enumeration + `PosixLstat` metadata across 10K, 100K, and 1M. |
| **End-to-end initial scan `>= 2×` V2** | **NOT MET** | `1.03×` at 10K, `0.81×` at 100K, `0.41×` at 1M (`141.21 s` vs `58.25 s`). Root cause: periodic `computeVolumeAccounting` `GROUP BY` full-table scans during active writes + FTS5 trigger write cost. |
| **Proportional incremental refresh** | **PARTIAL** | **MET** at 10K (`17.73 ms` 0-dirty / `86.72 ms` 1% mutation); **NOT MET** at 100K/1M because `InotifyFilesystemWatcher` caps watches at `8,192` directories and falls back to `fullReconciliation` to guarantee zero missed events (`PRF-10`). |
| **Smooth 60 FPS UI during active scan** | **NOT MET** | `BatchedIndexWriter` executes SQLite `BEGIN IMMEDIATE ... COMMIT` transactions on the Flutter UI isolate during active initial scans (`2 / 2` frames > `16.67 ms`, max `463.14 ms`). |
| **HDD / SATA SSD / External USB (`PRF-07`)** | **NOT TESTED** | Physical HDD, SATA SSD, and external USB hardware were not attached on this workstation. |

---

## 7. Automated Regression Gates (`PRF-08`, `PRF-10`)

Empirical tolerances were derived from the observed repeat-run spread (`max / median` = `1.005×`–`1.173×` for scans; `1.100×`–`1.309×` for SQLite search; sub-millisecond startup jitter `+15 ms` floor):

- **Baseline & Tolerances:** [`benchmarks/regression_baselines.json`](../benchmarks/regression_baselines.json) (`+25%` + `25 ms` scan, `+30%` + `15 ms` startup, `+25%` + `10 ms` search, `+20%` + `16 MiB` memory, strict `correctnessVerified == true`).
- **Gate Evaluator:** [`benchmarks/regression_gate.dart`](../benchmarks/regression_gate.dart) — evaluated **30 / 30 checks PASSED** across `10k`, `100k`, `1m`, and `frame_100k`.
- **Reproducible Runner:** [`benchmarks/run_v3_benchmarks.sh`](../benchmarks/run_v3_benchmarks.sh).
- **CI Test Suite:** [`test/core/scanner/performance_regression_gate_test.dart`](../test/core/scanner/performance_regression_gate_test.dart) — unit-tests gate pass/fail & `PRF-10` correctness enforcement plus a live 1K-file smoke gate.
