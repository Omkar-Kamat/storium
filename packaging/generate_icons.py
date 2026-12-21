#!/usr/bin/env python3
"""Generate anti-aliased PNG app icons for Storium from vector geometry."""

from __future__ import annotations

import math
import os
import struct
import zlib


def _write_png(path: str, width: int, height: int, rgba: bytes) -> None:
    def chunk(tag: bytes, data: bytes) -> bytes:
        crc = zlib.crc32(tag + data) & 0xFFFFFFFF
        return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", crc)

    raw_rows = bytearray()
    stride = width * 4
    for y in range(height):
        raw_rows.append(0)
        raw_rows.extend(rgba[y * stride : (y + 1) * stride])

    ihdr = struct.pack(">IIBBBBB", width, height, 8, 6, 0, 0, 0)
    idat = zlib.compress(bytes(raw_rows), 9)
    png = b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", ihdr) + chunk(b"IDAT", idat) + chunk(b"IEND", b"")
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "wb") as f:
        f.write(png)


def _in_rounded_rect(x: float, y: float, rx: float, ry: float, rw: float, rh: float, r: float) -> bool:
    if x < rx or x > rx + rw or y < ry or y > ry + rh:
        return False
    cx = min(max(x, rx + r), rx + rw - r)
    cy = min(max(y, ry + r), ry + rh - r)
    dx = x - cx
    dy = y - cy
    return (dx * dx + dy * dy) <= r * r


def _in_circle(x: float, y: float, cx: float, cy: float, r: float) -> bool:
    dx = x - cx
    dy = y - cy
    return (dx * dx + dy * dy) <= r * r


def _sample(nx: float, ny: float) -> tuple[int, int, int, int]:
    """Sample normalized [0..512] coordinates."""
    if not _in_rounded_rect(nx, ny, 32, 32, 448, 448, 96):
        return (0, 0, 0, 0)

    # Background gradient #2B6CB0 -> #1A365D
    t = max(0.0, min(1.0, ((nx - 32) + (ny - 32)) / (2.0 * 448.0)))
    r = int(0x2B + (0x1A - 0x2B) * t)
    g = int(0x6C + (0x36 - 0x6C) * t)
    b = int(0xB0 + (0x5D - 0xB0) * t)
    a = 255

    # Subtle inner border
    in_outer = _in_rounded_rect(nx, ny, 42, 42, 428, 428, 88)
    in_inner = _in_rounded_rect(nx, ny, 46, 46, 420, 420, 84)
    if in_outer and not in_inner:
        r = int(r * 0.86 + 255 * 0.14)
        g = int(g * 0.86 + 255 * 0.14)
        b = int(b * 0.86 + 255 * 0.14)

    # Chassis #F7FAFC
    if _in_rounded_rect(nx, ny, 116, 136, 280, 240, 28):
        r, g, b = 0xF7, 0xFA, 0xFC

        # Top compartment #E2E8F0
        if _in_rounded_rect(nx, ny, 140, 160, 232, 68, 14):
            r, g, b = 0xE2, 0xE8, 0xF0
            if _in_rounded_rect(nx, ny, 156, 182, 128, 24, 12):
                gt = max(0.0, min(1.0, (ny - 182) / 24.0))
                r = int(0x63 + (0x31 - 0x63) * gt)
                g = int(0xB3 + (0x82 - 0xB3) * gt)
                b = int(0xED + (0xCE - 0xED) * gt)
            elif _in_circle(nx, ny, 342, 194, 12):
                r, g, b = 0x38, 0xA1, 0x69

        # Bottom compartment #E2E8F0
        elif _in_rounded_rect(nx, ny, 140, 248, 232, 68, 14):
            r, g, b = 0xE2, 0xE8, 0xF0
            if _in_rounded_rect(nx, ny, 156, 270, 96, 24, 12):
                r, g, b = 0x2B, 0x6C, 0xB0
            elif _in_circle(nx, ny, 342, 282, 12):
                r, g, b = 0x42, 0x99, 0xE1

        # Base indicator bar #CBD5E0
        elif _in_rounded_rect(nx, ny, 176, 336, 160, 16, 8):
            r, g, b = 0xCB, 0xD5, 0xE0

    return (r, g, b, a)


def render_icon(size: int, out_path: str) -> None:
    ss = 4 if size <= 128 else 2
    buf = bytearray(size * size * 4)
    scale = 512.0 / size
    inv_ss2 = 1.0 / (ss * ss)
    offsets = [(i + 0.5) / ss for i in range(ss)]

    for y in range(size):
        for x in range(size):
            sr = sg = sb = sa = 0.0
            for oy in offsets:
                ny = (y + oy) * scale
                for ox in offsets:
                    nx = (x + ox) * scale
                    pr, pg, pb, pa = _sample(nx, ny)
                    alpha = pa / 255.0
                    sr += pr * alpha
                    sg += pg * alpha
                    sb += pb * alpha
                    sa += pa
            a_avg = sa * inv_ss2
            idx = (y * size + x) * 4
            if a_avg > 0.5:
                a_norm = a_avg / 255.0
                buf[idx] = min(255, int(round((sr * inv_ss2) / a_norm)))
                buf[idx + 1] = min(255, int(round((sg * inv_ss2) / a_norm)))
                buf[idx + 2] = min(255, int(round((sb * inv_ss2) / a_norm)))
                buf[idx + 3] = min(255, int(round(a_avg)))
            else:
                buf[idx] = buf[idx + 1] = buf[idx + 2] = buf[idx + 3] = 0

    _write_png(out_path, size, size, bytes(buf))


def main() -> None:
    root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    for size in (48, 64, 128, 256, 512):
        out = os.path.join(root, "linux", "packaging", "icons", f"{size}x{size}", "storage_keeper.png")
        render_icon(size, out)
        print(f"Generated {out}")


if __name__ == "__main__":
    main()
