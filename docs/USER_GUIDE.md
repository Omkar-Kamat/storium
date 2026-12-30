# Storium User Guide

**Storium** (`storium`, legacy alias `storage_keeper`) is a local-first Ubuntu desktop application for cleaning storage safely, organising files and media, and maintaining system and developer updates.

## Safety Guarantees

1. **Recoverable deletion first:** Personal files and developer artifacts moved to trash go to Storium's **Recovery** holding area (XDG Trash / recoverable staging; default retention: `30` days for personal files, `7` days for developer build caches) and can be restored from the **Activity** screen. Moving items to Recovery does not claim freed disk space until you explicitly purge or empty Recovery.
2. **Explicit confirmation:** Personal files are never deleted automatically, and Recovery is never purged automatically.
3. **Logged and undoable:** Destructive actions are recorded in `$XDG_DATA_HOME/storium/storium.db` (`~/.local/share/storium/storium.db`) and support batch undo where reversible.
4. **100% local:** All scanning, perceptual hashing, natural-language search parsing, and sorting stay on your machine.
5. **Least-privilege maintenance:** Storium never runs as root. Elevated system maintenance uses a narrowly scoped Polkit-backed D-Bus helper (`storium-maintenance-helper`) that authenticates once per supported maintenance session.

---

## Navigation & Shortcuts

Use the collapsible left sidebar or keyboard shortcuts to navigate:

| Shortcut | Destination | Purpose |
| :--- | :--- | :--- |
| `Alt+1` | **Home** | Connected storage overview, Attention Feed recommendations, and Quick Care |
| `Alt+2` | **Storage** | Storage Explorer, interactive Treemap, Storage Timeline snapshots, Smart Cleanup, Best Copy, and External Drives |
| `Alt+3` | **Organise** | Smart Inbox, unified Swipe/Grid/Filmstrip Review, Bulk Rename, Quick Look, and Folder Targets (`1`–`9`) |
| `Alt+4` | **Maintain** | Installed Applications, APT/Snap/Flatpak Updates, Project Hibernation & Wake Project, and Auto Care |
| `Alt+5` | **Activity** | Active operations, grouped operation history with Undo, and **Recovery** |
| `Alt+6` | **Settings** | Preferences, Places (Favourites & Protected Locations), Administrator Session, Migration & Backup, and Labs (`Alt+Shift+L`) |
| `Ctrl+K` | **Fast Navigation** | Universal local search (filename, fuzzy, structured & natural-language filters) and command palette |
| `Space` | **Quick Look** | Instant preview for images, video, audio, PDFs, and text files |
| `F5` | **Refresh** | Refresh the current view / rescan |

---

## Core Workflows

### 1. Home & Quick Care
- Open **Home** to view connected storage capacity, recent changes, and ranked recommendations in the **Attention Feed** (with snooze/ignore controls).
- Use **Quick Care** to review and approve a deduplicated cleanup/maintenance plan in one place.

### 2. Storage Explorer, Treemap, Smart Cleanup & Best Copy
- **Explorer & Treemap:** Browse your unified file index instantaneously, drill down through interactive treemaps, and filter by size, age, type, or location.
- **Storage Timeline:** Compare historical storage snapshots to see which folders or categories grew or shrank.
- **Smart Cleanup:** Preview regenerable application caches, old installers, and temporary files with clear explanations before moving to Recovery.
- **Best Copy:** Review exact byte-verified duplicates and visually similar photos side by side with synchronised zoom before moving extra copies to Recovery.
- **External Drives:** Connected drives are tracked with stable profiles and offline catalogues so disconnected drives stay searchable and cannot be modified accidentally.

### 3. Organise: Smart Inbox, Swipe Review, Bulk Rename & Quick Look
- **Smart Inbox:** Review batch organisation plans with learned destination suggestions, sidecar pairing, and conflict resolution.
- **Swipe / Grid / Filmstrip Review:** Switch seamlessly between views while keeping progress; use `ArrowRight` (Keep), `ArrowLeft` (Stage for Recovery), `ArrowDown` (Decide later), `Z` (Undo), or drag items onto **Folder Targets** (`1`–`9`).
- **Bulk Rename:** Apply text replacement, prefixes/suffixes, sequential numbering, and date templates with live before/after preview, collision/cyclic-rename checks, and batch undo.
- **Quick Look:** Press `Space` on any supported item to preview it safely without executing embedded document scripts.

### 4. Maintain: Apps, Updates, Projects & Auto Care
- **Applications & Updates:** Inspect installed APT, Snap, Flatpak, and AppImage apps, preview removal consequences, and install system/app updates with one Polkit authorisation per supported maintenance session.
- **Project Hibernation & Wake Project:** Safely archive regenerable build/dependency folders (`node_modules`, `target`, `build`, `.dart_tool`, `.venv`) while protecting source code, `.git`, and secrets, and restore them later with reviewed Wake Project commands.
- **Auto Care:** Optional background care via a single user `systemd` scheduler with battery, idle, system load, maintenance-window, and failure-backoff controls. Personal-file suggestions are queued for explicit approval.

---

## Headless CLI & Automation

Storium supports running scheduled maintenance tasks without opening the GUI:

```bash
storium --list-tasks
storium --task=safe-junk-cleanup --dry-run
storium --task=safe-junk-cleanup
storium --task=purge-expired-trash
storium --task=check-updates
storium --minimized
```

The legacy `storage_keeper` command is preserved as a symlink to `storium`.

---

## Supported Platforms & Known Limitations

- **Supported Platforms:** Ubuntu Linux `24.04 LTS`+ (`amd64`), Desktop (Wayland / X11).
- **Snap Packaging Note:** In strict Snap confinement, host-wide Polkit/D-Bus helper installation is not available; `.deb` is the recommended package format for full single-session system maintenance.
- **Hardware & Filesystem Testing:** Release benchmarks were measured on NVMe `ext4`; HDD, SATA SSD, external USB, `btrfs`, `ntfs`, and `exfat` hardware mounts were not attached during release validation.
- **Resetting or testing safely:** Use `./tool/reset_sandbox.sh` from the repository to test against `~/StorageKeeperSandbox` instead of personal folders.
