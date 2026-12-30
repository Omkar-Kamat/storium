# Storium V2 Performance Baseline (`docs/V3_BASELINE.md`)

**Phase 0 Deliverable (PRF-01 to PRF-06).** Measured on unmodified V2 (`v2.0.0` + V3 docs/audit) in **release mode** before any Scanner 3.0 optimisations.

> **Historical Context Disclaimer:** Do **not** compare these measurements directly against the historical V2 handoff figure (`2.630 s` for 100K files in debug VM). Build mode (AOT release vs debug VM), dataset composition (4-profile synthetic fixture including 21,531 directories and `.git` exclusions vs earlier 100K fixture), hardware state, and scan coverage differ.

---

## 1. Environment & Test Conditions

| Parameter | Measured Value |
|---|---|
| **Git Commit** | `82cb57c` (`82cb57cd900f59f9e3f36c176aedcdd8137de236`) |
| **OS / Kernel** | Ubuntu 26.04.1 LTS (`resolute`), Linux `7.0.0-56-generic` (`x86_64`) |
| **Desktop / Display** | Wayland (`wayland-0`) / XWayland (`DISPLAY=:0`), Impeller OpenGLESSDF |
| **CPU** | Intel Core i5-10300H @ 2.50 GHz (4 cores / 8 threads, max 4.50 GHz) |
| **RAM / Swap** | 7.6 GiB RAM, 7.8 GiB Swap |
| **Filesystem & Storage** | `ext4` on `/dev/nvme0n1p5` (NVMe SSD, 234 GiB total, 117 GiB free) |
| **Dart / Flutter SDK** | Flutter `3.50.3` (stable), Dart `3.14.3` |
| **Build Mode** | `dart build cli` (AOT release binary with `sqlite3` native assets) & `flutter build linux --release` |
| **Concurrency** | Unmodified V2 single worker isolate (`IsolateStorageScanner`) + UI/main isolate |
| **Cache State** | Fresh SQLite DB per cold run; OS page cache **not** dropped via root `drop_caches` (controlled repeat runs on newly generated NVMe `ext4` trees per [V3_TESTING.md](V3_TESTING.md)) |
| **Limitations** | Only NVMe `ext4` tested; HDD, SATA SSD, and external USB drives (PRF-07) were not attached on this workstation. 1M UI frame-time run deferred to Phase 1/3; 100K UI frame-time measured in release mode. |

---

## 2. Benchmark Harness & Fixture Datasets (PRF-02, PRF-03)

Harness location: [`benchmarks/`](../benchmarks/)
- [`benchmarks/fixture_generator.dart`](../benchmarks/fixture_generator.dart)
- [`benchmarks/scanner_benchmark.dart`](../benchmarks/scanner_benchmark.dart)
- [`benchmarks/frame_benchmark.dart`](../benchmarks/frame_benchmark.dart)
- [`benchmarks/bench_stats.dart`](../benchmarks/bench_stats.dart)
- [`benchmarks/run_benchmarks.sh`](../benchmarks/run_benchmarks.sh)

Each dataset is split equally (25% each) across four directory/file profiles under `/var/tmp` (`ext4` NVMe):
1. `deep_trees`: Depth-12 nested directory trees with files at intermediate and leaf levels.
2. `flat_dirs`: Wide flat directories (5,000 files per directory).
3. `mixed_media`: `.jpg`, `.png`, `.heic`, `.mp4`, `.mkv`, `.mp3`, `.flac`, `.pdf`, `.md`, `.zip` (256 B – 1 KiB payloads).
4. `dev_projects`: Simulated projects (`pubspec_*.yaml`, `src/*.dart`, `node_modules/**/*.js`, `build/out/*.o`, and `.git/objects/**`). `.git/` is skipped by `ProtectedLocationFilter` and tracked separately in ground truth.

| Scale | On-Disk Files | Directories | Expected Scannable Files | Expected Scannable Bytes | Generation Time | Correctness Verified |
|---|---:|---:|---:|---:|---:|---|
| **10K** | 10,000 | 2,179 | 9,774 | 2,474,560 | 262 ms | Pass (all runs) |
| **100K** | 100,000 | 21,531 | 97,728 | 24,751,168 | 1,599 ms | Pass (all runs) |
| **1M** | 1,000,000 | 215,040 | 977,274 | 247,514,560 | 12,092 ms | Pass (all runs) |

