# Storium V3 — Product specification

**Status:** Approved product scope; implementation pending | **Target:** 3.0, Ubuntu Linux desktop | **Date:** 2026-12-23

**Less clutter. More clarity.** A fast, intelligent, safe, local-first storage and organisation companion.

## 1. Scope and provenance

This document transcribes and consolidates the approved V3 conversation. The V2 repository export (omkar-kamat-storium-8a5edab282632443.txt), its README, changelog, V2 audit, performance report, safety audit and Labs documentation were reviewed in the preceding discussion. Statements about V2 below are reported by those materials, not newly executed or independently validated here. V3 requirements are commitments of product intent, not claims of completed functionality. Design details and numeric performance goals are proposed and must be validated in Phase 0.

Six mandatory foundations: Scanner 3.0, unified persistent file index, central safety and transactional operations, performance benchmarks and regression tests, safe migration, and service consolidation. Sixteen core user-facing capabilities are specified in §3. Unified Linux authentication is an additional mandatory requirement. No optional additions were selected.

Companion documents: [Architecture](V3_ARCHITECTURE.md), [Scanner](SCANNER_V3.md), [Authentication](AUTHENTICATION_V3.md), [Roadmap](V3_ROADMAP.md), [Testing](V3_TESTING.md), [Agent instructions](../AGENTS.md).

## 2. Product and navigation

Retain Flutter, Dart and SQLite. Prioritise scanner speed, indexing, responsiveness, fewer screens/clicks, actionable recommendations, safe recoverable operations, and one authentication per supported maintenance session. No mandatory cloud or AI models.

| Destination | Contents |
|---|---|
| Home | Connected storage overview, Attention Feed, Quick Care |
| Storage | Explorer, treemap, timeline, cleanup, Best Copy, drives |
| Organise | File Inbox, swipe/grid review, bulk rename, Quick Look, Folder Targets |
| Maintain | Applications, updates, projects, Auto Care |
| Activity | Active operations, history, undo, Recovery |
| Settings | Preferences, privacy, protection, authentication, Labs |

Five primary destinations plus Settings; do not add new top-level destinations. Prefer native desktop patterns, quiet defaults, context menus, keyboard workflows and progressive disclosure. Avoid decorative dashboards, invented health scores and excessive dialogs.

## 3. Core capabilities (release requirements)

IDs are stable references for implementation and acceptance tests.

### 3.1 Desktop-first redesign
- UI-01 — Clean, consistent desktop-oriented shell and visual language.
- UI-02 — Collapsible navigation and resizable content panels.
- UI-03 — Shared list, grid, toolbar, context menu and selection components.
- UI-04 — Improved keyboard navigation, shortcuts and Ctrl+K palette.
- UI-05 — Remember workspace layout, window dimensions and view preferences.
- UI-06 — Improve light/dark themes, accessibility and reduced-motion support.
- UI-07 — Non-blocking progress indicators instead of unnecessary modal progress dialogs.
- UI-08 — Progressive disclosure for advanced functionality.
- UI-09 — Useful empty, loading, disconnected and error states.

### 3.2 Intelligent Home and Quick Care
- HOM-01 — Accurate connected-drive overview and available space.
- HOM-02 — Rank Attention Feed by urgency, confidence and potential benefit.
- HOM-03 — Explain each recommendation.
- HOM-04 — Combine related recommendations into a reviewable Quick Care plan.
- HOM-05 — Deduplicate overlapping suggestions to avoid inflated savings.
- HOM-06 — Summarise meaningful storage changes since last visit.
- HOM-07 — Retain dismissal and snoozing.
- HOM-08 — Quiet all-clear state when no useful action exists.
- Quick Care MUST reuse existing feature engines, never create its own scanner or cleanup engine.

### 3.3 Interactive storage treemap
- EXP-01 — Proportional treemaps from directory aggregates.
- EXP-02 — Directory drill-down and breadcrumb back navigation.
- EXP-03 — Synchronise treemap selection and ordinary file list.
- EXP-04 — Show selected area counts, sizes and metadata.
- EXP-05 — Filter by size, age, type and location.
- EXP-06 — Send selected files/folders into existing review workflows.
- EXP-07 — Distinguish indexed, inaccessible and unaccounted storage.

