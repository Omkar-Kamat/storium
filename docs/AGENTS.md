# Storium V3 — Engineering instructions

Status: proposed repository-root agent instructions derived from approved V3 requirements and previously reviewed V2 project rules. Before installing this file, merge with any existing root/nested AGENTS.md, GEMINI.md and other applicable repository policies; do not overwrite stronger safety constraints or user changes. The archive does not modify the user's repository.

## Read first

- [Product scope](docs/V3_SPEC.md)
- [Architecture](docs/V3_ARCHITECTURE.md)
- [Scanner optimisation](docs/SCANNER_V3.md)
- [Linux authentication](docs/AUTHENTICATION_V3.md)
- [Implementation roadmap](docs/V3_ROADMAP.md)
- [Testing and release gates](docs/V3_TESTING.md)

## Mandatory engineering rules

1. Inspect the actual repository before modifying architecture or replacing services.
2. Preserve useful V2 functionality unless this approved specification explicitly changes it.
3. Prioritise scanner speed, correctness and UI responsiveness over feature expansion.
4. Profile and benchmark before/after performance-sensitive changes.
5. Reuse the unified file index; do not create redundant filesystem scanners.
6. Route all file modifications through central safety and operation engines.
7. Centralise elevated Linux operations in a narrowly restricted Polkit-backed service.
8. Allow authentication once per supported bounded maintenance session/batch, without storing passwords or running the app as root. No unrestricted sudoers rules or arbitrary elevated execution.
9. Preserve settings, protected paths, operation history, incomplete operations and Recovery records during migration.
10. Keep personal-file analysis local; no mandatory network models or accounts.
11. Maintain minimalist desktop UI, useful information and progressive disclosure.
12. Do not add deferred scope without explicit approval.
13. Avoid unnecessary rewrites, new dependencies or abstractions. Ask before adding a Dart/Flutter dependency or installing a system package, as required by the V2 project rules.
14. Add relevant unit, integration, safety and regression tests with each significant change.
15. Never trade correctness or safety for speed.
16. Never silently delete personal files or automatically purge Recovery; destructive personal-file operations require explicit approval.
17. Never claim completion without testing and verifying acceptance criteria.
18. Update architecture notes, benchmark evidence and roadmap after each phase.
19. Report unresolved defects, limitations and architectural choices before proceeding.
20. Keep the app buildable and previous functionality usable throughout development.

## Repository and coding conventions

- Audit current branch strategy first. Create the V3 development branch only in accordance with current repository rules and agreed branch plan; do not assume V2 branch naming still applies.
- Follow layered features (data/domain/ui), interface-driven communication and pure-Dart testable services when practical. UI does not import dart:io or directly invoke filesystem/OS commands.
- Use idiomatic Dart, focused single-purpose files, documented public classes/interfaces and non-trivial public methods, and existing strict analyzer/lint rules. Avoid unused imports/code, dead branches and commented-out implementations.
- Plan before edits or implementation commands. Keep changes small and reviewable; use existing working dependencies and services where safe.
- Never run destructive or file-modifying test commands outside the repo/designated sandbox. Manual scanning, cleanup, sorting and deletion tests must target ~/StorageKeeperSandbox only, not real personal folders. Verify the current repository sandbox setup before using any reset tool.
- Do not commit secrets, real personal paths/metadata, privileged tokens or sensitive diagnostics.
- Privileged maintenance and file-operation security changes require focused security review before release.
- Report actual results, do not invent benchmark numbers or mark checklists done without evidence.

## Implementation sequence

Phase 0: audit and baseline → Phase 1: scanner/index → Phase 2: safety/operations/authentication → Phase 3: desktop UI → Phase 4: storage intelligence → Phase 5: organisation → Phase 6: maintenance/drives → Phase 7: migration/consolidation → Phase 8: release validation.

Migration and testing run throughout. Do not bypass phase gates to add unrelated features.

## Definition of done

1. Requirements implemented and acceptance evidence recorded by ID.
2. Safety, privacy, failure handling, supported undo and migration checked.
3. flutter analyze exits cleanly and flutter test passes; run applicable integration/build/benchmark checks.
4. Update docs/HANDOFF.md or the verified canonical handoff document with results, status, limitations and next step; update roadmap checkboxes only when verified.
5. Commit according to repository Conventional Commit policy (feat:, fix:, docs:, chore:, test:). Do not commit unrelated user work.

If instructions conflict or necessary checks cannot be run, stop the affected phase, disclose the limitation and request a decision. Do not weaken safeguards or silently expand scope.
