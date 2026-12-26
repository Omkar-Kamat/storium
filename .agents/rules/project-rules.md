---
trigger: always_on
---

# Storium (`storage_keeper`) — Project Rules

Every agent working in this repository must follow these rules without exception. See [AGENTS.md](AGENTS.md) for the full V3 engineering instructions and implementation sequence.

## 1. Product Summary & Safety Principles

**Storium** (`storage_keeper`) is a Linux (Ubuntu) desktop application built with Flutter that cleans storage, manages system and app updates, and sorts photos, videos, audio, and general files using swipe review and drag-and-drop workflows.

### Non-Negotiable Safety Principles
- **Recoverable deletion only:** Nothing is permanently deleted without a recoverable copy (e.g., staging/Recovery with restore capability).
- **No automatic personal file deletion:** Personal files are never deleted automatically; explicit user confirmation is required. Never silently delete personal files or automatically purge Recovery.
- **Logged and undoable:** Every destructive action must be recorded in an action log and be undoable.
- **Local-only analysis:** All file scanning, media analysis, and categorization stay on this computer. Never transmit user files, metadata, or analysis results off-device. No mandatory cloud models or accounts.
- **Central safety & operation pipeline:** Route all file modifications through central safety and operation engines.
- **Narrowly restricted privilege escalation:** Centralise elevated Linux operations in a narrowly restricted Polkit-backed service. Allow authentication once per supported bounded maintenance session/batch without storing passwords or running the app as root. No unrestricted `sudoers` rules or arbitrary elevated execution.
- **Safe migration:** Preserve settings, protected paths, Folder Targets, operation history, incomplete operations, and Recovery records during migration.

### Product & Design Principles
- **Fewer screens:** Consolidate overlapping views into focused destinations (five primary destinations + Settings).
- **Recommendations over tools:** Surface clear, actionable recommendations rather than exposing raw technical tools by default.
- **Plain language:** Use everyday, human-friendly wording across all UI labels, dialogs, and reports (see `docs/GLOSSARY.md`).
- **Minimalist desktop UI:** Keep useful information prominent with progressive disclosure.
- **Safe by default:** Destructive actions are recoverable, logged, and undoable; moving files to Recovery does not claim freed disk space until purged.

## 2. Architecture

Follow the layered feature structure in `lib/core/` and `lib/features/<feature>/{data,domain,ui}/`:
- **UI knows nothing about the file system:** Code in `ui/` (widgets, pages, view models) must never import `dart:io` or interact with file paths, directories, or OS commands directly.
- **Interface-driven communication:** Features communicate with `core/services/` and `data/` repositories strictly through abstract interfaces (e.g., in `domain/` or `core/services/`).
- **Services are testable without Flutter:** Services, domain logic, and data layers must be pure Dart wherever possible and must not depend on `package:flutter/widgets.dart` or `BuildContext`, so they can be unit-tested in isolation with mocks/fakes.
- **Reuse unified index:** Do not create redundant filesystem scanners; reuse the unified file index.

## 3. Code Style

- **Small files:** Keep files focused and single-purpose; split large classes or widgets into small, cohesive files.
- **Clear names:** Use descriptive, idiomatic Dart names (`UpperCamelCase` for types, `lowerCamelCase` for members/variables, `snake_case.dart` for files).
- **Documented public classes:** Every public class, interface, and non-trivial public method must have concise `///` doc comments.
- **No unused code:** No unused imports, variables, dead branches, or commented-out code. Respect all rules in `analysis_options.yaml`.

## 4. Definition of Done

A task is not complete until all five checks are satisfied:
1. **Requirements & evidence:** Requirements implemented and acceptance evidence recorded by ID (for code/feature tasks).
2. **Safety & privacy:** Safety, privacy, failure handling, supported undo, and migration checked.
3. **Analyze & tests:** `flutter analyze` exits with zero issues and `flutter test` passes; run applicable integration/build/benchmark checks.
4. **Handoff & progress:** `docs/HANDOFF.md` is updated with results, status, limitations, and next step; `docs/V3_PROGRESS.md` / roadmap checkboxes updated only when verified.
5. **Committed:** Changes are committed with a Conventional Commit message (`feat:`, `fix:`, `docs:`, `chore:`, `test:`). Do not commit unrelated user work.

## 5. Process

- **Branching:** Audit current branch strategy first. Create the V3 development branch only in accordance with current repository rules and agreed branch plan; do not assume V2 branch naming (`release/2.0`) still applies.
- **Plan first:** Always produce a short, clear plan before editing files or running implementation commands.
- **Ask before adding packages:** Never add a new Dart/Flutter dependency to `pubspec.yaml` or install a system package without asking the user first.
- **Scope discipline:** Do not add deferred scope without explicit approval. Never trade correctness or safety for speed.
- **Sandbox safety:** Never run destructive commands (e.g., `rm`, `mv`, `chmod`, `dd`, or file-modifying scripts) outside the repository / designated sandbox folder.
- **Manual testing in sandbox only:** All manual testing of file scanning, cleanup, sorting, or deletion must target `~/StorageKeeperSandbox` only — never real user directories (`~/Pictures`, `~/Documents`, `~/Downloads`, etc.). Verify the current repository sandbox setup before using `./tool/reset_sandbox.sh`.
- **Secrets & security:** Do not commit secrets, real personal paths/metadata, privileged tokens, or sensitive diagnostics. Privileged maintenance and file-operation security changes require focused security review before release.
- **Honest reporting:** Report actual results; do not invent benchmark numbers or mark checklists done without evidence.
