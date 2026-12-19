---
description: Write a new entry in docs/HANDOFF.md and name the next prompt.
---

# Handoff Workflow (`/handoff`)

Record the current milestone in `docs/HANDOFF.md` before finishing a task.

1. **Inspect Current State:**
   - Read `docs/HANDOFF.md` to find the latest entry number and format.
   - Check `git status` and recent commits (`git log -n 5 --oneline`) to ensure the summary is accurate.

2. **Append New Entry:**
   - Increment the entry number (`## Entry <N> — YYYY-MM-DD`).
   - Add `- **Status:**` summarizing what was built, verified, and committed (with exact file paths, commands run, and commit message if applicable).
   - Add `- **Next:**` explicitly naming the next prompt or milestone (e.g., `Prompt 7 (agent roles).`).

3. **Verify:**
   - Ensure markdown formatting matches existing entries in `docs/HANDOFF.md`.
   - Stage and commit `docs/HANDOFF.md` if not already included in the task commit.