Incremental runs apply a deterministic **1% mutation** (`0.5%` modified in place, `0.25%` deleted, `0.25%` newly added) before each scan.

---

## 3. End-to-End Scanner Results (PRF-01, PRF-04)

Run counts: **5 runs** per case at 10K and 100K; **3 runs** per case at 1M.

| Workload | 10K Median (p95 / max) | 100K Median (p95 / max) | 1M Median (p95 / max) |
|---|---|---|---|
| **Cold Full Scan** (`forceFullRescan: true`, fresh DB) | **600.16 ms** (674.46 / 674.46 ms) | **5,951.51 ms** (7,434.42 / 7,434.42 ms) | **58,254.41 ms** (70,713.26 / 70,713.26 ms) |
| **Warm Full Walk** (no watcher, DB populated) | **471.26 ms** (485.82 / 485.82 ms) | **5,577.31 ms** (6,047.53 / 6,047.53 ms) | **44,975.67 ms** (45,163.00 / 45,163.00 ms) |
| **Warm Watcher Fast Path** (0 dirty dirs) | **595.99 ms** (637.51 / 637.51 ms) | **5,338.87 ms** (5,527.16 / 5,527.16 ms) | **45,535.95 ms** (45,556.08 / 45,556.08 ms) |
| **Incremental (1% Mutation)** (no watcher) | **594.83 ms** (653.24 / 653.24 ms) | **6,540.74 ms** (6,675.00 / 6,675.00 ms) | **37,268.17 ms** (38,026.09 / 38,026.09 ms) |

> **Key observation:** Even when `FolderWatcher` reports **0 dirty directories**, `warmWatcherZeroDirtyFastPath` still takes **45.54 s** at 1M because `_finalizeAndPersist` calls `folderWatcher.startWatching(rootPath)` on every completion, which walks all 215,040 directories sequentially to re-register watchers.

---

## 4. Stage Breakdown — Where Time Actually Goes (PRF-05)

Isolated release-mode stage timings (3 runs per scale, median / p95):

| Stage | 10K Median (p95) | 100K Median (p95) | 1M Median (p95) |
|---|---|---|---|
| **Enumeration only** (`Directory.list` + `exists` + `ProtectedLocationFilter`) | 460.08 ms (464.40 ms) | 4,222.37 ms (6,184.01 ms) | **25,976.02 ms** (27,093.63 ms) |
| **Enumeration + Metadata** (`statSync` + `FileCategorizer`) | 543.08 ms (576.24 ms) | 6,156.03 ms (6,201.77 ms) | **34,127.57 ms** (34,671.92 ms) |
| **Metadata only (derived)** | 111.84 ms (113.53 ms) | 1,979.40 ms (2,010.41 ms) | **8,695.90 ms** (8,794.62 ms) |
| **DB Writing** (`upsertBatch` 1,000 rows/tx) | 82.64 ms (86.34 ms) | 948.97 ms (1,032.39 ms) | **6,971.06 ms** (6,996.54 ms) |
| **Checkpoint Writes** (`settings` JSON upsert per 1,000 files) | 8.74 ms (9.23 ms) | 78.22 ms (97.61 ms) | **437.08 ms** (440.68 ms) |
| **Aggregation** (`getPageAfter(5000)` + `StreamingSnapshotAccumulator`) | 36.05 ms (38.57 ms) | 349.74 ms (371.91 ms) | **2,035.79 ms** (2,100.03 ms) |

