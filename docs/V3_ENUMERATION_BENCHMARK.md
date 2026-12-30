# Storium V3 — Directory Enumeration Benchmark (`docs/V3_ENUMERATION_BENCHMARK.md`)

**Phase 1 Deliverable (SCN-03 to SCN-06, SCN-19, SCN-20, SCN-23, SCN-26).** Measured in **release mode** (`dart build cli`) on the exact same 4-profile synthetic fixtures (`deep_trees`, `flat_dirs`, `mixed_media`, `dev_projects` with `.git/` exclusions) as [`docs/V3_BASELINE.md`](V3_BASELINE.md).

---

## 1. Environment & Conditions

| Parameter | Value |
|---|---|
| **OS / Kernel** | Ubuntu 26.04.1 LTS (`resolute`), Linux `7.0.0-56-generic` (`x86_64`) |
| **CPU / RAM** | Intel Core i5-10300H (4 cores / 8 threads), 7.6 GiB RAM |
| **Storage** | `ext4` on `/dev/nvme0n1p5` (NVMe SSD, detected automatically as `StorageMediaClass.nvme`) |
| **Concurrency** | Bounded coordinator + `6` worker isolates (`AdaptiveConcurrencyPolicy` balanced profile on 8-thread NVMe) |
| **Metadata Engine** | Reusable-buffer `dart:ffi` POSIX `lstat` (Linux `x86_64`), zero per-file shell processes |
| **Harness** | [`benchmarks/enumeration_benchmark.dart`](../benchmarks/enumeration_benchmark.dart) |

---

## 2. Ground-Truth Correctness

Every run across 10K (5 runs), 100K (5 runs), and 1M (3 runs) verified:
- `correctnessVerified: true`
- `coverageStatus: complete`, `errorCount: 0`
- Exact match against `FixtureManifest`:
  - **10K:** `9,774` files, `2,474,560` logical bytes
  - **100K:** `97,728` files, `24,751,168` logical bytes
  - **1M:** `977,274` files, `247,514,560` logical bytes

---

## 3. Release-Mode Throughput Comparison vs. V2 Baseline

### Stage 1: Discovery Only (No per-file `lstat`) vs. V2 Enumeration Only

| Scale | V2 Sequential Median (p95) | V3 Parallel Discovery Median (p95) | Speedup |
|---|---:|---:|---:|
| **10K** | 460.08 ms (464.40 ms) | **46.79 ms** (49.98 ms) | **9.83×** |
| **100K** | 4,222.37 ms (6,184.01 ms) | **503.65 ms** (520.33 ms) | **8.38×** |
| **1M** | 25,976.02 ms (27,093.63 ms) | **5,786.97 ms** (6,645.93 ms) | **4.49×** |

### Stage 2: Enumeration + Basic Metadata (`PosixLstat` + `FileCategorizer`) vs. V2 Enumeration + Metadata

> Note: V3 Stage 2 also collects `st_dev`, `st_ino`, `st_nlink`, `st_blocks` (allocated size), and `st_mode` permissions, which V2's `FileStat.statSync` did not provide.

| Scale | V2 Sequential Median (p95) | V3 Parallel Metadata Median (p95) | Speedup |
|---|---:|---:|---:|
| **10K** | 543.08 ms (576.24 ms) | **66.72 ms** (69.08 ms) | **8.14×** |
| **100K** | 6,156.03 ms (6,201.77 ms) | **699.28 ms** (736.86 ms) | **8.80×** |
| **1M** | 34,127.57 ms (34,671.92 ms) | **8,532.67 ms** (8,869.11 ms) | **4.00×** |

---

## 4. Peak Memory (`VmHWM` / `VmRSS`)

| Scale | V3 Peak `VmHWM` | V3 End `VmRSS` |
|---|---:|---:|
| **10K** | 54.88 MiB | 54.81 MiB |
| **100K** | 83.64 MiB | 53.51 MiB |
| **1M** | **225.15 MiB** | **102.32 MiB** |

---

## 5. Limitations

- Tested on NVMe `ext4` only; HDD (`workerCount = 1`), SATA SSD, and external USB drives were not physically attached on this workstation (concurrency policy unit-tested).
- This benchmark covers enumeration and metadata collection only; SQLite batched writing and incremental aggregate updates are the next step (Prompt 7).
