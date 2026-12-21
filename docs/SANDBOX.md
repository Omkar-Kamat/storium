# Testing Sandbox (`~/StorageKeeperSandbox`)

Storium includes a deterministic developer tool ([`tool/sandbox.py`](../tool/sandbox.py)) that generates a safe, realistic test directory at `~/StorageKeeperSandbox` so manual testing never touches real personal files.

> [!IMPORTANT]
> **All manual testing must use `~/StorageKeeperSandbox` only.** Never point development builds or manual tests at `~/Pictures`, `~/Documents`, `~/Downloads`, `~/Videos`, or `~/Music`.

## One-Step Reset

Reset (or create) the sandbox in a single command:

```bash
./tool/reset_sandbox.sh
```

Or invoke the Python CLI directly:

```bash
python3 tool/sandbox.py reset
```

### Other Commands

- **Generate only if missing:** `python3 tool/sandbox.py generate`
- **Force recreate with a custom seed:** `python3 tool/sandbox.py reset --seed 123`
- **Inspect current sandbox stats:** `python3 tool/sandbox.py status`

## What Gets Generated

All file modification timestamps (`mtime` / `atime`) are spread across multiple years (**2020–2026**).

| Folder | Contents | Notes |
| --- | --- | --- |
| `Pictures/` | ~300 PNG images | Organized into year folders (`2020`–`2026`), `Screenshots/`, and `CameraRoll/`. Includes ~180 unique sharp images, ~40 exact byte-for-byte duplicates, ~40 downsampled resized copies, and ~40 heavily blurred images. |
| `Videos/` | 20 short sample videos | 1-second `.mp4`, `.mkv`, and `.webm` clips generated with FFmpeg. |
| `Music/` | 30 short audio clips | 1-second `.wav`, `.mp3`, and `.ogg` tone clips. |
| `Documents/` | 100 documents & PDFs | Valid single-page `.pdf` files plus `.md`, `.csv`, and `.txt` files across `Work/`, `Tax/`, `Notes/`, and `Archive/`. |
| `Installers/` | 10 old installer stubs | Realistic `.deb`, `.AppImage`, `.iso`, `.tar.gz`, and `.tar.xz` files with older timestamps. |
| `Downloads/` | ~45 messy files | Mixed random names, duplicate-style names (`final_final_v2 (1).pdf`, `DSC_0442 (1).png`), `.zip` archives, `.tmp` files, and multi-year dates. |

## Safety Guard

`tool/sandbox.py` explicitly verifies that the target path resolves to `~/StorageKeeperSandbox` (`assert_safe_sandbox_path`) before deleting or writing any files.
