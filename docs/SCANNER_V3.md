# Storage Scanner 3.0

**Priority P0.** Approved direction; implementation and performance gains remain unverified. Companion: [Product](V3_SPEC.md), [Architecture](V3_ARCHITECTURE.md), [Testing](V3_TESTING.md), [Roadmap](V3_ROADMAP.md).

## Baseline and goals

The earlier V2 repository review reported background isolates, cached startup, keyset pagination, scan checkpoints, resumable work and a 100,000-file debug-VM benchmark (2.981 s before optimisation, 2.630 s after; cache load 247 ms, explorer root build 328 ms, in-memory search 97 ms, peak RSS 232.3 MiB after). These are historical reported results, not independently reproduced here. They must not be compared directly to a new release-mode benchmark without matching coverage, hardware, datasets and cache conditions.

| Metric | Proposed goal |
|---|---|
| Full scan throughput | Aim for at least 2× V2 on controlled benchmarks, where achievable |
| Stretch throughput | Up to 5× (not a guarantee or release claim) |
| Cached application startup | < 1 s |
| Cached folder navigation | < 100 ms |
| Common indexed queries | < 200 ms |
| First useful results | Within 1 s where practical |
| Incremental refresh | Proportional to changed data where events are reliable |
| Collection scale | 1 million+ files |
| UI | Target smooth 60 FPS interaction during scans |
| Memory | Bounded growth; no unbounded per-file accumulation |
| Correctness | No known double counting; equivalent coverage and accurate stale/error states |

For illustration only, applying 2×, 3× and 5× to the reported 2.63 s result yields approximately 1.315 s, 0.877 s and 0.526 s. These are arithmetic targets, not measurements.

## Requirements

- SCN-01 — Profile V2 before changing architecture.
- SCN-02 — Eliminate unnecessary repeated traversal across features.
- SCN-03 — Bounded parallel directory enumeration.
- SCN-04 — Adaptive concurrency for HDD, SSD, NVMe and external storage.
- SCN-05 — Minimise unnecessary metadata calls.
- SCN-06 — Separate basic metadata from expensive content analysis.
- SCN-07 — Show cached results immediately, refresh in background.
- SCN-08 — Stream useful discovery results during initial scans.
- SCN-09 — Incremental scanning of changed files and directories.
- SCN-10 — Linux filesystem notifications plus reconciliation of missed events.
- SCN-11 — Detect moves/renames via validated filesystem identity.
- SCN-12 — Maintain incremental directory-size aggregates.
- SCN-13 — Batched prepared SQLite statements and transactions.
- SCN-14 — Appropriate SQLite WAL configuration.
- SCN-15 — Persistent checkpoints and resumable scanning.
- SCN-16 — Bounded-memory processing of large collections.
- SCN-17 — Lazy hashing, thumbnails and media analysis.
- SCN-18 — Reuse valid cached fingerprints and metadata.
- SCN-19 — Safely exclude virtual filesystems and unsupported locations.
- SCN-20 — Prevent symlink loops, accidental mount traversal and duplicate accounting.
- SCN-21 — Prioritise user-visible work over background indexing.
- SCN-22 — Pause, resume and cancel without index corruption.
- SCN-23 — Accurate coverage, progress, skipped-location and error reporting.
- SCN-24 — Low-power, balanced and maximum-speed profiles.
- SCN-25 — Support at least one million indexed files with acceptable usability.
- SCN-26 — Keep expensive filesystem/database work off the UI isolate.
- SCN-27 — Evaluate native alternatives only if optimised Dart remains a demonstrated bottleneck; production native implementation deferred unless scope is approved.

## Proposed pipeline

    Filesystems / watched roots / external volumes
        -> Initial enumeration OR incremental events OR reconciliation
        -> Bounded metadata workers
        -> Batched index writer + directory aggregates
        -> Progressive query results
        -> Optional classification / fingerprints / thumbnails

1. Discovery: enumerate directories, record coverage and errors.
2. Basic metadata: paths, type, size, timestamps and validated identity.
3. Aggregation: update category/parent totals and indexes; publish results.
4. Classification: supported cache, application/project and Inbox suggestions.
5. Deep analysis: exact hashes, perceptual comparison, thumbnails on demand.

Stages 4 and 5 must not block basic storage overview. All features consume the same persistent index: Explorer, cleanup, Best Copy, Inbox, search, history, projects and drives.

## Engineering guidance (proposed; validate with profiling)

- Limit worker queue size and number of outstanding I/O requests; prefer sequential access on slow rotational media, adaptive parallelism on SSD.
- Collect only the metadata required for each stage; avoid per-file shell processes or per-row database transactions.
- Use a bounded writer queue with transactions; tune batch size and indexes based on measured contention and read/write cost. Use isolates for heavy work.
- Track scan generations, roots, volume identity and completion state. Do not mark files missing on partial scans, permission failures or drive disconnection. Stale queries must be visibly marked.
- Reconcile event overflows, offline changes, watcher loss and changes during enumeration. Do not assume a directory mtime alone proves all descendants unchanged.
- Revalidate device/inode and change metadata before reusing hashes; guard against inode reuse and file changes during hashing. Hard-link logical totals and physical allocated totals must be separately defined; shared/reflink storage may be an estimate.
- Checkpoint only durable progress; recover idempotently after interruption. Query partial results without displaying them as complete.
- Add no privileged whole-disk scanning by default. Normal scans operate within the user's existing filesystem access; show inaccessible areas.
- Respect privacy exclusions, filesystem boundaries, protected locations and mount identity.
- Provide resource profiles: Low power (conservative on battery/background), Balanced (default adaptive), Maximum speed (foreground, bounded by system/drive conditions). No hardcoded CPU percentage promise.

## Optimisation sequence

1. Measure V2 in release mode and isolate time spent enumerating, statting, aggregating, persisting and rendering.
2. Remove repeated scans and redundant metadata calls.
3. Batch writes, index queries and aggregate deltas.
4. Measure bounded parallel enumeration and storage-specific concurrency.
5. Reconcile filesystem events and avoid rehashing unchanged files.
6. Profile memory/CPU/I/O and optimise thumbnail and service initialisation.
7. Compare on identical workload and correctness criteria. If native code is justified, document evidence and request scope approval before implementation.

See PRF-01–10 in [Testing](V3_TESTING.md). No performance gain may come from skipping required coverage, bypassing protection or misrepresenting partial results.
