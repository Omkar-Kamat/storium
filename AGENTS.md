# Storium (`storage_keeper`) — Engineering & Project Rules

Every agent working in this repository must follow these rules without exception.

## Read first

- [Product scope](docs/V3_SPEC.md)
- [Architecture](docs/V3_ARCHITECTURE.md)
- [Scanner optimisation](docs/SCANNER_V3.md)
- [Linux authentication](docs/AUTHENTICATION_V3.md)
- [Implementation roadmap](docs/V3_ROADMAP.md)
- [Testing and release gates](docs/V3_TESTING.md)
- [Progress tracker](docs/V3_PROGRESS.md)
- [Handoff log](docs/HANDOFF.md)

## Non-negotiable safety & product principles

1. **Recoverable deletion only:** Nothing is permanently deleted without a recoverable copy (e.g., staging/Recovery with restore capability). Moving files to Recovery does not claim freed disk space until purged.
2. **No automatic personal file deletion:** Personal files are never deleted automatically; explicit user confirmation is required. Never silently delete personal files or automatically purge Recovery.
3. **Logged and undoable:** Every destructive action must be recorded in an action log and be undoable.
4. **Local-only analysis:** All file scanning, media analysis, and categorization stay on this computer. Never transmit user files, metadata, or analysis results off-device. No mandatory cloud models or accounts.
5. **Central safety & operation pipeline:** Route all file modifications through central safety and operation engines.
6. **Narrowly restricted privilege escalation:** Centralise elevated Linux operations in a narrowly restricted Polkit-backed service. Allow authentication once per supported bounded maintenance session/batch, without storing passwords or running the app as root. No unrestricted `sudoers` rules or arbitrary elevated execution.
7. **Safe migration:** Preserve settings, protected paths, Folder Targets, operation history, incomplete operations, and Recovery records during migration.
8. **Product & UI principles:** Fewer screens (five primary destinations + Settings), recommendations over tools, plain language (see [docs/GLOSSARY.md](docs/GLOSSARY.md)), minimalist desktop UI, useful information, and progressive disclosure.

## Mandatory engineering rules

1. Inspect the actual repository before modifying architecture or replacing services.
2. Preserve useful V2 functionality unless the approved V3 specification explicitly changes it.
3. Prioritise scanner speed, correctness, and UI responsiveness over feature expansion.
4. Profile and benchmark before/after performance-sensitive changes.
5. Reuse the unified file index; do not create redundant filesystem scanners.
6. Do not add deferred scope without explicit approval.
7. Avoid unnecessary rewrites, new dependencies, or abstractions. Never add a Dart/Flutter dependency to `pubspec.yaml` or install a system package without asking the user first.
8. Add relevant unit, integration, safety, and regression tests with each significant change.
9. Never trade correctness or safety for speed.
10. Never claim completion without testing and verifying acceptance criteria.
11. Update architecture notes, benchmark evidence, and roadmap/progress after each phase.
12. Report unresolved defects, limitations, and architectural choices before proceeding.
13. Keep the app buildable and previous functionality usable throughout development.

## Architecture & coding conventions

- **Layered structure:** Follow the layered feature structure in `lib/core/` and `lib/features/<feature>/{data,domain,ui}/`.
- **UI knows nothing about the file system:** Code in `ui/` (widgets, pages, view models) must never import `dart:io` or interact with file paths, directories, or OS commands directly.
- **Interface-driven communication:** Features communicate with `core/services/` and `data/` repositories strictly through abstract interfaces (e.g., in `domain/` or `core/services/`).
- **Services are testable without Flutter:** Services, domain logic, and data layers must be pure Dart wherever possible and must not depend on `package:flutter/widgets.dart` or `BuildContext`, so they can be unit-tested in isolation with mocks/fakes.
- **Code style:** Keep files focused and single-purpose. Use idiomatic Dart names (`UpperCamelCase` for types, `lowerCamelCase` for members/variables, `snake_case.dart` for files). Every public class, interface, and non-trivial public method must have concise `///` doc comments. No unused imports, variables, dead branches, or commented-out code. Respect all rules in `analysis_options.yaml`.

## Process & safety boundaries

- **Branching:** Audit current branch strategy first. Create the V3 development branch only in accordance with current repository rules and agreed branch plan; do not assume V2 branch naming (`release/2.0`) still applies.
- **Plan first:** Always produce a short, clear plan before editing files or running implementation commands. Keep changes small and reviewable.
- **Sandbox safety:** Never run destructive commands (e.g., `rm`, `mv`, `chmod`, `dd`, or file-modifying scripts) outside the repository / designated sandbox folder.
- **Manual testing in sandbox only:** All manual testing of file scanning, cleanup, sorting, or deletion must target `~/StorageKeeperSandbox` only — never real user directories (`~/Pictures`, `~/Documents`, `~/Downloads`, etc.). Verify the current repository sandbox setup before using `./tool/reset_sandbox.sh`.
- **Secrets & security review:** Do not commit secrets, real personal paths/metadata, privileged tokens, or sensitive diagnostics. Privileged maintenance and file-operation security changes require focused security review before release.
- **Honest reporting:** Report actual results; do not invent benchmark numbers or mark checklists done without evidence.

## Implementation sequence

Phase 0: audit and baseline → Phase 1: scanner/index → Phase 2: safety/operations/authentication → Phase 3: desktop UI → Phase 4: storage intelligence → Phase 5: organisation → Phase 6: maintenance/drives → Phase 7: migration/consolidation → Phase 8: release validation.

Migration and testing run throughout. Do not bypass phase gates to add unrelated features.

## Definition of done

1. Requirements implemented and acceptance evidence recorded by ID (for code/feature tasks).
2. Safety, privacy, failure handling, supported undo, and migration checked.
3. `flutter analyze` exits with zero issues and `flutter test` passes; run applicable integration/build/benchmark checks.
4. Update `docs/HANDOFF.md` with results, status, limitations, and next step; update `docs/V3_PROGRESS.md` / roadmap checkboxes only when verified.
5. Commit according to repository Conventional Commit policy (`feat:`, `fix:`, `docs:`, `chore:`, `test:`). Do not commit unrelated user work.

If instructions conflict or necessary checks cannot be run, stop the affected phase, disclose the limitation, and request a decision. Do not weaken safeguards or silently expand scope.
