# Changelog

All notable changes to **Storium** (`storage_keeper`) will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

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
