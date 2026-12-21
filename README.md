# Storium

A local-first desktop application for Ubuntu that cleans storage safely, manages system and developer updates, and sorts photos, videos, audio, and documents using swipe review and drag-and-drop workflows.

## Highlights

- **Recoverable by Design:** Every destructive file operation moves items to **Safe Trash** (default `30` days retention for personal files, `7` days for developer artifacts), is logged in local SQLite, and supports one-click **Undo**.
- **Storage Dashboard & Cleanup:** Background-isolate disk scan, Safe Junk Cleaner (7 categories with dry-run preview), Biggest & Forgotten Files finder, and Duplicate & Similar Photo detector (`dHash` similarity slider).
- **Media & File Sorting:** Full-screen Tinder-style Swipe Review (`ArrowLeft`, `ArrowRight`, `ArrowDown`, `Z`), `media_kit` video/audio playback, drag-and-drop Folder Targets, Smart Sessions, Audio/Documents Organizers, Downloads Inbox, and Sorting Rules.
- **Unified Update Manager:** Inspect and install APT, Snap, Flatpak, and Developer Toolchain (`flutter`, `nvm`/`fnm`, `rustup`, global `npm`) updates with standard `pkexec` authentication, live logs, reboot detection, and post-update cleanup.
- **Developer Tools:** Local Git repository dashboard, regenerable build/dependency cache cleaner (with optional Docker inspection), Git housekeeping (fetch all, fast-forward pull, protected-branch-safe cleanup), and cross-project Dependency Manager with branch-only updates.
- **Quiet Companion:** User-level `systemd` automation timers, headless CLI (`storage_keeper --task=...`), `notify-send` alerts, and native D-Bus system tray (`--minimized`).

## Screenshots

| Dashboard | Cleanup |
| :---: | :---: |
| ![Storium Dashboard](docs/screenshots/dashboard.png) | ![Storium Cleanup](docs/screenshots/cleanup.png) |

| Updates | Developer |
| :---: | :---: |
| ![Storium Updates](docs/screenshots/updates.png) | ![Storium Developer](docs/screenshots/developer.png) |

## Installation (Ubuntu 24.04+ / amd64)

Download the latest release assets from [GitHub Releases](https://github.com/Omkar-Kamat/storium/releases).

### Option 1: `.deb` Package (Recommended)

```bash
sudo apt update
sudo apt install ./storium_1.0.0_amd64.deb
```

Launch from your application menu (**Storium**) or run:

```bash
storage_keeper
```

### Option 2: Snap Package

```bash
sudo snap install ./storium_1.0.0_amd64.snap --dangerous
```

### Option 3: Portable Tarball

```bash
mkdir -p ~/.local/opt/storium
tar -xzf storium-1.0.0-linux-amd64.tar.gz -C ~/.local/opt/storium
~/.local/opt/storium/storage_keeper
```

### Option 4: Build from Source

Prerequisites: Flutter `3.50.3+` (Linux desktop enabled), `clang`, `cmake`, `ninja-build`, `pkg-config`, `libgtk-3-dev`, `liblzma-dev`, `libmpv-dev`.

```bash
flutter pub get
flutter build linux --release
./packaging/deb/build_deb.sh 1.0.0
```

## Documentation

- [User Guide](docs/USER_GUIDE.md)
- [Changelog](CHANGELOG.md)
- [Developer Sandbox Guide](docs/SANDBOX.md)

## Git Workflow

- **`main`**: Production-ready releases.
- **`develop`**: Integration branch for upcoming releases.
- **`feature/<name>`**: Short-lived feature branches created from `develop` and merged back via pull request.

### Conventional Commits

Use [Conventional Commits](https://www.conventionalcommits.org/) for all commit messages:

- `feat`: A new feature
- `fix`: A bug fix
- `chore`: Maintenance, tooling, or configuration changes
- `docs`: Documentation updates
- `test`: Adding or updating tests
