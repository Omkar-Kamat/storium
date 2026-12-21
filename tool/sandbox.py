#!/usr/bin/env python3
"""Developer tool for generating and resetting ~/StorageKeeperSandbox.

Creates realistic test media, documents, installers, and a messy Downloads
folder with timestamps spread across multiple years so Storium is never
manually tested against real user files.
"""

from __future__ import annotations

import argparse
from datetime import datetime, timezone
import hashlib
import math
import os
from pathlib import Path
import random
import shutil
import struct
import subprocess
import sys
import wave
import zipfile
import zlib

SANDBOX_DIR_NAME = 'StorageKeeperSandbox'
DEFAULT_SEED = 42

# Timestamp range: 2020-01-01 to 2026-12-19
START_TS = int(datetime(2020, 1, 1, tzinfo=timezone.utc).timestamp())
END_TS = int(datetime(2026, 12, 19, tzinfo=timezone.utc).timestamp())


def get_sandbox_root() -> Path:
    """Return the canonical sandbox path under the user's home directory."""
    return (Path.home() / SANDBOX_DIR_NAME).resolve()


def assert_safe_sandbox_path(path: Path) -> None:
    """Guard against accidental deletion outside ~/StorageKeeperSandbox."""
    expected = get_sandbox_root()
    if path.resolve() != expected:
        raise RuntimeError(
            f'Refusing to operate on {path}; expected exactly {expected}.',
        )


def random_timestamp(rng: random.Random, year: int | None = None) -> float:
    """Return a random UNIX timestamp across 2020-2026 or within a specific year."""
    if year is not None:
        y_start = int(datetime(year, 1, 1, tzinfo=timezone.utc).timestamp())
        y_end = int(datetime(year, 12, 31, 23, 59, 59, tzinfo=timezone.utc).timestamp())
        y_end = min(y_end, END_TS)
        return float(rng.randint(y_start, max(y_start, y_end)))
    return float(rng.randint(START_TS, END_TS))


def apply_timestamp(path: Path, timestamp: float) -> None:
    """Set access and modification times on a file."""
    os.utime(path, (timestamp, timestamp))


# ---------------------------------------------------------------------------
# Pure-Python image synthesis (PNG) + optional FFmpeg JPEG conversion
# ---------------------------------------------------------------------------


def _png_chunk(chunk_type: bytes, data: bytes) -> bytes:
    chunk = chunk_type + data
    crc = zlib.crc32(chunk) & 0xFFFFFFFF
    return struct.pack('>I', len(data)) + chunk + struct.pack('>I', crc)


def encode_png(width: int, height: int, rgb_bytes: bytes) -> bytes:
    """Encode an RGB24 buffer into a valid PNG byte stream."""
    stride = width * 3
    raw_rows = bytearray()
    for y in range(height):
        raw_rows.append(0)  # filter type 0 (None)
        start = y * stride
        raw_rows.extend(rgb_bytes[start : start + stride])

    ihdr = struct.pack('>IIBBBBB', width, height, 8, 2, 0, 0, 0)
    idat = zlib.compress(bytes(raw_rows), level=3)
    return (
        b'\x89PNG\r\n\x1a\n'
        + _png_chunk(b'IHDR', ihdr)
        + _png_chunk(b'IDAT', idat)
        + _png_chunk(b'IEND', b'')
    )