### 3.4 Storage snapshot comparison
- SNP-01 — Compact historical storage snapshots.
- SNP-02 — Compare two snapshots by volume, folder and category.
- SNP-03 — Identify added, removed and significantly enlarged files where historical detail permits.
- SNP-04 — Show largest contributors to growth/reduction.
- SNP-05 — Navigate from changes to current locations where available.
- SNP-06 — Configurable retention and aggregation of history.

### 3.5 Application-aware Smart Cleanup
- CLN-01 — Recognise supported application caches and regenerable data.
- CLN-02 — Separate disposable caches from important application state.
- CLN-03 — Identify old installers, incomplete downloads and unnecessary temporary files for review.
- CLN-04 — Identify removable package artifacts via native package managers.
- CLN-05 — Detect potentially abandoned app data for manual review.
- CLN-06 — Protect active files, running applications and development processes where detectable.
- CLN-07 — Explain consequences, regeneration requirements and potential savings.
- CLN-08 — Deduplicated cleanup plan with approval.
- CLN-09 — Verify actual reclaimed space after execution, separately from Recovery.
- CLN-10 — Unified administrator session for supported privileged cleanup.

### 3.6 Advanced Best Copy and photo duplicates
- DUP-01 — Group exact duplicate candidates by indexed size.
- DUP-02 — Partial fingerprints to reject nonmatches efficiently.
- DUP-03 — Fully verify exact duplicate candidates; revalidate before modifying them.
- DUP-04 — Improve perceptual matching for resized, rotated and visually modified photos.
- DUP-05 — Reuse valid fingerprints.
- DUP-06 — Recommend copies using resolution, quality, metadata and preferred location.
- DUP-07 — Explain recommendation criteria; do not assume edits are inferior.
- DUP-08 — Synchronised zoom and side-by-side comparison.
- DUP-09 — Protect intentional backups and preferred copies.
- DUP-10 — Separate exact duplicates and visual similarity.
- DUP-11 — Manual approval for personal-media removal; no automatic near-duplicate removal.
- Similar-video and acoustic matching deferred; V2 playback and exact-file detection remain.

### 3.7 Smart Inbox and batch organisation
- INB-01 — Consolidate files from configured inbox sources.
- INB-02 — Group by date, type, source and available metadata.
- INB-03 — Improve local learned filing suggestions.
- INB-04 — Reviewable batch organisation plans.
- INB-05 — Suggest destination and required folder creation.
- INB-06 — Preserve Folder Targets and keyboard filing.
- INB-07 — Multi-selection, drag-and-drop and batch filing.
- INB-08 — Keep recognised sidecars and associated files together.
- INB-09 — Resolve destination/name conflicts before execution.
- INB-10 — Allow editing or rejecting individual suggestions.
- INB-11 — Apply approved plans through shared transactional operations.

### 3.8 Unified swipe and grid review
- REV-01 — Common swipe, grid and filmstrip workspace.
- REV-02 — Retain progress when switching views.
- REV-03 — Preserve keyboard review and existing smart sessions.
- REV-04 — Grouped review of related and similar items.
- REV-05 — Persistent resumable sessions.
- REV-06 — Stage decisions before destructive changes.
- REV-07 — Multi-step undo/redo of staged decisions.
- REV-08 — Shared media preview and thumbnails.
- REV-09 — Final affected-file summary before commit.

### 3.9 Bulk rename
- REN-01 — Rename selected files via one workflow.
- REN-02 — Text replacement, prefixes, suffixes and case conversion.
- REN-03 — Sequential numbering and date-based naming.
- REN-04 — Available metadata in name templates.
- REN-05 — Live before/after preview.
- REN-06 — Detect invalid names, collisions and case-sensitivity issues.
- REN-07 — Safely handle cyclic renames.
- REN-08 — Undo completed supported rename batches.

