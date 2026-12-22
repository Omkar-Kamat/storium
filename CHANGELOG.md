# Changelog

All notable changes to **Storium** (`storage_keeper`) will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [2.0.0] - 2026-12-22

See [Migration Notes (V1 to V2)](docs/MIGRATION_V1_TO_V2.md) for a guide to what moved and what is now in Labs.

### Added
- **Home & Attention Feed:** Plain-language recommendation engine surfacing actionable cards for clutter, files ready to sort, and system updates, with snooze/ignore controls and honest disk-space accounting.
- **Storage Explorer, Smart Cleanup & Best Copy:** Unified **Storage** destination with instant keyset-paginated startup, **Storage Timeline** history, **Smart Cleanup** suggestions, **Best Copy** side-by-side similar/duplicate photo comparison, and **Project Hibernation** for unused build folders.
- **File Inbox & Learned Preferences:** Unified **Organise** workflow combining **File Inbox** triage, **Swipe Review**, drag-and-drop **Folder Targets** (`1`–`9`), and local-only learned filing destination suggestions.
- **Recovery View:** Plain-language replacement for Safe Trash with search, restore, and explicit **Empty Recovery** confirmation (never claiming freed disk space until items are permanently deleted).
- **Auto Care:** Optional background care with five plain switches, idle/battery awareness, one combined notification, and automatic migration of V1 `automation_jobs_v1` schedules.
- **Fast Navigation (`Ctrl+K`) & Places:** Universal local command palette and search (`Ctrl+K`), plus **Places** (**Settings → Places**) for managing **Favourite Folders** (`1`–`9`) and **Protected Locations** (system folders, hidden config such as `~/.ssh`/`~/.gnupg`, and source code).
- **External Drives, File Manager Integration & Settings Portability:** Connected drive detection with safe mid-operation disconnect handling, GNOME Files (Nautilus) **Open in Storage Keeper** integration (`--open-folder`), and versioned JSON Settings Export/Import.
- **Interrupt-Safe Long Operations:** Persistent operation journal (`v2_long_operations_journal`), crash-safe `SafeFileMover`, pause/resume/cancel for scans and review sessions, and startup recovery banner (`Resume`, `Roll back`, `Discard`).
- **Safe V1 Database Migration:** Automatic pre-migration SQLite backup, rollback on error, and dedicated recovery screen if migration fails.

### Changed
- **Clean, Organise, Maintain Navigation:** Consolidated V1 tabs into six focused destinations (**Home**, **Storage**, **Organise**, **Maintain**, **Activity**, **Settings**) with plain-language copy throughout.
- **Developer Tools Moved to Labs:** Moved Advanced Git Actions, Dependency Manager, Licence Listing, Developer Toolchain Updater, Docker Tools, and Developer Automation Tasks into **Labs** (**Settings → Labs & Experimental Tools** or `Alt+Shift+L`, hidden by default).
- **Accessibility & 100k-File Performance:** Upgraded dark/light contrast to WCAG AA (`>= 4.5:1`), added Storage Explorer keyboard navigation and screen-reader semantics, and replaced `OFFSET` queries with $O(\log N)$ keyset pagination.

### Removed
- Retired V1-only screens (`DashboardPage`, `CleanupPage`, `MediaReviewPage`), temporary V1/V2 bridge flags, and the unused `cupertino_icons` dependency.

### Fixed
- Hardened `ProtectedLocationChecker` guards across Smart Cleanup, File Inbox, Storage Explorer, and Auto Care, added `SafeFileMover` rollback on cross-device source deletion failure, and ensured Home refreshes Recovery space accounting immediately on return.

## [1.0.0] - 2026-12-22

### Added
- **Application Shell & Design System:** Light and dark themes (`ThemeMode.system`), accessible contrast, `Alt+1`–`Alt+8` keyboard navigation, and `960x640` minimum desktop window.
- **Local SQLite Persistence & Safe Trash:** Pure-Dart SQLite storage in `$XDG_DATA_HOME/storage_keeper/storage_keeper.db` with `SafeTrashService` holding area, configurable retention (`30` days default, `7` days for dev artifacts), cross-device `EXDEV` verified copy-and-remove, and full action-log undo.
- **Storage Dashboard:** Background-isolate disk scanner with category breakdown, biggest folders, cached instant startup, and low-disk-space one-click safe cleanup alert.
- **Cleanup Tools:**
  - Safe Junk Cleaner across seven categories (user caches, thumbnails, desktop trash, browser caches, old logs, leftover package downloads, and old crash reports) with dry-run preview and Safe Trash undo.
  - Biggest Files & Forgotten Files finder with inline image/text preview, inactivity thresholds, and used installer/archive detection.
  - Two-stage Duplicate & Similar Photo detector (exact byte-verified duplicates + 128-bit `dHash` perceptual similarity slider) with side-by-side review.
- **Media & File Sorting:**
  - Media Library index with background metadata/thumbnail extraction (`ffprobe` + pure-Dart parsers) and 10,000+ item virtualized grid.
  - Full-screen Tinder-style Swipe Review with `media_kit` video/audio playback, keyboard shortcuts (`ArrowLeft`, `ArrowRight`, `ArrowDown`, `Z`), Review Tray staging, and Smart Sessions (`Quick 20`, `Screenshots`, `Blurry Photos`, `Duplicates & Near-Duplicates`, `Largest Videos`, `This Month's New Media`).
  - Drag-and-drop Folder Targets with date subfolders (`YYYY`, `YYYY/YYYY-MM`), clash handling, and undoable moves.
  - Audio Organizer, Documents Organizer (with PDF/text preview), Downloads Inbox triage, and SQLite-backed Sorting Rules.
- **Updates Manager:** Unified read-only & installable updates for APT, Snap, Flatpak, and Developer Toolchains (Flutter/Dart, Node `nvm`/`fnm`, Rust `rustup`, global npm) using `pkexec` authentication, live logs, reboot-required detection, post-update cleanup, and update history.
- **Developer Tools:** Local Git repository discovery & status dashboard, regenerable build/dependency cache cleaner (with optional Docker inspection), Git housekeeping (fetch all, fast-forward pull, protected-branch-safe merged/stale branch cleanup with undo), and cross-project Dependency Manager with branch-only updates and one-click revert.
- **Quiet Companion & Automation:** User-level `systemd` timers (`Daily`, `Weekly`, `When idle`, `Monthly`), headless CLI runner (`--task=...`, `--dry-run`, `--list-tasks`), `notify-send` desktop alerts, native D-Bus system tray (`--minimized`), and Activity weekly reports.
- **Linux Packaging & Release:** `.deb` packaging script, Snapcraft manifest, desktop entry, AppStream metadata, application icon, user guide, and automated GitHub Release workflow.