### Bottleneck Attribution (1M Cold Scan = 58.25 s)
1. **Sequential single-isolate enumeration (~25.98 s / 44.6%):** `Directory.list(followLinks: false)` + `await currentDir.exists()` + `ProtectedLocationFilter.isProtected()` runs sequentially on one isolate across 215,040 directories.
2. **Per-file `statSync` + categorization (~8.70 s / 14.9%):** Synchronous `statSync()` per file even when `Directory.list` already knows entity type; `FileCategorizer` string/extension allocation per file.
3. **SQLite `scan_cache` batch upserts (~6.97 s / 12.0%):** 978 transactions of 1,000 rows each via `SqliteScanCacheRepository.upsertBatch` on the main isolate.
4. **Post-scan DB re-read for aggregation (~2.04 s / 3.5%):** `_finalizeAndPersist` re-reads all 977,274 rows from SQLite via keyset pagination (`getPageAfter(5000)`) instead of maintaining incremental directory/category aggregates.
5. **Remaining ~14.1 s (~24.2%) in end-to-end overhead:**
   - Copying `pendingDirs` (`<String>[...queue, currentDirPath]`) and `seenBatch` on every 1,000-file batch across `SendPort`/`ReceivePort`.
   - Cooperative `await Future<void>.delayed(Duration.zero)` yield every 250 files (~3,900 yields per 1M files).
   - `folderWatcher.startWatching` walking all directories on finalize.
   - `trackGlobalVanished` keeping a 977K-entry `Map<String, _CompactFileMeta>` in RAM and removing entries one by one.

---

## 5. Startup, Search Latency, Peak Memory & UI Frame Time (PRF-06)

### Startup & Search Latency

| Metric | 10K Median (p95 / max) | 100K Median (p95 / max) | 1M Median (p95 / max) | V3 Target |
|---|---|---|---|---|
| **Cached Startup (`loadCachedSnapshot`)** | 23.39 ms (32.52 / 32.52 ms) | 207.09 ms (208.99 / 208.99 ms) | **2,444.81 ms** (2,445.53 / 2,445.53 ms) | `< 1,000 ms` |
| **Explorer Root Index (`browse` cold index)** | 40.93 ms (50.34 / 50.34 ms) | 636.69 ms (756.89 / 756.89 ms) | **5,317.62 ms** (5,907.83 / 5,907.83 ms) | `< 100 ms` |
| **SQLite `searchByPath` (`LIKE '%q%'`)** | 2.89 ms (3.43 / 5.15 ms) | 26.47 ms (42.73 / 57.71 ms) | **201.39 ms** (236.89 / 236.89 ms) | `< 200 ms` |
| **`LocalFastNavigationService.search`** | 2.81 ms (3.55 / 4.40 ms) | 26.49 ms (39.00 / 50.60 ms) | **206.27 ms** (249.65 / 249.65 ms) | `< 200 ms` |

### Peak Memory (`VmHWM` / `VmRSS`)

| Scale | Peak `VmHWM` | End `VmRSS` |
|---|---:|---:|
| **10K** | 85.82 MiB | 56.43 MiB |
| **100K** | 235.24 MiB | 84.84 MiB |
| **1M** | **673.14 MiB** | 298.55 MiB |

### UI Frame Rendering (100K Release Build, Impeller, 304 frames)

Measured via `flutter build linux --release -t benchmarks/frame_benchmark.dart` during live 100K scan + `StorageExplorerPage` root/folder navigation:

| Metric | Min | Median | p95 | Max | Mean |
|---|---:|---:|---:|---:|---:|
| **UI Build Duration** | 0.00 ms | 1.60 ms | 2.69 ms | 4.21 ms | 1.59 ms |
| **Raster Duration** | 0.59 ms | 0.79 ms | 1.32 ms | 52.44 ms | 1.21 ms |
| **Total Frame Span** | 2.28 ms | 4.38 ms | 13.30 ms | **175.51 ms** | 7.45 ms |

- **Frames > 16.67 ms (60 FPS budget):** `11 / 304` (`3.6%`)
- **Frames > 33.33 ms (severe jank):** `8 / 304` (`2.6%`)
- **Peak `VmHWM` (Flutter UI + 100K scan + Explorer):** `319.31 MiB`
- **Root cause of 175.51 ms max frame stall:** Synchronous SQLite `upsertBatch` + `_finalizeAndPersist` + `LocalStorageExplorerService._rebuildIndex` executing on the Flutter UI isolate.
