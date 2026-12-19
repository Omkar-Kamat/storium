---
name: safe-file-operations
description: >-
  Enforces Storium's non-negotiable rules for moving, trashing/staging, restoring,
  and logging file operations. Use whenever implementing or reviewing any code
  that deletes, moves, renames, stages, trashes, or restores user or system files.
---

# Safe File Operations (`storage_keeper`)

Every file-mutating operation in Storium must obey the safety principles in `GEMINI.md` without exception.

## 1. Non-Negotiable Rules

1. **Recoverable Deletion Only:**
   - Never permanently delete (`File.delete`, `rm -rf`, `unlink`) a file without first creating or moving it to a recoverable staging/trash location with restore metadata.
   - Permanent purge may only happen from explicit user action inside the trash/staging review flow after confirmation.
2. **No Automatic Personal File Deletion:**
   - Personal files (photos, videos, audio, documents, downloads) must **never** be deleted or trashed automatically by background jobs or heuristics.
   - Require explicit user confirmation (e.g., swipe decision, drag-and-drop action, or confirmation dialog) before staging or deleting personal files.
3. **Logged and Undoable:**
   - Every destructive or mutating action (move, rename, stage/trash, restore) must be recorded in a persistent action log (e.g., SQLite) before or atomically with the operation.
   - Log entries must capture enough metadata to undo: action ID, timestamp, operation type, original path, destination/staging path, file size/checksum (when applicable), and status (`applied` / `undone`).
4. **Local-Only Processing:**
   - All file scanning, media analysis, hashing, and categorization stay strictly on-device. Never transmit file contents, paths, metadata, or analysis results over the network.

## 2. Standard Move / Trash / Restore Flow

1. **Pre-flight Check:** Verify source exists, destination is valid, and sufficient disk space is available (especially across filesystems where `rename` falls back to copy + verify + stage).
2. **Record Intent:** Write a pending entry to the action log with original path and target/staging path.
3. **Execute Safely:**
   - Prefer atomic `rename` when on the same filesystem.
   - Across filesystems, copy to staging, verify byte size (and hash for critical files), then remove source only after verification succeeds.
   - Handle name collisions in staging/trash deterministically (e.g., unique ID prefix) while preserving the original path in metadata for exact restore.
4. **Commit Log & Expose Undo:** Mark the action log entry complete and return an undo handle to the caller.
5. **Restore (`Undo`):** Move the file back from staging/trash to its original path (handling conflicts safely without overwriting newer files) and mark the log entry as `undone`.

## 3. Architecture & Testing Requirements

- Keep all `dart:io` file operations inside `core/services/` or `features/<feature>/data/`, behind abstract interfaces in `domain/` or `core/services/`.
- `ui/` must trigger file actions only through domain use cases / service interfaces and never construct raw filesystem paths or `File` objects.
- Unit-test move, stage/trash, restore, collision handling, and undo logging using temporary directories (`Directory.systemTemp.createTempSync`) or fake filesystem abstractions.
