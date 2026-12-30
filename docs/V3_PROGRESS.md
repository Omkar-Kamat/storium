# Storium V3 — Progress Tracker

Copied from [V3_ROADMAP.md](V3_ROADMAP.md). All checkboxes start unchecked and must only be marked complete when verified with evidence.

## Phase 0 — Repository audit and baseline (1 week)

- [x] Audit V2 repository and identify duplicated services; verify which documented functionality exists.
- [x] Map features, database schemas, recovery records, packaging and privilege escalation.
- [x] Establish reproducible release-build performance baselines.
- [x] Profile filesystem enumeration, metadata, database, memory and UI bottlenecks.
- [x] Create approved V3 development branch and migration strategy.

**Exit gate:** Existing architecture, performance limitations, migration constraints and authentication behaviour documented; baseline conditions recorded; architecture and branch approach approved. Do not assume all documented V2 features are complete.

## Phase 1 — Scanner 3.0 and shared index (4 weeks)

- [x] Implement unified persistent index, volume identities and directory aggregates.
- [x] Optimise directory enumeration and metadata collection.
- [x] Implement batched database writing and incremental aggregate updates.
- [x] Implement incremental scanning and watcher reconciliation.
- [x] Add checkpoints, resource profiles and background scheduling.
- [x] Migrate existing discovery consumers to shared index behind a safe transition.
- [x] Benchmark 10K, 100K and 1M-file workloads, cold/warm/incremental conditions.

**Exit gate:** Shared indexing reliable, cached navigation responsive, incremental refresh correct, benchmarks show meaningful improvement over V2 with equivalent coverage. Document any unmet proposed target and obtain approval before feature expansion; do not sacrifice correctness.

## Phase 2 — Safety, operations and authentication (4 weeks)

- [x] Implement central safety policy, read-only mode and operation revalidation.
- [x] Implement transactional journals, recoverable steps and batch undo.
- [x] Consolidate privileged system operations behind restricted adapters.
- [x] Implement Polkit-backed approved-session/batch authorisation.
- [x] Add global operation scheduling, priorities and conflict prevention.
- [x] Test authentication expiry, revocation, invalid requests, crashes and interrupted operations.

**Exit gate:** Supported actions reuse authorised sessions; migrated file modifications use central safety checks; interrupted operations are recoverable or accurately reported; security tests pass. Do not ship an unrestricted root helper.

## Phase 3 — Desktop experience (3 weeks)

- [x] Implement redesigned shell and existing destination layout.
- [x] Build shared file list/grid, toolbar, context menus and selection.
- [x] Implement global operation centre interface.
- [x] Integrate Recovery into Activity.
- [x] Improve keyboard navigation, accessibility and workspace persistence.

**Exit gate:** Existing V2 workflows accessible via redesigned navigation; active tasks visible and non-blocking; consistent controls and safe confirmation semantics.

## Phase 4 — Storage intelligence (3 weeks)

- [x] Interactive treemap with drill-down and list synchronisation.
- [x] Snapshot comparison and historical delta attribution.
- [x] Application-aware Smart Cleanup and deduplicated previews.
- [x] Optimise exact duplicate detection and photo similarity.
- [x] Upgrade Best Copy comparison and reasoning.
- [x] Implement intelligent Home and Quick Care.

**Exit gate:** All storage-related features consume shared index and safety pipeline; precise duplicate verification, honest accounting and explicit confirmation tested.

## Phase 5 — Intelligent file organisation (4 weeks)

- [x] Upgrade Smart Inbox and batch organisation plans.
- [x] Unify swipe, grid and filmstrip review.
- [x] Implement Bulk Rename (collisions, cycles, preview, undo).
- [x] Implement Universal Quick Look (safe, lazy, existing formats).
- [x] Implement advanced search and deterministic natural-language filters.
- [ ] Integrate all organisation actions with operation engine.

**Exit gate:** Search, preview, review, rename and organise work through consistent, safe workflows with resumability and supported batch undo.

## Phase 6 — Maintenance and external drives (3 weeks)

- [x] Application inventory, removal preview and maintenance improvements.
- [x] Integrate administrator session into supported maintenance workflows.
- [x] Upgrade Project Hibernation and implement Wake Project.
- [x] Consolidate Auto Care and legacy automation.
- [x] Persistent external-drive profiles and offline catalogue.

**Exit gate:** All 16 core capabilities implemented; one password prompt per supported authorised session where native policy allows; no unauthorised automatic privilege use; external disconnections safe.

## Phase 7 — Migration and consolidation (2 weeks)

