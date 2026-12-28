# Storium V3 — Phase 1 Report: Scanner 3.0, Shared Index & Consumer Migration

**Date:** 2026-12-28
**Branch:** `v3/develop`
**Baseline Compared Against:** [`docs/V3_BASELINE.md`](V3_BASELINE.md) (unmodified V2 release-build baseline)
**Targets Evaluated Against:** [`docs/V3_TESTING.md`](V3_TESTING.md) §1

---

## 1. Discovery Consumer Migration Summary (`CON-01`, `CON-02`, `SCN-02`)

Every discovery consumer has been migrated onto the V3 shared SQLite index (`index_volumes`, `index_scan_sessions`, `index_entries`, `index_directory_aggregates`, `index_entry_analysis`) and V3 scanner/enumeration primitives behind a safe transition, with parity verified in [`test/core/scanner/shared_index_consumer_parity_test.dart`](../test/core/scanner/shared_index_consumer_parity_test.dart):

| Consumer | Implementation | Shared Index / V3 Primitive Used | Redundant Traversal Removed? |
|---|---|---|---|
| **Dashboard / Home** | [`SharedIndexStorageScanner`](../lib/features/dashboard/data/shared_index_storage_scanner.dart) | `IndexScanCoordinator`, `UnifiedIndexRepository`, `IndexDirectoryAggregate` | Replaced `IsolateStorageScanner` in `lib/main.dart` |
| **Explorer** | [`LocalStorageExplorerService`](../lib/features/storage/data/local_storage_explorer_service.dart) | `UnifiedIndexRepository` (`getByPath`, `getDirectoryAggregate`, `listChildAggregates`, `listChildrenKeyset`, `queryEntriesKeyset`) | Zero full-table RAM index rebuilds when `unifiedIndexRepository` is provided |
| **Cleanup** | [`LocalSmartCleanupService`](../lib/features/storage/data/local_smart_cleanup_service.dart) | `UnifiedIndexRepository` + `IndexScanCoordinator` for build-output dirs, large files, and old files | Yes (`_appendFromUnifiedIndex` avoids root walk when indexed; `scanCacheRepository` fallback kept only when `unifiedIndexRepository == null`) |
| **Duplicates** | [`LocalDuplicateService`](../lib/features/cleanup/data/local_duplicate_service.dart) | `UnifiedIndexRepository` + `LazyAnalysisService` (`partialHash` & `sha256` with `CON-02` revalidation) + `ParallelDirectoryEnumerator` fallback | Yes (removed ad-hoc `_runScanInIsolate` `listSync` crawler) |
| **Inbox** | [`LocalFileInboxService`](../lib/features/file_inbox/data/local_file_inbox_service.dart) | `UnifiedIndexRepository` + `IndexScanCoordinator` + `ParallelDirectoryEnumerator` fallback | Yes (removed `_scanFoldersInIsolate` / `_walkDirectory` `listSync` crawler) |
| **Search (`Ctrl+K`)** | [`LocalFastNavigationService`](../lib/features/fast_navigation/data/local_fast_navigation_service.dart) | `UnifiedIndexRepository.queryEntriesKeyset` (files + folders, offline volume labelling) | Uses shared index directly in `lib/main.dart` |
| **History (Timeline)** | [`LocalStorageTimelineService`](../lib/features/storage/data/local_storage_timeline_service.dart) + `SharedIndexStorageScanner` | `SharedIndexStorageScanner._persistDailySnapshots` writes `scan_snapshots` from `index_directory_aggregates` | Zero extra traversal; populated from shared index |
| **Projects** | [`LocalDeveloperRepoService`](../lib/features/developer/data/local_developer_repo_service.dart), [`LocalDeveloperCacheService`](../lib/features/developer/data/local_developer_cache_service.dart) | `UnifiedIndexRepository` (`getByPath`, `listChildAggregates`, `listChildrenKeyset`) for indexed repo sizes & regenerable artifact dirs | Indexed repos avoid re-walking `node_modules`/`build`/`target` |
| **Drives** | [`LinuxExternalDriveService`](../lib/features/external_drives/data/linux_external_drive_service.dart) | `IndexVolumeRepository` online/offline reconciliation (`setOnlineState`, preserving offline entries) | Fixed early-return bug when all drives unmount so `isOnline = false` is always persisted |

