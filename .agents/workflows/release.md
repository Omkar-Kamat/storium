---
description: Bump version, update changelog, and build Linux release packages.
---

# Release Workflow (`/release`)

Prepare and build a new Storium (`storage_keeper`) Linux release.

1. **Pre-Release Checks:**
   - Ensure working tree is clean on `develop` or a release branch (`release/vX.Y.Z`).
   - Run `flutter analyze` and `flutter test` — both must pass with zero issues.

2. **Bump Version:**
   - Update `version: X.Y.Z+N` in `pubspec.yaml` according to Semantic Versioning (major/minor/patch + incremented build number).

3. **Update Changelog:**
   - Create or update `CHANGELOG.md` with a new section `## [X.Y.Z] - YYYY-MM-DD` summarizing `Added`, `Changed`, `Fixed`, and `Removed` items since the previous release.

4. **Build Linux Release:**
   - Run `flutter build linux --release`.
   - Verify the release bundle exists under `build/linux/x64/release/bundle/`.
   - Package the release artifact (e.g., tarball or `.deb` if packaging scripts exist) and verify it launches cleanly.

5. **Commit & Tag:**
   - Update `docs/HANDOFF.md`.
   - Commit with `chore(release): vX.Y.Z` and create an annotated git tag `vX.Y.Z`.
