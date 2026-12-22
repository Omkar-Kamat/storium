---
trigger: always_on
---

# Storium (`storage_keeper`) — Project Rules

Every agent working in this repository must follow these rules without exception.

## 1. Product Summary & Safety Principles

**Storium** (`storage_keeper`) is a Linux (Ubuntu) desktop application built with Flutter that cleans storage, manages system and app updates, and sorts photos, videos, audio, and general files using swipe review and drag-and-drop workflows.

### Non-Negotiable Safety Principles
- **Recoverable deletion only:** Nothing is permanently deleted without a recoverable copy (e.g., staging/trash with restore capability).
- **No automatic personal file deletion:** Personal files are never deleted automatically; explicit user confirmation is required.
- **Logged and undoable:** Every destructive action must be recorded in an action log and be undoable.
- **Local-only analysis:** All file scanning, media analysis, and categorization stay on this computer. Never transmit user files, metadata, or analysis results off-device.

### V2 Product & Design Principles
- **Fewer screens:** Consolidate overlapping views into focused V2 destinations instead of sprawling tabs.
- **Recommendations over tools:** Surface clear, actionable recommendations rather than exposing raw technical tools by default.
- **Plain language:** Use everyday, human-friendly wording across all UI labels, dialogs, and reports (see `docs/GLOSSARY.md`).
- **Local only:** All scanning, media analysis, and categorization stay on this computer; never send user files, metadata, or results off-device.
- **Safe by default:** Destructive actions are recoverable, logged, and undoable; moving files to Recovery does not claim freed disk space until purged.
- **Nothing deleted without approval:** Never delete personal files or empty Recovery automatically; explicit user approval is always required.

## 2. Architecture

Follow the layered feature structure in `lib/core/` and `lib/features/<feature>/{data,domain,ui}/`:
- **UI knows nothing about the file system:** Code in `ui/` (widgets, pages, view models) must never import `dart:io` or interact with file paths, directories, or OS commands directly.
- **Interface-driven communication:** Features communicate with `core/services/` and `data/` repositories strictly through abstract interfaces (e.g., in `domain/` or `core/services/`).
- **Services are testable without Flutter:** Services, domain logic, and data layers must be pure Dart wherever possible and must not depend on `package:flutter/widgets.dart` or `BuildContext`, so they can be unit-tested in isolation with mocks/fakes.

## 3. Code Style

- **Small files:** Keep files focused and single-purpose; split large classes or widgets into small, cohesive files.
- **Clear names:** Use descriptive, idiomatic Dart names (`UpperCamelCase` for types, `lowerCamelCase` for members/variables, `snake_case.dart` for files).
- **Documented public classes:** Every public class, interface, and non-trivial public method must have concise `///` doc comments.
- **No unused code:** No unused imports, variables, dead branches, or commented-out code. Respect all rules in `analysis_options.yaml`.

## 4. Definition of Done

A task is not complete until all four checks are satisfied:
1. **Analyze clean:** `flutter analyze` exits with zero issues.
2. **Tests pass:** `flutter test` passes with all relevant tests green.
3. **Handoff entry written:** `docs/HANDOFF.md` is updated with status and next step.
4. **Committed:** Changes are committed with a Conventional Commit message (e.g., `feat:`, `fix:`, `docs:`, `chore:`, `test:`).

## 5. Process

- **Branching:** Long-lived V2 integration branch is `release/2.0`; all V2 feature branches start from `release/2.0`.
- **Plan first:** Always produce a short, clear plan before editing files or running implementation commands.
- **Ask before adding packages:** Never add a new Dart/Flutter dependency to `pubspec.yaml` or install a system package without asking the user first.
- **Sandbox safety:** Never run destructive commands (e.g., `rm`, `mv`, `chmod`, `dd`, or file-modifying scripts) outside the repository / designated sandbox folder.
- **Manual testing in sandbox only:** All manual testing of file scanning, cleanup, sorting, or deletion must target `~/StorageKeeperSandbox` only — never real user directories (`~/Pictures`, `~/Documents`, `~/Downloads`, etc.). Reset it anytime with `./tool/reset_sandbox.sh`.
