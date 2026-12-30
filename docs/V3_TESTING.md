# Storium V3 — Testing and release acceptance

**Priority P0:** Performance benchmarks and regression tests. No new tests or measurements are claimed by this document. Use the current repository's testing tools and existing tests; expand them before replacing production services.

Related: [Spec](V3_SPEC.md) · [Architecture](V3_ARCHITECTURE.md) · [Scanner](SCANNER_V3.md) · [Authentication](AUTHENTICATION_V3.md) · [Roadmap](V3_ROADMAP.md).

## 1. Performance requirements

- PRF-01 — Reproducible V2 release-build baseline.
- PRF-02 — Datasets of 10K, 100K and 1M files.
- PRF-03 — Deep trees, flat directories, mixed media and development projects.
- PRF-04 — Separate cold-cache, warm-cache and incremental benchmarks.
- PRF-05 — Separate enumeration, metadata, aggregation and DB writing timings.
- PRF-06 — Startup, search latency, peak memory and UI frame rendering.
- PRF-07 — HDD, SATA SSD, NVMe and external USB tests where hardware available.
- PRF-08 — Automated regression gates with empirically determined tolerances.
- PRF-09 — Record results for every major scanner architecture change.
- PRF-10 — Reject optimisations that reduce correctness, coverage or safety.

Use identical datasets, hardware, cache conditions, build mode, permissions and scan coverage. Compare against known fixture ground truth before inferring speedups. Record hardware, OS/desktop, filesystem, CPU/RAM, dataset, build commit, cache state, concurrency settings, run count, timing median and tail, memory, error/coverage counts and any limitations. Separate IO-bound and CPU/DB-bound measurements. Prefer controlled repeat runs; do not require unsafe cache clearing on a user's production system.

| Metric | Proposed target |
|---|---|
| Initial scan | Aim >= 2× throughput over equivalent V2 benchmark; 5× stretch |
| Cached startup | < 1 s |
| Cached folder opening | < 100 ms |
| Common indexed search | < 200 ms |
| First useful scan results | Within 1 s where practical |
| Incremental refresh | Proportional to changed data |
| Scale | 1 million+ files |
| UI | Smooth 60 FPS target |
| Memory | Bounded; no unbounded per-file accumulation |
| Accounting | Correct against reference fixtures |

These goals are not observed results. The reported V2 100K debug-VM scan of 2.63 s is context only. Baseline and gate thresholds must be approved after profiling; explain unachieved goals and require explicit review instead of silently relaxing gates.

## 2. Suites

| Suite | Coverage |
|---|---|
| Unit | Scanner, index, parser, safety policy, filename/path validation, classifier, fingerprint cache |
| Integration | Database, filesystem, operations, native package adapters, Polkit and session state |
| End-to-end | Scan → review → organisation/rename → undo, cleanup → Recovery, maintenance |
| Fault injection | Crash at each journal/write boundary, disk full, permission denied, disconnect, interruptions |
| Filesystem | ext4, Btrfs, NTFS, exFAT where supported; symlinks, hard links, sparse files, odd filenames, permissions |
| Security | Real caller checks, typed arguments, scope, expiry and revocation, no arbitrary elevated invocation |
| Migration | Seeded V1/V2 DB, interrupted upgrade, rollback/restore, preferences/Recovery integrity |
| Performance | Startup, scan throughput, indexing, search, peak memory, frame time |
| Visual/accessibility | Light/dark, compact windows, keyboard-only, screen reader semantics, reduced motion |

All manual file-related testing in designated sandbox only (V2 repository rules identify ~/StorageKeeperSandbox). Use temporary fixtures and fakes for automated tests. Never test destructive workflows against real personal files. Real privileged integration tests must use isolated test machines/VMs with controlled accounts and packages.

## 3. Release gates