def render_pattern_rgb(width: int, height: int, rng: random.Random) -> bytearray:
    """Render a deterministic geometric + gradient RGB24 image quickly."""
    scale = 4 if width >= 320 else 2
    sw = max(1, width // scale)
    sh = max(1, height // scale)

    c1 = (rng.randint(20, 230), rng.randint(20, 230), rng.randint(20, 230))
    c2 = (rng.randint(20, 230), rng.randint(20, 230), rng.randint(20, 230))
    accent = (rng.randint(30, 250), rng.randint(30, 250), rng.randint(30, 250))

    cx = rng.uniform(0.2, 0.8) * sw
    cy = rng.uniform(0.2, 0.8) * sh
    radius_sq = (min(sw, sh) * rng.uniform(0.18, 0.38)) ** 2

    buf = bytearray(width * height * 3)
    row_stride = width * 3
    for sy in range(sh):
        ty = sy / max(1, sh - 1)
        dy_sq = (sy - cy) ** 2
        small_row = bytearray()
        for sx in range(sw):
            tx = sx / max(1, sw - 1)
            t = 0.5 * (tx + ty)
            r = int(c1[0] * (1 - t) + c2[0] * t)
            g = int(c1[1] * (1 - t) + c2[1] * t)
            b = int(c1[2] * (1 - t) + c2[2] * t)
            if (sx - cx) ** 2 + dy_sq < radius_sq:
                r = (r + accent[0]) // 2
                g = (g + accent[1]) // 2
                b = (b + accent[2]) // 2
            if (sx + sy) % 8 == 0:
                r = min(255, r + 45)
                g = min(255, g + 45)
                b = min(255, b + 45)
            small_row.extend(bytes((r, g, b)) * scale)

        while len(small_row) < row_stride:
            small_row.extend(small_row[-3:])
        row_bytes = bytes(small_row[:row_stride])
        base_y = sy * scale
        for dy in range(scale):
            if base_y + dy < height:
                off = (base_y + dy) * row_stride
                buf[off : off + row_stride] = row_bytes
    return buf


def downsample_rgb(
    src: bytearray,
    src_w: int,
    src_h: int,
    dst_w: int,
    dst_h: int,
) -> bytearray:
    """Fast nearest-neighbor downsample of an RGB24 buffer."""
    dst = bytearray(dst_w * dst_h * 3)
    src_mv = memoryview(src)
    for y in range(dst_h):
        sy = (y * src_h) // dst_h
        s_row = sy * src_w * 3
        d_row = y * dst_w * 3
        for x in range(dst_w):
            sx = (x * src_w) // dst_w
            s_idx = s_row + sx * 3
            d_idx = d_row + x * 3
            dst[d_idx : d_idx + 3] = src_mv[s_idx : s_idx + 3]
    return dst


def box_blur_rgb(src: bytearray, width: int, height: int, passes: int = 3) -> bytearray:
    """Produce a genuinely blurry image via heavy downscale + bilinear upscale."""
    del passes  # kept for signature clarity
    gw, gh = 16, 12
    grid = downsample_rgb(src, width, height, gw, gh)

    out = bytearray(width * height * 3)
    idx = 0
    for y in range(height):
        gy = (y * (gh - 1)) / max(1, height - 1)
        y0 = int(gy)
        y1 = min(gh - 1, y0 + 1)
        fy = gy - y0
        iy = 1.0 - fy
        for x in range(width):
            gx = (x * (gw - 1)) / max(1, width - 1)
            x0 = int(gx)
            x1 = min(gw - 1, x0 + 1)
            fx = gx - x0
            ix = 1.0 - fx

            p00 = (y0 * gw + x0) * 3
            p10 = (y0 * gw + x1) * 3
            p01 = (y1 * gw + x0) * 3
            p11 = (y1 * gw + x1) * 3

            w00 = ix * iy
            w10 = fx * iy
            w01 = ix * fy
            w11 = fx * fy

            out[idx] = int(grid[p00] * w00 + grid[p10] * w10 + grid[p01] * w01 + grid[p11] * w11)
            out[idx + 1] = int(
                grid[p00 + 1] * w00 + grid[p10 + 1] * w10 + grid[p01 + 1] * w01 + grid[p11 + 1] * w11,
            )
            out[idx + 2] = int(
                grid[p00 + 2] * w00 + grid[p10 + 2] * w10 + grid[p01 + 2] * w01 + grid[p11 + 2] * w11,
            )
            idx += 3
    return out


# ---------------------------------------------------------------------------
# Generators per category
# ---------------------------------------------------------------------------


def generate_images(root: Path, rng: random.Random) -> int:
    """Generate ~300 images: unique, exact duplicates, resized copies, and blurry."""
    pictures_dir = root / 'Pictures'
    years = [2020, 2021, 2022, 2023, 2024, 2025, 2026]
    subfolders = [pictures_dir / str(y) for y in years] + [
        pictures_dir / 'Screenshots',
        pictures_dir / 'CameraRoll',
    ]
    for folder in subfolders:
        folder.mkdir(parents=True, exist_ok=True)

    count = 0
    base_samples: list[tuple[Path, bytearray, int, int, int]] = []

    # 1. 180 unique sharp images (480x360)
    for i in range(180):
        year = years[i % len(years)]
        folder = pictures_dir / ('Screenshots' if i % 7 == 0 else str(year))
        w, h = (480, 360) if i % 3 != 0 else (640, 480)
        rgb = render_pattern_rgb(w, h, rng)
        png_data = encode_png(w, h, rgb)
        name = (
            f'Screenshot_{year}-{(i % 12) + 1:02d}-{(i % 28) + 1:02d}_{i:03d}.png'
            if i % 7 == 0
            else f'IMG_{year}{(i % 12) + 1:02d}{(i % 28) + 1:02d}_{1000 + i}.png'
        )
        out_path = folder / name
        out_path.write_bytes(png_data)
        apply_timestamp(out_path, random_timestamp(rng, year))
        count += 1
        if len(base_samples) < 40:
            base_samples.append((out_path, rgb, w, h, year))

    # 2. 40 exact byte-for-byte duplicates
    for i in range(40):
        src_path, _, _, _, year = base_samples[i % len(base_samples)]
        dest_folder = pictures_dir / 'CameraRoll' if i % 2 == 0 else pictures_dir / str(year)
        dup_path = dest_folder / f'{src_path.stem}_copy_{i:02d}{src_path.suffix}'
        shutil.copyfile(src_path, dup_path)
        apply_timestamp(dup_path, random_timestamp(rng, year))
        count += 1

    # 3. 40 resized copies
    for i in range(40):
        src_path, rgb, w, h, year = base_samples[i % len(base_samples)]
        rw, rh = w // 2, h // 2
        resized_rgb = downsample_rgb(rgb, w, h, rw, rh)
        resized_path = (
            pictures_dir / str(year) / f'{src_path.stem}_resized_{rw}x{rh}_{i:02d}.png'
        )
        resized_path.write_bytes(encode_png(rw, rh, resized_rgb))
        apply_timestamp(resized_path, random_timestamp(rng, year))
        count += 1

    # 4. 40 blurry images
    for i in range(40):
        year = years[i % len(years)]
        w, h = 320, 240
        sharp = render_pattern_rgb(w, h, rng)
        blurred = box_blur_rgb(sharp, w, h, passes=4)
        blur_path = pictures_dir / 'CameraRoll' / f'IMG_blurry_{year}_{i:03d}.png'
        blur_path.write_bytes(encode_png(w, h, blurred))
        apply_timestamp(blur_path, random_timestamp(rng, year))
        count += 1

    return count


def generate_videos(root: Path, rng: random.Random) -> int:
    """Generate 20 short sample videos using FFmpeg (or minimal stubs if missing)."""
    videos_dir = root / 'Videos'
    videos_dir.mkdir(parents=True, exist_ok=True)
    ffmpeg = shutil.which('ffmpeg')
    extensions = ['.mp4', '.mp4', '.mkv', '.webm']
    count = 0

    for i in range(20):
        year = 2020 + (i % 7)
        ext = extensions[i % len(extensions)]
        out_path = videos_dir / f'VID_{year}_{(i % 12) + 1:02d}_{i:02d}{ext}'
        if ffmpeg:
            cmd = [
                ffmpeg,
                '-y',
                '-loglevel',
                'error',
                '-f',
                'lavfi',
                '-i',
                f'testsrc=duration=1:size=320x240:rate=10',
                '-pix_fmt',
                'yuv420p',
                str(out_path),
            ]
            subprocess.run(cmd, check=True)
        else:
            out_path.write_bytes(b'\x00\x00\x00\x18ftypmp42' + os.urandom(2048))
        apply_timestamp(out_path, random_timestamp(rng, year))
        count += 1
    return count


def _write_wav(path: Path, freq_hz: float, duration_s: float = 1.0) -> None:
    sample_rate = 16000
    n_samples = int(sample_rate * duration_s)
    frames = bytearray()
    for n in range(n_samples):
        val = int(12000 * math.sin(2.0 * math.pi * freq_hz * n / sample_rate))
        frames.extend(struct.pack('<h', val))
    with wave.open(str(path), 'wb') as wf:
        wf.setnchannels(1)
        wf.setsampwidth(2)
        wf.setframerate(sample_rate)
        wf.writeframes(bytes(frames))


def generate_audio(root: Path, rng: random.Random) -> int:
    """Generate 30 short audio clips (.wav, .mp3, .ogg)."""
    audio_dir = root / 'Music'
    audio_dir.mkdir(parents=True, exist_ok=True)
    ffmpeg = shutil.which('ffmpeg')
    formats = ['.wav', '.mp3', '.ogg']
    count = 0

    for i in range(30):
        year = 2020 + (i % 7)
        ext = formats[i % len(formats)]
        freq = 220.0 + (i * 25.0)
        out_path = audio_dir / f'track_{i + 1:02d}_{year}{ext}'
        if ext == '.wav' or not ffmpeg:
            _write_wav(out_path, freq_hz=freq, duration_s=1.0)
        else:
            tmp_wav = audio_dir / f'_tmp_{i}.wav'
            _write_wav(tmp_wav, freq_hz=freq, duration_s=1.0)
            subprocess.run(
                [ffmpeg, '-y', '-loglevel', 'error', '-i', str(tmp_wav), str(out_path)],
                check=True,
            )
            tmp_wav.unlink()
        apply_timestamp(out_path, random_timestamp(rng, year))
        count += 1
    return count


def _build_minimal_pdf(title: str, body: str) -> bytes:
    """Construct a valid minimal single-page PDF-1.4 document."""
    safe_title = title.replace('(', '[').replace(')', ']')
    safe_body = body.replace('(', '[').replace(')', ']')
    stream_text = (
        f'BT /F1 14 Tf 50 750 Td ({safe_title}) Tj '
        f'0 -24 Td /F1 10 Tf ({safe_body}) Tj ET'
    ).encode('latin-1', errors='replace')

    objects = [
        b'1 0 obj << /Type /Catalog /Pages 2 0 R >> endobj\n',
        b'2 0 obj << /Type /Pages /Kids [3 0 R] /Count 1 >> endobj\n',
        (
            b'3 0 obj << /Type /Page /Parent 2 0 R '
            b'/MediaBox [0 0 612 792] /Contents 4 0 R '
            b'/Resources << /Font << /F1 5 0 R >> >> >> endobj\n'
        ),
        (
            f'4 0 obj << /Length {len(stream_text)} >>\nstream\n'.encode('ascii')
            + stream_text
            + b'\nendstream endobj\n'
        ),
        b'5 0 obj << /Type /Font /Subtype /Type1 /BaseFont /Helvetica >> endobj\n',
    ]

    pdf = bytearray(b'%PDF-1.4\n')
    offsets = [0]
    for obj in objects:
        offsets.append(len(pdf))
        pdf.extend(obj)
    xref_pos = len(pdf)
    pdf.extend(f'xref\n0 {len(offsets)}\n'.encode('ascii'))
    pdf.extend(b'0000000000 65535 f \n')
    for off in offsets[1:]:
        pdf.extend(f'{off:010d} 00000 n \n'.encode('ascii'))
    pdf.extend(
        (
            f'trailer << /Size {len(offsets)} /Root 1 0 R >>\n'
            f'startxref\n{xref_pos}\n%%EOF\n'
        ).encode('ascii'),
    )
    return bytes(pdf)


def generate_documents(root: Path, rng: random.Random) -> int:
    """Generate 100 documents and PDFs across subfolders."""
    docs_dir = root / 'Documents'
    subdirs = [docs_dir / 'Work', docs_dir / 'Tax', docs_dir / 'Notes', docs_dir / 'Archive']
    for sd in subdirs:
        sd.mkdir(parents=True, exist_ok=True)

    count = 0
    for i in range(100):
        year = 2020 + (i % 7)
        folder = subdirs[i % len(subdirs)]
        kind = i % 5
        if kind in (0, 1):
            path = folder / f'report_{year}_{i:03d}.pdf'
            path.write_bytes(
                _build_minimal_pdf(
                    f'Sandbox Report #{i + 1} ({year})',
                    f'Generated test document for Storage Keeper sandbox. ID={i:03d}',
                ),
            )
        elif kind == 2:
            path = folder / f'notes_{year}_{i:03d}.md'
            path.write_text(
                f'# Meeting Notes {year}-{i:03d}\n\n- Sample sandbox bullet\n- Item {i}\n',
                encoding='utf-8',
            )
        elif kind == 3:
            path = folder / f'budget_{year}_{i:03d}.csv'
            path.write_text(
                'date,category,amount\n'
                f'{year}-03-15,utilities,{rng.randint(40, 220)}.00\n'
                f'{year}-06-20,supplies,{rng.randint(15, 150)}.00\n',
                encoding='utf-8',
            )
        else:
            path = folder / f'readme_draft_{year}_{i:03d}.txt'
            path.write_text(
                f'Plain text sandbox document {i + 1} from {year}.\n',
                encoding='utf-8',
            )
        apply_timestamp(path, random_timestamp(rng, year))
        count += 1
    return count


def generate_installers(root: Path, rng: random.Random) -> int:
    """Generate realistic old installer stubs in Installers/."""
    inst_dir = root / 'Installers'
    inst_dir.mkdir(parents=True, exist_ok=True)

    installers = [
        ('code_1.74.2-1671533413_amd64.deb', 2022, 64 * 1024),
        ('slack-desktop-4.29.149-amd64.deb', 2022, 48 * 1024),
        ('discord-0.0.25.deb', 2023, 52 * 1024),
        ('google-chrome-stable_112.0_amd64.deb', 2023, 72 * 1024),
        ('balenaEtcher-1.18.4-x64.AppImage', 2023, 40 * 1024),
        ('Obsidian-1.3.5.AppImage', 2023, 36 * 1024),
        ('zoom_amd64.deb', 2021, 56 * 1024),
        ('ubuntu-20.04.6-desktop-amd64.iso', 2021, 128 * 1024),
        ('node-v18.16.0-linux-x64.tar.xz', 2023, 32 * 1024),
        ('postman-linux-x64-9.31.0.tar.gz', 2022, 44 * 1024),
    ]
    for name, year, size in installers:
        path = inst_dir / name
        header = f'STORIUM_SANDBOX_INSTALLER_STUB:{name}:{year}\n'.encode('ascii')
        payload = header + rng.randbytes(max(0, size - len(header)))
        path.write_bytes(payload)
        apply_timestamp(path, random_timestamp(rng, year))
    return len(installers)


def generate_messy_downloads(root: Path, rng: random.Random) -> int:
    """Generate a messy Downloads folder with random names, types, and multi-year dates."""
    dl_dir = root / 'Downloads'
    dl_dir.mkdir(parents=True, exist_ok=True)

    messy_names = [
        'final_final_v2 (1).pdf',
        'invoice_march_COPY.pdf',
        'IMG_20210814_194422.png',
        'Screenshot from 2022-05-03 11-22-09.png',
        'Untitled-1.txt',
        'notes (2).md',
        'backup_photos_2020.zip',
        'random_archive_old.zip',
        'setup_old_v1.2.deb',
        'zoom_installer_copy (1).deb',
        'voice_memo_01.wav',
        'meeting_recording_tmp.wav',
        'data_export_2021.csv',
        'config_backup.json',
        'temp_download_9912.tmp',
        'DSC_0442.png',
        'DSC_0442 (1).png',
        'resume_2022_draft.pdf',
        'tax_receipt_2020.pdf',
        'wallpaper_4k_blur.png',
    ]

    count = 0
    for i, name in enumerate(messy_names):
        year = rng.randint(2020, 2026)
        path = dl_dir / name
        if name.endswith('.pdf'):
            path.write_bytes(_build_minimal_pdf(name, f'Messy download {name}'))
        elif name.endswith('.png'):
            rgb = render_pattern_rgb(240, 180, rng)
            path.write_bytes(encode_png(240, 180, rgb))
        elif name.endswith('.wav'):
            _write_wav(path, freq_hz=330.0 + i * 10, duration_s=0.5)
        elif name.endswith('.zip'):
            with zipfile.ZipFile(path, 'w') as zf:
                zf.writestr('inside.txt', f'Dummy archive {name}\n')
        else:
            path.write_text(f'Sandbox messy download file: {name}\n', encoding='utf-8')
        apply_timestamp(path, random_timestamp(rng, year))
        count += 1

    # Add 25 extra randomly named files across random years
    prefixes = ['doc', 'img', 'tmp', 'export', 'scan', 'misc', 'file', 'clip']
    exts = ['.txt', '.pdf', '.png', '.csv', '.json', '.log']
    for i in range(25):
        year = rng.randint(2020, 2026)
        token = hashlib.md5(f'{i}-{rng.random()}'.encode('ascii')).hexdigest()[:6]
        ext = rng.choice(exts)
        name = f'{rng.choice(prefixes)}_{year}_{token}{ext}'
        path = dl_dir / name
        if ext == '.pdf':
            path.write_bytes(_build_minimal_pdf(name, f'Random PDF {token}'))
        elif ext == '.png':
            path.write_bytes(encode_png(160, 120, render_pattern_rgb(160, 120, rng)))
        else:
            path.write_text(f'Random messy file {name}\n', encoding='utf-8')
        apply_timestamp(path, random_timestamp(rng, year))
        count += 1

    return count


# ---------------------------------------------------------------------------
# CLI commands
# ---------------------------------------------------------------------------


def _write_blob(path: Path, size_bytes: int, rng: random.Random) -> None:
    """Write deterministic pseudo-random bytes to simulate build/dependency artifacts."""
    path.parent.mkdir(parents=True, exist_ok=True)
    chunk = bytes(rng.getrandbits(8) for _ in range(min(size_bytes, 4096)))
    with path.open('wb') as f:
        remaining = size_bytes
        while remaining > 0:
            to_write = chunk if remaining >= len(chunk) else chunk[:remaining]
            f.write(to_write)
            remaining -= len(to_write)


def _run_git_cmd(cwd: Path, args: list[str], commit_iso: str | None = None) -> None:
    env = os.environ.copy()
    env['GIT_TERMINAL_PROMPT'] = '0'
    if commit_iso is not None:
        env['GIT_AUTHOR_DATE'] = commit_iso
        env['GIT_COMMITTER_DATE'] = commit_iso
    subprocess.run(
        ['git', *args],
        cwd=str(cwd),
        env=env,
        check=True,
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
    )


def generate_developer_repos(root: Path, rng: random.Random) -> int:
    """Create ~15 fake Git repositories under ~/StorageKeeperSandbox/Developer."""
    dev_root = root / 'Developer'
    remotes_root = root / '.sandbox_remotes'
    dev_root.mkdir(parents=True, exist_ok=True)
    remotes_root.mkdir(parents=True, exist_ok=True)

    specs: list[dict[str, object]] = [
        {
            'rel': 'storium-flutter-app',
            'marker': ('pubspec.yaml', 'name: storium_flutter_app\n'),
            'regen': [('.dart_tool/package_config.json', 256_000), ('build/linux/app.bin', 1_200_000)],
            'age_days': 4,
            'dirty': True,
            'remote': True,
            'ahead': 2,
            'behind': 0,
        },
        {
            'rel': 'dart-cli-utils',
            'marker': ('pubspec.yaml', 'name: dart_cli_utils\n'),
            'regen': [('.dart_tool/cache.bin', 180_000)],
            'age_days': 185,
            'dirty': False,
            'remote': True,
            'ahead': 0,
            'behind': 0,
        },
        {
            'rel': 'web-dashboard',
            'marker': ('package.json', '{"name": "web-dashboard"}\n'),
            'regen': [('node_modules/pkg/index.js', 1_500_000), ('.next/cache.bin', 600_000), ('dist/bundle.js', 400_000)],
            'age_days': 12,
            'dirty': True,
            'remote': True,
            'ahead': 0,
            'behind': 2,
        },
        {
            'rel': 'api-gateway',
            'marker': ('package.json', '{"name": "api-gateway"}\n'),
            'regen': [('node_modules/express/index.js', 950_000)],
            'age_days': 25,
            'dirty': False,
            'remote': True,
            'ahead': 0,
            'behind': 0,
        },
        {
            'rel': 'monorepo-workspace',
            'marker': ('package.json', '{"name": "monorepo-workspace", "private": true}\n'),
            'regen': [('node_modules/turbo/bin.js', 850_000)],
            'age_days': 9,
            'dirty': False,
            'remote': True,
            'ahead': 1,
            'behind': 0,
        },
        {
            'rel': 'monorepo-workspace/packages/nested-rust-core',
            'marker': ('Cargo.toml', '[package]\nname = "nested-rust-core"\nversion = "0.1.0"\n'),
            'regen': [('target/debug/libcore.rlib', 1_400_000)],
            'age_days': 6,
            'dirty': True,
            'remote': True,
            'ahead': 0,
            'behind': 0,
        },
        {
            'rel': 'fast-indexer',
            'marker': ('Cargo.toml', '[package]\nname = "fast-indexer"\nversion = "0.2.0"\n'),
            'regen': [('target/release/indexer', 2_100_000)],
            'age_days': 240,
            'dirty': False,
            'remote': True,
            'ahead': 1,
            'behind': 0,
        },
        {
            'rel': 'metrics-collector',
            'marker': ('go.mod', 'module example.com/metrics-collector\ngo 1.22\n'),
            'regen': [('build/metrics-collector', 500_000)],
            'age_days': 18,
            'dirty': False,
            'remote': True,
            'ahead': 0,
            'behind': 1,
        },
        {
            'rel': 'auth-proxy',
            'marker': ('go.mod', 'module example.com/auth-proxy\ngo 1.21\n'),
            'regen': [],
            'age_days': 125,
            'dirty': False,
            'remote': True,
            'ahead': 0,
            'behind': 0,
        },
        {
            'rel': 'billing-service',
            'marker': ('build.gradle.kts', 'plugins { java }\n'),
            'regen': [('.gradle/caches/modules.bin', 900_000), ('build/libs/billing.jar', 700_000)],
            'age_days': 3,
            'dirty': True,
            'remote': True,
            'ahead': 0,
            'behind': 0,
        },
        {
            'rel': 'legacy-spring-app',
            'marker': ('pom.xml', '<project><modelVersion>4.0.0</modelVersion></project>\n'),
            'regen': [('target/spring-app.jar', 1_100_000)],
            'age_days': 410,
            'dirty': False,
            'remote': False,
            'ahead': 0,
            'behind': 0,
        },
        {
            'rel': 'ml-pipeline',
            'marker': ('pyproject.toml', '[project]\nname = "ml-pipeline"\n'),
            'regen': [('.venv/lib/site.bin', 1_300_000), ('__pycache__/train.pyc', 45_000), ('.pytest_cache/v/cache', 30_000)],
            'age_days': 7,
            'dirty': True,
            'remote': True,
            'ahead': 3,
            'behind': 0,
        },
        {
            'rel': 'data-scraper',
            'marker': ('requirements.txt', 'requests==2.32.0\n'),
            'regen': [('venv/lib/pkg.bin', 650_000), ('__pycache__/scraper.pyc', 25_000)],
            'age_days': 155,
            'dirty': False,
            'remote': True,
            'ahead': 0,
            'behind': 0,
        },
        {
            'rel': 'dotfiles',
            'marker': ('README.md', '# Dotfiles\n'),
            'regen': [],
            'age_days': 40,
            'dirty': False,
            'remote': True,
            'ahead': 0,
            'behind': 0,
        },
        {
            'rel': 'dotfiles/notes-archive',
            'marker': ('notes.md', '# Archived Notes\n'),
            'regen': [],
            'age_days': 310,
            'dirty': False,
            'remote': False,
            'ahead': 0,
            'behind': 0,
        },
    ]

    anchor_ts = END_TS
    for idx, spec in enumerate(specs):
        rel = str(spec['rel'])
        repo_dir = dev_root / rel
        repo_dir.mkdir(parents=True, exist_ok=True)
        _run_git_cmd(repo_dir, ['init', '-b', 'main'])
        _run_git_cmd(repo_dir, ['config', 'user.name', 'Sandbox Dev'])
        _run_git_cmd(repo_dir, ['config', 'user.email', 'dev@sandbox.local'])

        marker_name, marker_content = spec['marker']  # type: ignore[misc]
        (repo_dir / str(marker_name)).write_text(str(marker_content), encoding='utf-8')
        (repo_dir / 'src.txt').write_text(f'Initial source for {rel}\n', encoding='utf-8')
        (repo_dir / '.gitignore').write_text(
            'node_modules/\nbuild/\n.dart_tool/\ntarget/\n.venv/\nvenv/\n__pycache__/\n.gradle/\ndist/\n.next/\n.pytest_cache/\n',
            encoding='utf-8',
        )

        age_days = int(spec['age_days'])  # type: ignore[arg-type]
        commit_dt = datetime.fromtimestamp(anchor_ts - age_days * 86400, tz=timezone.utc)
        commit_iso = commit_dt.strftime('%Y-%m-%dT%H:%M:%SZ')

        _run_git_cmd(repo_dir, ['add', '.'])
        _run_git_cmd(repo_dir, ['commit', '-m', 'Initial commit'], commit_iso=commit_iso)

        if bool(spec['remote']):
            bare_dir = remotes_root / f'{idx:02d}-{repo_dir.name}.git'
            subprocess.run(
                ['git', 'init', '--bare', '-b', 'main', str(bare_dir)],
                check=True,
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
            )
            _run_git_cmd(repo_dir, ['remote', 'add', 'origin', str(bare_dir)])
            _run_git_cmd(repo_dir, ['push', '-u', 'origin', 'main'])

            ahead = int(spec['ahead'])  # type: ignore[arg-type]
            behind = int(spec['behind'])  # type: ignore[arg-type]
            if behind > 0:
                clone_tmp = remotes_root / f'_tmp_clone_{idx}'
                subprocess.run(
                    ['git', 'clone', str(bare_dir), str(clone_tmp)],
                    check=True,
                    stdout=subprocess.DEVNULL,
                    stderr=subprocess.DEVNULL,
                )
                _run_git_cmd(clone_tmp, ['config', 'user.name', 'Remote Peer'])
                _run_git_cmd(clone_tmp, ['config', 'user.email', 'peer@sandbox.local'])
                for b in range(behind):
                    (clone_tmp / f'remote_{b}.txt').write_text(f'remote {b}\n', encoding='utf-8')
                    _run_git_cmd(clone_tmp, ['add', '.'])
                    _run_git_cmd(clone_tmp, ['commit', '-m', f'Remote commit {b}'], commit_iso=commit_iso)
                _run_git_cmd(clone_tmp, ['push', 'origin', 'main'])
                shutil.rmtree(clone_tmp)
                _run_git_cmd(repo_dir, ['fetch', 'origin'])

            for a in range(ahead):
                (repo_dir / f'local_{a}.txt').write_text(f'local {a}\n', encoding='utf-8')
                _run_git_cmd(repo_dir, ['add', '.'])
                _run_git_cmd(repo_dir, ['commit', '-m', f'Local commit {a}'], commit_iso=commit_iso)

        if bool(spec['dirty']):
            (repo_dir / 'UNCOMMITTED_WORK.txt').write_text('wip changes\n', encoding='utf-8')

        for regen_rel, regen_bytes in spec['regen']:  # type: ignore[attr-defined]
            _write_blob(repo_dir / str(regen_rel), int(regen_bytes), rng)

    return len(specs)


def cmd_generate(seed: int, force: bool) -> int:
    root = get_sandbox_root()
    assert_safe_sandbox_path(root)

    if root.exists():
        if not force:
            print(
                f'Sandbox already exists at {root}. '
                'Run "reset" or pass "--force" to recreate it.',
                file=sys.stderr,
            )
            return 1
        shutil.rmtree(root)

    root.mkdir(parents=True, exist_ok=True)
    rng = random.Random(seed)

    img_count = generate_images(root, rng)
    vid_count = generate_videos(root, rng)
    aud_count = generate_audio(root, rng)
    doc_count = generate_documents(root, rng)
    inst_count = generate_installers(root, rng)
    dl_count = generate_messy_downloads(root, rng)
    repo_count = generate_developer_repos(root, rng)

    total = img_count + vid_count + aud_count + doc_count + inst_count + dl_count
    print(f'Generated sandbox at {root} (seed={seed}):')
    print(f'  Pictures:   {img_count} files')
    print(f'  Videos:     {vid_count} files')
    print(f'  Music:      {aud_count} files')
    print(f'  Documents:  {doc_count} files')
    print(f'  Installers: {inst_count} files')
    print(f'  Downloads:  {dl_count} files')
    print(f'  Developer:  {repo_count} git repositories')
    print(f'  Total:      {total} media/doc files + {repo_count} repos')
    return 0


def cmd_reset(seed: int) -> int:
    return cmd_generate(seed=seed, force=True)


def cmd_status() -> int:
    root = get_sandbox_root()
    if not root.exists():
        print(f'Sandbox does not exist at {root}.')
        return 1

    total_files = 0
    total_bytes = 0
    years: set[int] = set()
    for p in root.rglob('*'):
        if p.is_file():
            st = p.stat()
            total_files += 1
            total_bytes += st.st_size
            years.add(datetime.fromtimestamp(st.st_mtime, tz=timezone.utc).year)

    print(f'Sandbox path: {root}')
    print(f'Total files:  {total_files}')
    print(f'Total size:   {total_bytes / (1024 * 1024):.2f} MiB')
    print(f'Years range:  {sorted(years)}')
    return 0


def main() -> int:
    parser = argparse.ArgumentParser(
        description='Generate or reset ~/StorageKeeperSandbox for safe manual testing.',
    )
    sub = parser.add_subparsers(dest='command', required=True)

    p_gen = sub.add_parser('generate', help='Create ~/StorageKeeperSandbox.')
    p_gen.add_argument('--seed', type=int, default=DEFAULT_SEED)
    p_gen.add_argument('--force', action='store_true')

    p_reset = sub.add_parser('reset', help='Delete and regenerate ~/StorageKeeperSandbox.')
    p_reset.add_argument('--seed', type=int, default=DEFAULT_SEED)

    sub.add_parser('status', help='Show file count, size, and year spread.')

    args = parser.parse_args()
    if args.command == 'generate':
        return cmd_generate(seed=args.seed, force=args.force)
    if args.command == 'reset':
        return cmd_reset(seed=args.seed)
    if args.command == 'status':
        return cmd_status()
    return 1


if __name__ == '__main__':
    raise SystemExit(main())