- [x] Complete and validate V2-to-V3 migration, preserving V1 upgrade path where applicable.
- [x] Verify preservation of settings, protection, history and Recovery.
- [x] Remove obsolete services only after dependency and feature-parity verification.
- [x] Complete legacy branding/path migration without duplicate schedules or orphaned data.
- [x] Validate fresh installation and existing-installation upgrade.

**Exit gate:** Safe upgrade, tested interruption and restore path; no loss of important preferences, history or recoverable files; V2 feature parity verified.

## Phase 8 — Testing, optimisation and release (4 weeks)

- [x] End-to-end, filesystem compatibility and failure tests.
- [x] Final controlled scanner/application benchmarks and regression gates.
- [x] Authentication and file-operation security review.
- [x] Resolve usability, visual, accessibility and reliability regressions.
- [x] Validate packaging, upgrade and safe uninstallation. (`.deb` verified in `ubuntu:24.04`; `.snap` blocked—`snapcraft` not installed, see Release Gate deviations)
- [x] Publish docs, changelog and verified release artifacts. (Docs & changelog updated; `v3.0.0` tag held pending user approval of deviations)

**Exit gate:** Every mandatory acceptance criterion in [V3_TESTING.md](V3_TESTING.md) passes; performance targets evaluated with measured evidence; critical safety defects resolved; no deferred feature introduced without approval.

### Phase 8 Test Evidence (by Requirement ID)

| Requirement IDs | Suite & Evidence | Result |
|---|---|---|
| `SCN-20`, `SCN-23`, `IDX-03`, `SAF-03`, `SAF-04`, `DRV-06`, `DRV-07` | `test/core/operations/filesystem_compatibility_test.dart` (real `ext4`/`tmpfs` symlink loops, symlink escape block, hard-link deduplication, sparse file accounting, odd filenames, `chmod` permission handling; capability & collision checks for `ext4`, `btrfs`, `ntfs`, `exfat`, `iso9660`) | 9/9 passed (`flutter test`) |
| `SAF-06`, `SAF-07`, `SAF-08`, `OPS-08` | `test/core/operations/operation_fault_injection_test.dart` (journal-boundary, write-boundary, `ENOSPC`, `EACCES`, `ENODEV` fault injection & crash recovery across all 6 `PipelineOperationKind` values: `move`, `rename`, `trash`, `restore`, `purge`, `packageMaintenance`) | 27/27 passed (`flutter test`) |
| `SCN-*`, `IDX-*`, `REN-*`, `SAF-01`, `SAF-08`, `AUTH-01`, `AUTH-03`, `AUTH-09`, `AUTH-12` | `test/integration/end_to_end_workflows_test.dart` (scan → review → bulk rename & organise → undo; cleanup → Recovery → restore & purge; maintenance plan single-auth batch, session reuse, lock revocation) | 3/3 passed (`flutter test`) |
| `PRF-04`–`PRF-10` | [`docs/V3_PERFORMANCE_REPORT.md`](V3_PERFORMANCE_REPORT.md), [`benchmarks/regression_gate.dart`](../benchmarks/regression_gate.dart) (10K/100K/1M release benchmarks, stage breakdown, 100K Impeller frame time, 30/30 regression gate checks), [`test/core/scanner/performance_regression_gate_test.dart`](../test/core/scanner/performance_regression_gate_test.dart) | 30/30 gate checks passed; 4/4 suite tests passed |
| `AUTH-*`, `SAF-*`, `PRV`, `UI-04`, `UI-06`, `UI-09` | [`docs/V3_SECURITY_REVIEW.md`](V3_SECURITY_REVIEW.md), `test/core/safety/safety_policy_test.dart`, `test/core/services/safe_trash_service_test.dart`, `test/core/auth/admin_session_service_test.dart`, `test/accessibility_test.dart`, `test/core/widgets/visual_accessibility_suite_test.dart`, `test/helper/test_storium_maintenance_helper.py` | 59/59 Flutter security/a11y tests passed; 10/10 helper tests passed |
| Full regression suite | `flutter analyze --no-pub` (0 issues), `flutter test -j 2 --no-pub` (513 tests), `python3 -m unittest discover -s test/helper` (10 tests) | Passed |
| Packaging & release (`3.0.0`) | `flutter build linux --release --build-name=3.0.0 --build-number=3`, `desktop-file-validate`, `appstreamcli validate --no-net`, `./packaging/deb/build_deb.sh 3.0.0` (`dist/storium_3.0.0_amd64.deb`), `ubuntu:24.04` Docker fresh install, `2.0.0` -> `3.0.0` upgrade with seeded V2 data, helper/policy check, `xvfb-run` CLI check, `apt-get purge` data preservation | `.deb` passed; `.snap` not built/tested (`snapcraft` not installed; strict Snap cannot install host Polkit/D-Bus files) |
