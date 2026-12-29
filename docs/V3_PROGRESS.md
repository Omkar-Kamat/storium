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

- [ ] Interactive treemap with drill-down and list synchronisation.
- [ ] Snapshot comparison and historical delta attribution.
- [ ] Application-aware Smart Cleanup and deduplicated previews.
- [ ] Optimise exact duplicate detection and photo similarity.
- [ ] Upgrade Best Copy comparison and reasoning.
- [ ] Implement intelligent Home and Quick Care.

**Exit gate:** All storage-related features consume shared index and safety pipeline; precise duplicate verification, honest accounting and explicit confirmation tested.

## Phase 5 — Intelligent file organisation (4 weeks)

- [ ] Upgrade Smart Inbox and batch organisation plans.
- [ ] Unify swipe, grid and filmstrip review.
- [ ] Implement Bulk Rename (collisions, cycles, preview, undo).
- [ ] Implement Universal Quick Look (safe, lazy, existing formats).
- [ ] Implement advanced search and deterministic natural-language filters.
- [ ] Integrate all organisation actions with operation engine.

**Exit gate:** Search, preview, review, rename and organise work through consistent, safe workflows with resumability and supported batch undo.

## Phase 6 — Maintenance and external drives (3 weeks)

- [ ] Application inventory, removal preview and maintenance improvements.
- [ ] Integrate administrator session into supported maintenance workflows.
- [ ] Upgrade Project Hibernation and implement Wake Project.
- [ ] Consolidate Auto Care and legacy automation.
- [ ] Persistent external-drive profiles and offline catalogue.

**Exit gate:** All 16 core capabilities implemented; one password prompt per supported authorised session where native policy allows; no unauthorised automatic privilege use; external disconnections safe.

## Phase 7 — Migration and consolidation (2 weeks)

- [ ] Complete and validate V2-to-V3 migration, preserving V1 upgrade path where applicable.
- [ ] Verify preservation of settings, protection, history and Recovery.
- [ ] Remove obsolete services only after dependency and feature-parity verification.
- [ ] Complete legacy branding/path migration without duplicate schedules or orphaned data.
- [ ] Validate fresh installation and existing-installation upgrade.

**Exit gate:** Safe upgrade, tested interruption and restore path; no loss of important preferences, history or recoverable files; V2 feature parity verified.

## Phase 8 — Testing, optimisation and release (4 weeks)

- [ ] End-to-end, filesystem compatibility and failure tests.
- [ ] Final controlled scanner/application benchmarks and regression gates.
- [ ] Authentication and file-operation security review.
- [ ] Resolve usability, visual, accessibility and reliability regressions.
- [ ] Validate packaging, upgrade and safe uninstallation.
- [ ] Publish docs, changelog and verified release artifacts.

**Exit gate:** Every mandatory acceptance criterion in [V3_TESTING.md](V3_TESTING.md) passes; performance targets evaluated with measured evidence; critical safety defects resolved; no deferred feature introduced without approval.