---

## 2. Release-Build Benchmark Comparison (V3 vs V2 Baseline)

### Test Conditions (Identical to [`docs/V3_BASELINE.md`](V3_BASELINE.md))
- **Harness:** `dart build cli` (AOT release binary) on [`benchmarks/v3_scanner_benchmark.dart`](../benchmarks/v3_scanner_benchmark.dart) & `flutter build linux --release -t benchmarks/v3_frame_benchmark.dart`.
- **Fixture:** [`benchmarks/fixture_generator.dart`](../benchmarks/fixture_generator.dart) (`deep_trees`, `flat_dirs`, `mixed_media`, `dev_projects` with `.git/` excluded) on `/var/tmp` (`ext4` NVMe SSD).
- **Scales & Coverage:**
  - **10K:** `10,000` on-disk files, `2,179` dirs, `9,774` scannable files, `2,474,560` bytes (`5` runs).
  - **100K:** `100,000` on-disk files, `21,531` dirs, `97,728` scannable files, `24,751,168` bytes (`5` runs).
  - **1M:** `1,000,000` on-disk files, `215,040` dirs, `977,274` scannable files, `247,514,560` bytes (`3` runs).
- **Correctness Verified (`correctnessVerified: true`):** `Pass` across all runs at **10K**, **100K**, and **1M**.

### 2.1 End-to-End Scanner Results (Median ms, V3 vs V2)

| Workload | 10K V2 | 10K V3 (Speedup) | 100K V2 | 100K V3 (Speedup) | 1M V2 | 1M V3 (Speedup) |
|---|---:|---:|---:|---:|---:|---:|
| **Cold Full Scan** (fresh DB) | 600.16 ms | **307.08 ms** (`1.95×`) | 5,951.51 ms | **4,178.56 ms** (`1.42×`) | 58,254.41 ms | **128,401.86 ms** (`0.45×` — slower) |
| **Warm Full Reconciliation** (no watcher) | 471.26 ms | **219.59 ms** (`2.15×`) | 5,577.31 ms | **2,152.22 ms** (`2.59×`) | 44,975.67 ms | **26,044.94 ms** (`1.73×`) |
| **Warm Watcher Fast Path** (0 dirty dirs) | 595.99 ms | **17.71 ms** (`33.65×`) | 5,338.87 ms | **2,237.21 ms** (`2.39×`*) | 45,535.95 ms | **29,558.12 ms** (`1.54×`*) |
| **Incremental (1% Mutation)** | 594.83 ms | **61.88 ms** (`9.61×`) | 6,540.74 ms | **2,469.96 ms** (`2.65×`*) | 37,268.17 ms | **26,306.25 ms** (`1.42×`*) |

*\*Note on 100K & 1M Watcher/Incremental:* `InotifyFilesystemWatcher` defaults to `maxWatchedDirectories = 8192`. Since 100K (`21,531` dirs) and 1M (`215,040` dirs) exceed `8,192` directories, `_watchBudgetExhausted` safely forces `fullReconciliation` instead of risking missed events (`PRF-10`). During benchmarking we caught and fixed a bug where `_watchBudgetExhausted` was cleared after the first `drainEvents()`, which had caused 244 newly created files to be missed on run 1 at 100K.

### 2.2 Startup, Search Latency & Peak Memory (`PRF-06`)

| Metric | 10K V2 → V3 | 100K V2 → V3 | 1M V2 → V3 | V3 Target | Status |
|---|---:|---:|---:|---|---|
| **Cached Startup (`loadCachedSnapshot`)** | 23.39 → **0.24 ms** (`97×`) | 207.09 → **0.22 ms** (`941×`) | 2,444.81 → **0.26 ms** (`9,403×`) | `< 1,000 ms` | **MET** |
| **Explorer Root Open (`browse`)** | 40.93 → **0.25 ms** (`164×`) | 636.69 → **0.26 ms** (`2,449×`) | 5,317.62 → **0.33 ms** (`16,114×`) | `< 100 ms` | **MET** |
| **SQLite Search (`queryEntriesKeyset` / `searchByPath`)** | 2.89 → **0.94 ms** | 26.47 → **14.02 ms** | 201.39 → **145.54 ms** | `< 200 ms` | **MET** |
| **Fast Navigation Search (`Ctrl+K`)** | 2.81 → **0.95 ms** | 26.49 → **14.17 ms** | 206.27 → **148.74 ms** | `< 200 ms` | **MET** |
| **Peak `VmHWM`** | 85.82 → **112.00 MiB** | 235.24 → **232.66 MiB** | 673.14 → **658.85 MiB** | Bounded | **MET** |

