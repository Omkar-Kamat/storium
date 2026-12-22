# Migrating from Storium V1 to V2 (2.0.0)

Storium 2.0.0 redesigns the app around three everyday workflows — **Clean**, **Organise**, and **Maintain** — while keeping all of your existing V1 data, backups, and settings safe.

## Your Data & Settings Upgrade Automatically

When you launch Storium 2.0.0 for the first time:

- **Automatic database backup & migration:** Your existing SQLite database (`$XDG_DATA_HOME/storage_keeper/storage_keeper.db`) is automatically backed up before any schema changes run. If anything goes wrong during migration, Storium rolls back cleanly and shows recovery options.
- **Preserved history & files:** All `action_log` entries, `trash_index` items (now shown as **Recovery**), sorting `rules`, `settings`, `scan_cache`, and `media_index` records are preserved.
- **Auto Care schedule migration:** Any V1 `automation_jobs_v1` schedules are migrated into the new **Auto Care** settings, and legacy V1 `systemd` timers are replaced by the single idle-aware `storage-keeper-auto-care` timer.

## What Moved

| V1 Location | V2 Location | Notes |
|---|---|---|
| **Dashboard** | **Home** | Now features a plain-language **Attention Feed** highlighting what needs action right now. |
| **Cleanup** (Safe Junk, Biggest & Forgotten Files, Duplicates) | **Storage** (`Clean` workflow) | Unified **Storage Explorer**, **Smart Cleanup**, **Best Copy** (similar/duplicate photo comparison), **Storage Timeline**, and **Project Hibernation**. |
| **Safe Trash** | **Recovery** (inside **Storage** and **Maintain**) | Plain-language recovery view; moving items to Recovery keeps them on disk until you explicitly **Empty Recovery**. |
| **Media Review** (Swipe Review, Audio, Documents, Downloads Inbox) | **Organise** (`File Inbox` & `Swipe Review`) | One unified **File Inbox** with smart triage, **Swipe Review**, drag-and-drop **Folder Targets** (`1`–`9`), and learned destination suggestions. |
| **Updates** | **Maintain** | Streamlined view for **System (APT)**, **Snap**, and **Flatpak** updates, plus **Auto Care** and **Recovery**. |
| **Automation** | **Auto Care** (inside **Maintain** / **Settings**) | Replaced complex cron/schedule forms with five plain switches and idle/battery awareness. |
| **Never Touch Folders** | **Places** (**Settings → Places**) | Manage both **Favourite Folders** (`1`–`9` shortcuts) and **Protected Locations** together. |

## What Is Now in Labs

Advanced developer workflows have been moved out of the main sidebar, Attention Feed, and Auto Care into **Labs** so everyday users see a calmer, plain-language interface. Nothing was deleted — everything remains tested and available whenever you want it.

**How to open Labs:**
- Go to **Settings → Labs & Experimental Tools → Open Labs**, or press **`Alt+Shift+L`**.
- To pin **Labs** to the sidebar footer, toggle **Show Labs in Sidebar** under **Labs → Feature Flags**.

**Features inside Labs:**
- **Advanced Git Actions** (branch cleanup, bulk fetch, fast-forward pull) — `Labs → Developer → Repositories`
- **Dependency Manager & Licence Listing** (outdated packages, advisories, SPDX licences, branch-only updates) — `Labs → Developer → Dependencies`
- **Docker Tools** (container/image/volume inspection with explicit CLI confirmation) — `Labs → Developer → Cache Cleaner`
- **Developer Toolchain Updater** (`flutter`, `nvm`/`fnm`, `rustup`, global `npm`) — `Labs → Dev Toolchains`
- **Developer Automation Tasks** (`devFetchRepos`, `devCheckDependencies`, `devStaleBuildSuggestion`) — `Labs → Automation`

> **Note:** **Project Hibernation** (cleaning unused build and dependency folders such as `node_modules`, `target`, or `build`) graduated from Labs into the main **Storage** screen in V2.
