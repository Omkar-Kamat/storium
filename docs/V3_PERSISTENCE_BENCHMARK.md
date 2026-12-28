# Storium V3 — Persistence & WAL Benchmark (Prompt 7)

Release-mode measurements (`dart build cli`) of [`BatchedIndexWriter`](../lib/core/scanner/batched_index_writer.dart) writing unified index entries (`index_entries`) and incremental directory-size aggregates (`index_directory_aggregates`) to SQLite on Linux `ext4` NVMe.

## 1. WAL & Batch-Size Tuning (100,000 Files / 102,101 Total Entries)

| WAL Profile | `synchronous` | `wal_autocheckpoint` | `cache_size` | `temp_store` | Batch Size | Elapsed (ms) | Throughput (entries/s) | Peak `VmHWM` |
|---|---|---|---|---|---|---|---|---|
| `wal_sync_full_default` | `FULL` | `1000` | `-2000` (2 MiB) | `DEFAULT` | `1000` | 2,599 | 39,285 | 22.6 MiB |
| `wal_sync_full_default` | `FULL` | `1000` | `-2000` (2 MiB) | `DEFAULT` | `2500` | 2,346 | 43,521 | 47.3 MiB |
| `wal_sync_full_default` | `FULL` | `1000` | `-2000` (2 MiB) | `DEFAULT` | `5000` | 2,447 | 41,725 | 49.0 MiB |
| `wal_sync_normal_4k_16m` | `NORMAL` | `4000` | `-16384` (16 MiB) | `MEMORY` | `1000` | 2,640 | 38,675 | 63.3 MiB |
| **`wal_sync_normal_4k_16m`** | **`NORMAL`** | **`4000`** | **`-16384` (16 MiB)** | **`MEMORY`** | **`2500`** | **2,230** | **45,785** | **63.9 MiB** |
| `wal_sync_normal_4k_16m` | `NORMAL` | `4000` | `-16384` (16 MiB) | `MEMORY` | `5000` | 2,319 | 44,028 | 64.7 MiB |
| `wal_sync_normal_8k_32m` | `NORMAL` | `8000` | `-32768` (32 MiB) | `MEMORY` | `1000` | 2,386 | 42,792 | 82.3 MiB |
| `wal_sync_normal_8k_32m` | `NORMAL` | `8000` | `-32768` (32 MiB) | `MEMORY` | `2500` | 2,141 | 47,688 | 83.0 MiB |
| `wal_sync_normal_8k_32m` | `NORMAL` | `8000` | `-32768` (32 MiB) | `MEMORY` | `5000` | 2,154 | 47,401 | 84.2 MiB |

### Chosen Production Defaults

- **SQLite PRAGMAs ([`AppDatabase.openAtPath`](../lib/core/database/app_database.dart)):**
  - `PRAGMA journal_mode = WAL`
  - `PRAGMA synchronous = NORMAL`
  - `PRAGMA wal_autocheckpoint = 4000`
  - `PRAGMA cache_size = -16384` (16 MiB bounded page cache)
  - `PRAGMA temp_store = MEMORY`
  - `PRAGMA busy_timeout = 5000`
- **Batch Size ([`BatchedIndexWriterConfig`](../lib/core/scanner/batched_index_writer.dart)):** `2500` entries per transaction (consistently fastest across all WAL profiles without inflating `8k_32m` RSS).

## 2. 1,000,000-File Bounded-Memory Verification (`wal_sync_normal_4k_16m`, `batchSize = 2500`)

- **Workload:** `1,000,000` files + `21,001` directories (`1,021,001` total entries) across `409` batched transactions with incremental `index_directory_aggregates` updates and `directoryCacheCapacity = 32768`.
- **Elapsed:** `28,924 ms` (**35,299 entries/s**).
- **Peak `VmHWM`:** **`67.7 MiB`** (only `+3.8 MiB` over the `100K` run's `63.9 MiB`, confirming strictly bounded memory at 1M-file scale).
