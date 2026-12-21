# Storium User Guide

**Storium** (`storage_keeper`) is a local-first Ubuntu desktop application for cleaning storage safely, managing system and developer updates, and organizing media and files.

## Safety Guarantees

1. **Recoverable deletion first:** Personal files and developer artifacts moved to trash go to Storium's Safe Trash holding area (default retention: `30` days for personal files, `7` days for developer build caches) and can be restored from the **Activity** screen.
2. **Explicit confirmation:** Personal files are never deleted automatically.
3. **Logged and undoable:** Destructive actions are recorded in `$XDG_DATA_HOME/storage_keeper/storage_keeper.db` (`~/.local/share/storage_keeper/storage_keeper.db`).
4. **100% local:** All scanning, perceptual hashing, and sorting stay on your machine.

---

## Navigation & Shortcuts

Use the left sidebar or press `Alt+1` through `Alt+8` to switch sections:

| Shortcut | Section | Purpose |
| :--- | :--- | :--- |
| `Alt+1` | **Dashboard** | Disk usage summary, category breakdown, biggest folders, low-disk alert |
| `Alt+2` | **Cleanup** | Safe Junk Cleaner, Biggest & Forgotten Files, Duplicates & Similar Photos |
| `Alt+3` | **Media Review** | Media Library, Swipe Review, Audio, Documents, Downloads Inbox |
| `Alt+4` | **Updates** | APT, Snap, Flatpak, and Developer Toolchain updates + post-update cleanup |
| `Alt+5` | **Automation** | Scheduled user-level `systemd` jobs and Sorting Rules |
| `Alt+6` | **Activity** | Chronological action log with Undo and 7-day Weekly Reports |
| `Alt+7` | **Developer** | Local Git repos, regenerable build/cache cleaner, Git housekeeping, Dependencies |
| `Alt+8` | **Settings** | Safe Trash retention, desktop notifications, system tray, start minimised |

---

## Core Workflows

### 1. Storage Dashboard & Safe Cleanup
- Open **Dashboard** to view disk usage and cached folder sizes immediately while a background scan refreshes.
- Open **Cleanup → Safe Junk** to preview recoverable caches (thumbnails, browser caches, user caches, desktop trash). Toggle **Dry Run** to simulate without moving files.
- Use **Biggest & Forgotten Files** to locate large or unused files and old installers.
- Use **Duplicates** to review exact byte-verified copies and similar photos (adjust the similarity slider `75%`–`98%` without rescanning).

### 2. Swipe Review & Drag-and-Drop Sorting
- In **Media Review**, choose **Start Swipe Review** or pick a **Smart Session** (`Quick 20`, `Screenshots`, `Blurry Photos`, `Duplicates`, `Largest Videos`, `This Month`).
- Keyboard controls in Swipe Review:
  - `ArrowRight`: Keep
  - `ArrowLeft`: Stage for deletion in the **Review Tray** (nothing is deleted until you click **Confirm delete all**)
  - `ArrowDown`: Decide later
  - `Z`: Undo the last swipe or folder move
- Drag any card (or multi-selected items from the grid) onto a **Folder Target** on the right panel to file it safely, optionally into `YYYY` or `YYYY/YYYY-MM` subfolders.

### 3. System & Toolchain Updates
- Open **Updates** and click **Check for Updates** to inspect APT, Snap, Flatpak, and Developer Toolchains (`flutter`, `nvm`/`fnm`, `rustup`, global `npm`).
- System APT and Snap updates prompt via standard Ubuntu `pkexec` authentication so Storium itself never runs as root.
- After installing updates, use **Post-Update Cleanup** to remove unused packages/revisions, or click **Restart Now** if a reboot is required.

### 4. Developer Tools
- Open **Developer** and add your workspace folders (for example `~/Projects`).
- **Repositories:** Inspect branch, uncommitted changes, unpushed/behind counts, total size, and regenerable size. Use **Fetch All** or per-repo **Maintenance** (`git pull --ff-only`, merged/stale branch cleanup with Undo).
- **Cache & Build Cleaner:** Safely trash `node_modules`, `build`, `target`, `.dart_tool`, `.venv`, and global package caches, or inspect Docker containers/images/volumes with command previews.
- **Dependencies:** View outdated packages, security advisories, and licenses across Dart/Flutter, Node, Rust, Go, Python, and Java, and test updates on an isolated `chore/update-*` branch with one-click **Revert Update**.

---

## Headless CLI & Automation

Storium supports running scheduled maintenance tasks without opening the GUI:

```bash
storage_keeper --list-tasks
storage_keeper --task=safe-junk-cleanup --dry-run
storage_keeper --task=safe-junk-cleanup
storage_keeper --task=purge-expired-trash
storage_keeper --task=check-updates
storage_keeper --minimized
```

Enable or disable recurring **Daily**, **Weekly**, **When idle**, or **Monthly** schedules in **Automation → Scheduled Tasks** (backed by `~/.config/systemd/user/storage-keeper-*.timer`).

---

## Troubleshooting

- **Media thumbnails or video previews missing:** Ensure `ffmpeg` is installed (`sudo apt install ffmpeg`).
- **System tray icon not visible on GNOME:** Ubuntu GNOME requires the built-in *Ubuntu AppIndicators* extension (enabled by default on Ubuntu Desktop).
- **Resetting or testing safely:** Use `./tool/reset_sandbox.sh` from the repository to test against `~/StorageKeeperSandbox` instead of personal folders.