### 3.10 Universal Quick Look
- QLK-01 — Space opens previews across Storium.
- QLK-02 — Preserve image, video, audio, PDF and text preview.
- QLK-03 — Consistent metadata and native Open With actions.
- QLK-04 — Keyboard navigation through selected files.
- QLK-05 — Lazy previews and cached thumbnails.
- QLK-06 — Release media resources on close.
- QLK-07 — Gracefully handle unsupported, corrupt and disconnected files.
- QLK-08 — No execution of embedded scripts or active document content.

### 3.11 Advanced search and natural-language filters
- SRC-01 — Extend Ctrl+K across indexed files, folders, projects, apps and actions.
- SRC-02 — Fast filename/path matching.
- SRC-03 — Fuzzy matching for incomplete names and common typos.
- SRC-04 — Structured size, date, type, location and drive filters.
- SRC-05 — Deterministic local parsing of supported natural-language queries.
- SRC-06 — Show interpreted filters for correction; do not silently guess unsupported queries.
- SRC-07 — Paginated/streamed indexed results.
- SRC-08 — Clearly mark offline drive results.
- SRC-09 — Respect configured protection and indexing exclusions.
- Example: “videos larger than 1 GB” → category Video, size > 1 GB. “PDFs downloaded last month” may approximate by Downloads location and known timestamp, explicitly labelled. Full document-content indexing and semantic embeddings are deferred.

### 3.12 Global operation centre and undo
- OPS-01 — Central view of scans, cleanup, organisation and maintenance.
- OPS-02 — Progress, cancellation and pause where supported.
- OPS-03 — Queue conflicting operations.
- OPS-04 — Searchable, grouped operation history.
- OPS-05 — Recovery section within Activity.
- OPS-06 — Supported batch undo and restoration.
- OPS-07 — Affected files, errors and actual outcomes.
- OPS-08 — Persistent-journal interruption recovery.
- OPS-09 — Actionable, consolidated notifications.

### 3.13 Application inventory and maintenance
- APP-01 — Installed APT, Snap, Flatpak and discovered AppImage inventory.
- APP-02 — Show versions, source and attributable storage usage.
- APP-03 — Identify apps installed through multiple package formats.
- APP-04 — Safe removal through supported native mechanisms.
- APP-05 — Preview affected dependencies and consequences.
- APP-06 — Preserve existing system and app updates.
- APP-07 — Check available space, locks and maintenance prerequisites.
- APP-08 — Batch privileged maintenance through authorised session.
- APP-09 — Progress, errors and supported recovery guidance.
- APP-10 — Preserve reboot detection and restart recommendations.
- Do not claim guaranteed package rollback; surface native limitations and separately approved consequences.

### 3.14 Project Hibernation and Wake Project
- DEV-01 — Discover supported projects from shared index.
- DEV-02 — Display ecosystem, storage and activity information.
- DEV-03 — Identify verified regenerable dependencies, build artifacts and caches.
- DEV-04 — Protect source, config, secrets and repository data.
- DEV-05 — Reviewable hibernation plan.
- DEV-06 — Persistent restoration manifest.
- DEV-07 — Active, hibernated and partially restored state.
- DEV-08 — Reviewed ecosystem-specific Wake Project actions.
- DEV-09 — Explicit approval before restoration commands.
- DEV-10 — Preserve existing advanced developer tools in Labs.
- Wake Project may require network access, toolchains and dependencies; never represent hibernation as a guaranteed backup.

### 3.15 Unified Auto Care
- AUT-01 — One scheduler for Auto Care and legacy automation.
- AUT-02 — Respect battery, idle, load and preferences.
- AUT-03 — Relevant file changes trigger indexing/recommendations.
- AUT-04 — Conservative defaults.
- AUT-05 — Reuse supported existing rules and learned preferences.
- AUT-06 — Limits, protection and failure backoff.
- AUT-07 — Maintenance windows and temporary pause.
- AUT-08 — Queue personal-file changes for approval.
- AUT-09 — Log results in Activity.
- AUT-10 — Never bypass expired privilege authorisation.