| Gate | Acceptance |
|---|---|
| Scanner correctness | Fixture counts and storage totals match reference; skipped/inaccessible roots not counted as complete |
| Scanner performance | Meaningful controlled improvement over V2; proposed goals assessed honestly |
| Incremental indexing | Created/changed/moved/deleted files reconciled, missed events repaired |
| Large collections | Million-file workloads remain usable, bounded memory |
| Authentication | One native authorisation for supported in-scope maintenance session/batch when policy permits |
| Privilege isolation | No password storage/logging, unrestricted root commands or root Flutter process |
| Safety | Protected targets blocked in every UI/CLI/automation/Labs path |
| Recovery | Supported recoverable operations restore files and supported metadata |
| Crash handling | Interrupted operations recoverable or accurately reported, no silent loss |
| Migration | Settings, protection, history and Recovery intact |
| Duplicates | Exact candidates fully verified; similar photos manually reviewed |
| External drives | Disconnect/reconnect cannot cause corruption or false deletion |
| Auto Care | No unauthorised personal-file deletion, no automatic Recovery purge or auth bypass |
| Privacy | Personal-file analysis stays local; exclusions respected |
| Interface | No significant visual, keyboard or accessibility regression |
| Compatibility | Existing supported V2 workflows remain usable |
| Packaging | Fresh install, upgrade, uninstallation safe; Recovery data preserved |

## 4. Workflow checklist (traceability)

- [ ] SCN/IDX: compare reference fixtures, hard links and sparse accounting; verify partial result freshness, event overflow, rename identity, checkpoints and bounded memory.
- [ ] SAF/OPS: revalidation rejects raced file replacements, symlink escapes and protected files; test copy verification, conflict queue, transaction recovery and batch undo.
- [ ] AUTH: one session/batch prompt, normal user operations prompt-free; expired/revoked scope, invalid arguments, spoofed peers, cross-user access, missing agent and cancellation fail closed; no stored credentials; app remains unprivileged.
- [ ] UI/QLK: theme/window/accessibility coverage; keyboard navigation, resizable panels, shared preview lifecycle; no active document script execution.
- [ ] HOM/EXP/SNP: recommendation deduplication; treemap proportion and drill-down; comparable snapshot delta, missing/inaccessible and stale states.
- [ ] CLN/DUP: application state protection, exact hash verification, similarity review, actual free-space measurement, backup protection.
- [ ] INB/REV/REN: edit plan, name collision and cyclic rename, paired media, session persistence, staged undo/redo, verified batch execution.
- [ ] SRC: structured/fuzzy/natural-language queries, visible interpreted filters, indexed paging, excluded/online/offline states.
- [ ] APP: inventory and size attribution, dependency preview, readiness, progress, restart handling, package error recovery without false rollback promises.
- [ ] DEV: protect manifests, source, secrets and Git; hibernation manifests, reviewed wake commands, partial restoration.
- [ ] AUT: one scheduler, idle/power/limits, conflict prevention, failure backoff, approval queue and no automatic privilege expansion.
- [ ] DRV: stable profile identity, duplicate identifiers, reconnect reconciliation, safe eject, unsupported filesystem behaviour and offline catalogue.
- [ ] MIG/CON: verify V1/V2 fixtures, backup restore, failed/interrupted migration, prior history, Recovery original paths, timers, settings and feature parity.

## 5. Definition of done and release evidence

- [ ] Run flutter analyze; zero issues.
- [ ] Run flutter test; all relevant tests pass.
- [ ] Run integration tests and Linux build/packaging tests appropriate to current repository.
- [ ] Review migration, fault-injection and benchmark reports against acceptance gates.
- [ ] Security and safety review completed before enabling new privileged or destructive operations.
- [ ] Document known limitations, platform support, measured performance, and explicit approval of any deviations.
- [ ] Verify uninstall leaves personal and recoverable data intact (or offers reviewed export).
- [ ] Update handoff, architecture, user guide and changelog.
- [ ] Commit with Conventional Commit following repository policy.

Use [AGENTS.md](../AGENTS.md) for ongoing coding rules. A feature is not complete simply because it builds or a screen appears.
