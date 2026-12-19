---
description: Review the current diff against GEMINI.md and list problems.
---

# Review Workflow (`/review`)

Review all current changes against `GEMINI.md` and report any violations or risks.

1. **Collect the Diff:**
   - Run `git status` and inspect unstaged, staged, and branch diffs (`git diff`, `git diff --cached`, and `git diff develop...HEAD` if on a feature branch).
   - Read `GEMINI.md` to verify every rule.

2. **Check Against `GEMINI.md` Rules:**
   - **Safety Principles:**
     - Any permanent deletion without a recoverable staging/trash copy?
     - Any automatic deletion of personal files without explicit user confirmation?
     - Any destructive action missing action-log recording or undo support?
     - Any network transmission of user files, metadata, or analysis results?
   - **Architecture:**
     - Does any file in `ui/` import `dart:io` or access file paths, directories, or OS commands directly?
     - Do features bypass abstract interfaces in `domain/` or `core/services/`?
     - Do `services/`, `domain/`, or `data/` files import `package:flutter/widgets.dart` or depend on `BuildContext`?
   - **Code Style:**
     - Large/unfocused files, unclear naming, missing `///` doc comments on public classes/interfaces/methods, unused imports/variables, or dead code?
   - **Process & Definition of Done:**
     - Were new packages added to `pubspec.yaml` without approval?
     - Are `flutter analyze` and `flutter test` clean?
     - Is `docs/HANDOFF.md` updated when required?

3. **Report Findings:**
   - List each problem grouped by severity (`Critical`, `Warning`, `Style`) with exact file paths, line numbers, and a concrete fix recommendation.
   - If no problems are found, explicitly state that the diff complies with `GEMINI.md`.
