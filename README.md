# Storium

**Clean, Organise, and Maintain** your Ubuntu storage safely — local-first, recoverable, and written in plain language.

## Highlights

- **Home & Attention Feed:** Plain-language recommendations for clutter, files ready to sort, and system updates, with honest disk-space accounting.
- **Clean (`Storage`):** Instant-startup **Storage Explorer**, **Storage Timeline**, **Smart Cleanup**, **Best Copy** (side-by-side similar & duplicate photo comparison), and **Project Hibernation** for unused build folders.
- **Organise (`File Inbox` & `Swipe Review`):** Unified **File Inbox** triage, full-screen **Swipe Review** (`ArrowLeft`, `ArrowRight`, `ArrowDown`, `Z`) with `media_kit` video/audio playback, drag-and-drop **Folder Targets** (`1`–`9`), and local-only learned destination suggestions.
- **Maintain (`Updates`, `Recovery`, `Auto Care`):** Unified **System (APT)**, **Snap**, and **Flatpak** update manager with `pkexec` authentication and reboot detection; **Recovery** (recoverable holding area with explicit **Empty Recovery** confirmation); and optional **Auto Care** with five plain switches and idle/battery awareness.
- **Fast Navigation & Places:** `Ctrl+K` command palette and universal local search, plus **Places** (**Settings → Places**) for **Favourite Folders** (`1`–`9`) and **Protected Locations** (system folders, hidden config, and source code).
- **Desktop Integration & Safety:** External drive detection with disconnect protection, GNOME Files **Open in Storage Keeper** integration, versioned JSON Settings Export/Import, interrupt-safe pause/resume/rollback, and automatic V1-to-V2 SQLite migration.
- **Developer Labs:** Advanced Git actions, Dependency Manager & Licence Listing, Developer Toolchain Updater, Docker Tools, and developer automation live cleanly in **Labs** (**Settings → Labs & Experimental Tools** or `Alt+Shift+L`, off by default).

## Screenshots

| Home | Clean (Storage) |
| :---: | :---: |
| ![Storium Home](docs/screenshots/home.png) | ![Storium Storage](docs/screenshots/storage.png) |

| Organise (File Inbox) | Maintain (Updates) |
| :---: | :---: |
| ![Storium Organise](docs/screenshots/organise.png) | ![Storium Maintain](docs/screenshots/maintain.png) |

## Installation (Ubuntu 24.04+ / amd64)

Download the latest release assets from [GitHub Releases](https://github.com/Omkar-Kamat/storium/releases).

### Option 1: `.deb` Package (Recommended)

```bash
sudo apt update
sudo apt install ./storium_2.0.0_amd64.deb
```

Launch from your application menu (**Storium**) or run:

```bash
storage_keeper
```

### Option 2: Snap Package

```bash
sudo snap install ./storium_2.0.0_amd64.snap --dangerous
```

### Option 3: Portable Tarball

```bash
mkdir -p ~/.local/opt/storium
tar -xzf storium-2.0.0-linux-amd64.tar.gz -C ~/.local/opt/storium
~/.local/opt/storium/storage_keeper
```

### Option 4: Build from Source

Prerequisites: Flutter `3.50.3+` (Linux desktop enabled), `clang`, `cmake`, `ninja-build`, `pkg-config`, `libgtk-3-dev`, `liblzma-dev`, `libmpv-dev`.

```bash
flutter pub get
flutter build linux --release --build-name=2.0.0 --build-number=2
./packaging/deb/build_deb.sh 2.0.0
```

## Documentation

- [V1 to V2 Migration Notes](docs/MIGRATION_V1_TO_V2.md)
- [Changelog](CHANGELOG.md)
- [Developer Labs Guide](docs/LABS.md)
- [User Guide](docs/USER_GUIDE.md)
- [Developer Sandbox Guide](docs/SANDBOX.md)

## Git Workflow

- **`main`**: Production-ready releases (`v2.0.0`).
- **`release/2.0`**: Long-lived V2 integration branch.
- **`feature/<name>`**: Short-lived feature branches merged back via pull request.

### Conventional Commits

Use [Conventional Commits](https://www.conventionalcommits.org/) for all commit messages:

- `feat`: A new feature
- `fix`: A bug fix
- `chore`: Maintenance, tooling, or configuration changes
- `docs`: Documentation updates
- `test`: Adding or updating tests