### 3.16 External drive profiles and catalogue
- DRV-01 — Stable device/filesystem identities with collision handling.
- DRV-02 — Drive-specific scanning preferences and exclusions.
- DRV-03 — Restore indexed information on recognised reconnect.
- DRV-04 — Searchable offline metadata.
- DRV-05 — Clearly distinguish offline and accessible items.
- DRV-06 — Prevent changes to disconnected or incorrectly identified drives.
- DRV-07 — Adapt operations to filesystem capabilities.
- DRV-08 — Reconcile changes after reconnect.
- DRV-09 — Supported safe-eject actions.
- DRV-10 — Forget drive profiles and remove associated catalogue data.

## 4. Preserve V2 useful functionality

The V2 export reports the following functionality. Retain its user value; implementation reuse is contingent on current code audit.

| V2 feature | V3 treatment |
|---|---|
| Attention Feed, snooze/ignore | Improve |
| Honest disk accounting | Preserve and strengthen |
| Storage Explorer and Timeline | Shared index, treemap, snapshot comparison |
| Smart Cleanup, exact duplicates, Best Copy, similar photos | Improve and optimise |
| File Inbox, Folder Targets (1–9), drag-and-drop, learned filing | Preserve and improve |
| Swipe Review, smart sessions, media playback | Unified review workspace |
| PDF and text previews | Quick Look |
| APT, Snap, Flatpak updates, reboot detection | Preserve and consolidate |
| Recovery, explicit Empty Recovery, protected locations | Activity and central safety |
| Auto Care, sorting rules, scheduler | Consolidate |
| Ctrl+K search, favourites/Places | Improve; integrate into Organise/Settings |
| External-drive detection | Profiles and offline catalogue |
| GNOME Files integration | Preserve |
| JSON settings import/export, CLI, tray | Preserve |
| Pause/resume and persistent operation recovery | Preserve and strengthen |
| Project Hibernation | Improve with Wake Project |
| Developer Labs (Git, dependencies, licences, SDKs, Docker, automation) | Preserve without expansion |
| V1 database migration support | Preserve where applicable |

## 5. Consolidate or remove

- Independent scanners and indexes → shared scanner/index with feature-specific metadata.
- Privilege escalation → restricted admin session.
- Feature-specific safety and execution → shared safety/operation pipeline.
- Preview implementations and thumbnail caches → Quick Look and shared cache.
- Duplicate file-list and review implementations → shared list/grid/swipe workspace.
- Auto Care and legacy automation → one scheduler.
- Places → favourites in Organise; protection in Settings.
- Recovery → Activity, with restoration actions.
- Repeated progress dialogs → global operation centre.
- Redundant cards and reports → prioritised feed and consolidated summary.
- Harmless-action confirmations → non-blocking feedback; keep destructive approvals.
- Obsolete compatibility services → remove after tests and migration verification.
- Remaining Storage Keeper branding → Storium, safely migrating historical paths.

No user capability should be removed merely because a legacy implementation is consolidated.

## 6. Deferred scope

No unselected optional additions are release requirements:
- Advanced media intelligence: similar-video detection, acoustic fingerprints, face grouping, transcription.
- Document intelligence: OCR, content indexing, automatic document classification, semantic embeddings.
- Tags, smart collections, extensive virtual collections.
- Media compression, format conversion, photo editing.
- Expanded Docker analysis, local AI model manager, major Git/dependency/SDK/licence expansion.
- Storage forecasting and advanced anomaly detection.
- Verified camera/phone imports, backup verification, network-drive indexing and full backup suite.
- Native Rust/C++ production scanner unless a separate scope decision follows profiling.
- Windows, macOS, additional distributions/CPU architectures and new platform expansion.
- Account systems, cloud sync, chatbot, plugin marketplace.
- Full file manager, media player, app store, system process/service manager and advanced filesystem deduplication.

Retain useful existing V2 capabilities in these areas without significant expansion.

## 7. Non-functional gates

See [scanner targets](SCANNER_V3.md), [safety and migration](V3_ARCHITECTURE.md), [authentication](AUTHENTICATION_V3.md), [testing](V3_TESTING.md) and [roadmap](V3_ROADMAP.md). All requirements are subject to the release gates; no speed optimisation may weaken correctness, privacy or recoverability.
