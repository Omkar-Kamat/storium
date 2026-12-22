# Storium V2 Plain-Language Glossary

Storium V2 follows a **plain language** principle: every label, button, dialog, and report should describe what happens to the user's files in everyday terms, never internal implementation jargon.

---

## Wording Rules

1. **Describe the user outcome, not the algorithm.** Say what the file is or what will happen, not how the code detected or moved it.
2. **Be honest about disk space.** Moving files to **Recovery** keeps a copy on disk and frees **0 bytes** until Recovery is emptied. Never say "Space freed" or "Space recovered" for items moved to Recovery.
3. **Prefer short, active verbs.** Use *Clean*, *Move*, *Keep*, *Restore*, *Empty*, and *Review* instead of *Purge*, *Stage*, *Reclaim*, or *Execute*.
4. **Keep technical details out of primary labels.** If a power user needs extra detail (such as a file path, command, or size breakdown), place it in secondary helper text or a details view.

---

## Preferred Terms

| Avoid (Technical / V1 Jargon) | Use Instead (Plain V2 Wording) | Context / Notes |
|---|---|---|
| `perceptual hash match` / `dHash match` | **Similar photos** | Photo comparison and Best Copy recommendations. |
| `purge obsolete artifacts` | **Clean unused build files** | Project Hibernation and developer cache cleanup. |
| `holding area` / `staging` / `trash_index` | **Recovery** | Recoverable storage where removed files wait before permanent deletion. |
| `Space recovered` / `Space saved` / `Freed` (when moved to holding) | **Moved to Recovery (still on disk)** | Use **Freed on disk** only when items are permanently deleted from Recovery. |
| `Purge expired` / `Purge items` | **Empty Recovery** / **Delete permanently** | Always paired with explicit confirmation and the exact size to be freed. |
| `EXDEV cross-device fallback` | **Moving across drives** | Progress or error messages when moving files between disks. |
| `Dry run` | **Preview only (no changes)** | Toggles or modes that simulate an action without touching files. |
| `systemd --user timer` / `headless CLI task` | **Scheduled Auto Care** | Auto Care settings and schedule summaries. |
| `Orphaned dependencies` / `stale cache` | **Unused project files** | Project Hibernation recommendations. |
| `Sharpness score` / `quality heuristic` | **Best quality** / **Blurry photo** | Best Copy keep/remove suggestions. |
| `Action log` | **Recent activity** | Recovery and undo history. |