### 2.3 100K UI Frame Rendering (`v3_frame_benchmark.dart`)

| Metric | V2 Baseline | V3 Measured | Target | Status |
|---|---:|---:|---|---|
| **Frames Recorded** | 304 | 2 | — | — |
| **Max Frame Span** | 175.51 ms | 372.72 ms | `< 16.67 ms` (60 FPS) | **NOT MET** |
| **Frames > 16.67 ms** | 11 / 304 (3.6%) | 2 / 2 (100%) | Smooth 60 FPS | **NOT MET** |
| **Peak `VmHWM`** | 319.31 MiB | 326.92 MiB | Bounded | **MET** |

---

## 3. Honest Target Assessment: Met vs. Not Met (and Why)

### Targets Met
1. **Cached Startup (`< 1 s`):** **0.26 ms** at 1M (`9,403×` faster than V2's `2,444.81 ms`). Achieved via O(1) lookup of `index_directory_aggregates` for the root entry.
2. **Cached Folder Opening (`< 100 ms`):** **0.33 ms** at 1M (`16,114×` faster than V2's `5,317.62 ms`). Achieved via keyset-paginated `listChildrenKeyset` + `listChildAggregates` instead of loading 1M rows into RAM.
3. **Common Indexed Search (`< 200 ms`):** **148.74 ms** at 1M (`145.54 ms` SQLite query), down from `206.27 ms` in V2.
4. **Scale & Correctness:** 1M+ files (`977,274` scannable) verified exact (`correctnessVerified: true`) across cold, warm, watcher, and incremental runs with bounded memory (`658.85 MiB` `VmHWM`, lower than V2's `673.14 MiB`).
5. **10K Incremental & Watcher Fast Path:** **17.71 ms** (0-dirty) and **61.88 ms** (1% mutation) when the directory tree fits within `InotifyFilesystemWatcher.maxWatchedDirectories` (`8,192`).

### Targets NOT Met (and Root Causes)
1. **Initial Cold Scan `>= 2×` V2 at 100K/1M (Met `1.95×` at 10K, `1.42×` at 100K, `0.45×` at 1M — `128.40 s` vs V2 `58.25 s`):**
   - **Why:** While `ParallelDirectoryEnumerator` runs in `8.53 s` at 1M and standalone `BatchedIndexWriter` runs in `28.92 s` at 1M, `DefaultIndexScanCoordinator._emitStreamingSnapshot` queries `UnifiedIndexRepository.computeVolumeAccounting` (`GROUP BY COALESCE(device_id, -1), inode` full-table scan over `index_entries`) every `250 ms` on the same SQLite connection while `BatchedIndexWriter` is actively writing 1M rows, causing severe SQLite read/write contention and quadratic overhead as the table grows.
2. **Proportional Incremental Refresh at 100K/1M (`~2.47 s` / `~26.31 s`):**
   - **Why:** `InotifyFilesystemWatcher` caps `maxWatchedDirectories` at `8,192` (`21,531` dirs at 100K, `215,040` dirs at 1M). When the cap is exceeded, correctness (`PRF-10`) requires falling back to `fullReconciliation` (`26.04 s` at 1M, still `1.73×` faster than V2). Raising the default cap (bounded by `/proc/sys/fs/inotify/max_user_watches`) or watching only active/top-level roots with fanotify/subtree watches is needed for proportional 1M incremental refresh.
3. **60 FPS UI During Active Initial Scan (`v3_frame_benchmark.dart`):**
   - **Why:** `DefaultPersistentScanService` / `BatchedIndexWriter` currently executes SQLite `BEGIN IMMEDIATE ... COMMIT` batch transactions on the caller (Flutter UI) isolate, blocking the UI event loop during heavy initial writes. Moving `BatchedIndexWriter` / `DefaultPersistentScanService` into a dedicated background writer isolate (similar to `IsolateStorageScanner`) will eliminate UI isolate stalls during active indexing.
