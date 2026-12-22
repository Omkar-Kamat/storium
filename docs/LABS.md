# Developer Labs (`LabsPage`)

Storium's main product focuses on everyday storage health, safe cleanup, file organisation, and system updates in plain language. Advanced developer workflows remain fully implemented, tested, and maintained in **Labs** (`lib/features/labs/`), hidden from the main navigation, Attention Feed, and Auto Care by default.

## How to Access Labs

- **Default state:** Off by default (`V2FeatureFlag.labs` defaults to `false`). The main sidebar (`Home`, `Storage`, `Organise`, `Maintain`, `Activity`, `Settings`) does not mention Developer tools or Labs.
- **Opening Labs:** Go to **Settings -> Labs & Experimental Tools -> Open Labs** (or press `Alt+Shift+L` in V2 navigation).
- **Pinning Labs to Sidebar:** Inside **Labs -> Feature Flags**, toggle **Show Labs in Sidebar** (`V2FeatureFlag.labs`) to pin `Labs` to the sidebar footer.

## Features Currently in Labs

| Feature | Labs Location | Key Code & Services | Notes |
| --- | --- | --- | --- |
| **Advanced Git Actions** (branch cleanup, bulk fetch, fast-forward pull) | `Labs -> Developer -> Repositories` | `DeveloperPage`, `RepoMaintenanceDialog`, `DeveloperController`, `LocalGitMaintenanceService` | Deleted branches support immediate undo; pulls are blocked on dirty trees or non-fast-forward branches. |
| **Dependency Manager** | `Labs -> Developer -> Dependencies` | `DependencyManagerView`, `DependencyManagerController`, `LocalDependencyManagerService` | Inspects outdated packages and security advisories; updates run on a new branch. |
| **Licence Listing** | `Labs -> Developer -> Dependencies` | `DependencyManagerView`, `DependencyParsers`, `LocalDependencyManagerService` | Lists declared/SPDX licences (`npm`, `cargo`, `pub`, `pip`) alongside dependencies. |
| **Developer Toolchain Updater** | `Labs -> Dev Toolchains` | `DeveloperToolchainsView`, `UpdatesController`, `DeveloperToolchainService` | Checks/updates Flutter, Node (`nvm`/`fnm`), Rust (`rustup`), and global `npm` packages; excluded from `Maintain` and `UpdatesRecommendationProvider`. |
| **Docker Tools** | `Labs -> Developer -> Cache Cleaner` | `DeveloperCacheView`, `DeveloperCacheController`, `LocalDeveloperCacheService` | Optional Docker container/image/volume inspection with explicit CLI command confirmation before execution. |
| **Developer Automation Tasks** | `Labs -> Automation` | `AutomationPage(showDeveloperTasks: true)`, `ScheduledAutomationSection`, `LocalAutomationService` | `devFetchRepos`, `devCheckDependencies`, and `devStaleBuildSuggestion`; hidden from main Auto Care. |

## Excluded from Main Product Surfaces

- **Main Navigation:** `V2Sidebar` (`Home`, `Storage`, `Organise`, `Maintain`, `Activity`, `Settings`) and `AppSidebar` (with `showDeveloper: false`) do not expose Developer or Labs entries by default.
- **Attention Feed:** `ProjectsRecommendationProvider` is not wired into `DefaultAttentionFeedEngine` in `lib/main.dart`, and `UpdatesRecommendationProvider` filters out `UpdateSource.developer`.
- **Auto Care:** `ScheduledAutomationSection` defaults `showDeveloperTasks: false`, hiding developer background jobs from main Auto Care while keeping `LocalAutomationService` unit-tested.

## How a Labs Feature Is Promoted Later

Before promoting any Labs feature into the main product (as was done for **Project Hibernation** in V2 Storage), it must satisfy all of the following criteria:

1. **Clear everyday value & opt-in relevance:** Only surface in the main UI when relevant to the user (e.g., only when development folders are configured, or via an explicit user opt-in) so non-developers never see developer jargon.
2. **Plain-language copy:** Replace CLI/jargon terminology with human-friendly wording aligned with `docs/GLOSSARY.md`.
3. **Safety & recoverability parity:** Any file-modifying action must route through `SafeTrashService` (Recovery) or `SafeFileMover`, log to `action_log`, support Undo, and never auto-delete or auto-modify personal/source files.
4. **Honest accounting & previews:** Show exact previews before execution and report freed space honestly (never claiming space for items held in Recovery).
5. **Gated rollout via `V2FeatureFlag`:**
   - Add or reuse a dedicated `V2FeatureFlag` (default `false`) in `lib/core/services/feature_flag_service.dart`.
   - Wire the feature into its target V2 destination (`Storage`, `Maintain`, `Home`, or `Auto Care`) behind that flag.
   - If it belongs in the Attention Feed or Auto Care, gate its provider/task behind the same flag and verify deep-link navigation.
6. **Verification & sign-off:** Pass `flutter analyze`, full `flutter test`, `flutter build linux --debug`, and a **Safety Auditor** review before flipping the flag default to `true`.
