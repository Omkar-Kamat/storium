# Performance & 100,000-File Benchmark (`release/2.0`)

Measured on `~/StorageKeeperSandbox/perf_100k` (100,000 files across 100 folders, 7 file types) using `AppDatabase.openAtPath` (SQLite WAL), `IsolateStorageScanner`, `LocalStorageExplorerService`, and `StorageExplorerPage` (`flutter test` debug VM).

## Before vs After (`fix/v2-performance-100k`)

| Metric (100,000 files) | Before | After | Change |
| --- | ---: | ---: | ---: |
| Full disk scan (`IsolateStorageScanner.startScan`) | 2,981 ms | 2,630 ms | -11.8% |
| Startup cache load (`loadCachedSnapshot`) | 327 ms | 247 ms | -24.5% |
| Explorer index build (`LocalStorageExplorerService.browse` root) | 409 ms | 328 ms | -19.8% |
| Folder drill-down (1,000 entries) | 7 ms | 9 ms | ~flat |
| In-memory search (`file_0042`, 100 matches across 100k files) | 97 ms | 97 ms | flat |
| Peak process memory (`ProcessInfo.maxRss`) | 232.8 MiB | 232.3 MiB | -0.5 MiB |
| 100,000-row virtualized scroll (`StorageExplorerPage`, debug `pump`) | 69.62 ms avg / 108.17 ms p95 (`drag`) | 63.49 ms avg / 96.29 ms p95 (`jumpTo`) | $O(1)$ virtualized `itemExtent` |

## Optimizations Applied

1. **Keyset Pagination (`ScanCacheRepository.getPageAfter`):**
   - Replaced $O(N^2)$ `LIMIT 5000 OFFSET N` SQLite scans in `IsolateStorageScanner`, `LocalStorageExplorerService`, and `LocalSmartCleanupService` with $O(\log N)$ primary-key seek (`WHERE path > ? ORDER BY path ASC LIMIT ?`).
2. **Positional Column Reads (`SqliteScanCacheRepository._mapRow`):**
   - Switched from string-keyed `row['column']` map lookups (600,000 lookups per 100k rows) to positional `row.columnAt(i)` reads.
3. **Zero-Copy Path Normalization (`LocalStorageExplorerService._rebuildIndex`):**
   - Reuses existing `ScanCacheEntry` instances when `ProtectedLocationFilter.normalizePath(row.path) == row.path`.
4. **Lazy Context Menu Construction (`StorageExplorerPage._ExplorerRow`):**
   - Switched `_ExplorerRow` from eager `contextMenuItems` list/closure allocation per visible row to lazy `contextMenuItemsBuilder` invoked only on right-click.
