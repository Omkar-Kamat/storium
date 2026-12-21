---
description: Create a feature branch, write a plan, build, test, update handoff, and open a pull request.
---

# New Feature Workflow (`/new-feature`)

Follow these steps when starting a new feature in Storium (`storage_keeper`):

1. **Sync & Branch:**
   - Ensure the working tree is clean (`git status`).
   - Switch to `develop` and pull latest changes (`git checkout develop && git pull --ff-only`).
   - Create a descriptive feature branch: `git checkout -b feature/<short-kebab-name>`.

2. **Read Context & Plan First:**
   - Read `GEMINI.md` and `docs/HANDOFF.md`.
   - Produce a short, clear implementation plan before editing files or adding dependencies.
   - Ask the user before adding any new package to `pubspec.yaml` or installing system packages.

3. **Implement Following Architecture & Safety Rules:**
   - Keep `lib/features/<feature>/{data,domain,ui}/` and `lib/core/` cleanly separated.
   - Never import `dart:io` or run OS commands from `ui/`.
   - Keep services pure Dart and interface-driven so they are unit-testable without Flutter.
   - Ensure all destructive file actions are recoverable, logged, undoable, and require explicit user confirmation for personal files.

4. **Build & Verify:**
   - Run `flutter analyze` and fix all issues (must exit with 0).
   - Run `flutter test` and ensure all tests pass.
   - Verify Linux desktop build/run (`flutter build linux --debug` or `flutter run -d linux`) if UI or runner files changed.

5. **Handoff & Commit:**
   - Add a new entry to `docs/HANDOFF.md` with status and next step.
   - Commit changes using Conventional Commits (e.g., `feat: <summary>`).

6. **Open Pull Request:**
   - Push the feature branch: `git push -u origin feature/<short-kebab-name>`.
   - Open a PR targeting `develop` using `.github/pull_request_template.md` (via GitHub MCP or `gh pr create`).
