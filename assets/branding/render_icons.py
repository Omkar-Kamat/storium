#!/usr/bin/env python3
"""Render Storium branding PNG exports and preview sheet from SVG masters."""

from __future__ import annotations

import os
import gi

gi.require_version("GdkPixbuf", "2.0")
from gi.repository import GdkPixbuf  # noqa: E402
import cairo  # noqa: E402


BRANDING_DIR = os.path.dirname(os.path.abspath(__file__))
EXPORTS_DIR = os.path.join(BRANDING_DIR, "exports")

ALL_SIZES = (16, 24, 32, 48, 64, 128, 256, 512, 1024)
SMALL_SIZES = {16, 24, 32}
SYMBOLIC_SIZES = (16, 24, 32, 48)


def render_svg_to_png(svg_path: str, png_path: str, size: int) -> None:
    os.makedirs(os.path.dirname(png_path), exist_ok=True)
    pixbuf = GdkPixbuf.Pixbuf.new_from_file_at_size(svg_path, size, size)
    pixbuf.savev(png_path, "png", [], [])


def _draw_text(
    ctx: cairo.Context,
    text: str,
    x: float,
    y: float,
    size: float = 13.0,
    color: tuple[float, float, float] = (0.1, 0.12, 0.16),
    bold: bool = False,
) -> None:
    ctx.save()
    ctx.select_font_face(
        "Ubuntu",
        cairo.FONT_SLANT_NORMAL,
        cairo.FONT_WEIGHT_BOLD if bold else cairo.FONT_WEIGHT_NORMAL,
    )
    ctx.set_font_size(size)
    ctx.set_source_rgb(*color)
    ctx.move_to(x, y)
    ctx.show_text(text)
    ctx.restore()


def _draw_rounded_rect(
    ctx: cairo.Context, x: float, y: float, w: float, h: float, r: float
) -> None:
    ctx.new_sub_path()
    ctx.arc(x + w - r, y + r, r, -1.5707963, 0)
    ctx.arc(x + w - r, y + h - r, r, 0, 1.5707963)
    ctx.arc(x + r, y + h - r, r, 1.5707963, 3.1415926)
    ctx.arc(x + r, y + r, r, 3.1415926, 4.7123889)
    ctx.close_path()


def _load_png_surface(path: str) -> cairo.ImageSurface | None:
    if not os.path.exists(path):
        return None
    return cairo.ImageSurface.create_from_png(path)


def _draw_scaled_surface(
    ctx: cairo.Context, src: cairo.ImageSurface, x: float, y: float, target_size: int
) -> None:
    ctx.save()
    ctx.translate(x, y)
    sx = target_size / src.get_width()
    sy = target_size / src.get_height()
    ctx.scale(sx, sy)
    ctx.set_source_surface(src, 0, 0)
    ctx.paint()
    ctx.restore()


def build_preview_sheet(out_path: str) -> None:
    width, height = 1440, 1080
    surface = cairo.ImageSurface(cairo.FORMAT_ARGB32, width, height)
    ctx = cairo.Context(surface)

    # Overall neutral canvas
    ctx.set_source_rgb(0.95, 0.96, 0.98)
    ctx.paint()

    _draw_text(ctx, "Storium — Application Icon Preview Sheet", 48, 52, 24, (0.06, 0.09, 0.16), bold=True)
    _draw_text(
        ctx,
        "Master (1024px) • Simplified Small (16–32px) • Symbolic Tray • Light & Dark Surfaces • Ubuntu Comparison",
        48,
        78,
        14,
        (0.35, 0.42, 0.52),
    )

    # --- Panel 1: Light Background ---
    _draw_rounded_rect(ctx, 48, 104, 1344, 340, 16)
    ctx.set_source_rgb(0.98, 0.99, 1.0)
    ctx.fill_preserve()
    ctx.set_source_rgb(0.85, 0.88, 0.92)
    ctx.set_line_width(1.5)
    ctx.stroke()
    _draw_text(ctx, "LIGHT BACKGROUND (GNOME / Ubuntu Light)", 72, 136, 13, (0.28, 0.34, 0.44), bold=True)

    # --- Panel 2: Dark Background ---
    _draw_rounded_rect(ctx, 48, 464, 1344, 340, 16)
    ctx.set_source_rgb(0.11, 0.13, 0.17)
    ctx.fill()
    _draw_text(ctx, "DARK BACKGROUND (Ubuntu Dock / Dark Panel)", 72, 496, 13, (0.72, 0.78, 0.86), bold=True)

    display_sizes = [256, 128, 64, 48, 32, 24, 16]
    x_cursor = 76
    for sz in display_sizes:
        png_path = os.path.join(EXPORTS_DIR, f"storium-{sz}.png")
        icon_surf = _load_png_surface(png_path)
        if icon_surf is not None:
            # Light row
            y_light = 160 + (256 - sz) // 2
            ctx.set_source_surface(icon_surf, x_cursor, y_light)
            ctx.paint()
            _draw_text(ctx, f"{sz}px", x_cursor + max(0, sz // 2 - 14), 430, 12, (0.35, 0.42, 0.52))

            # Dark row
            y_dark = 520 + (256 - sz) // 2
            ctx.set_source_surface(icon_surf, x_cursor, y_dark)
            ctx.paint()
            _draw_text(ctx, f"{sz}px", x_cursor + max(0, sz // 2 - 14), 790, 12, (0.68, 0.74, 0.82))

        x_cursor += sz + 44

    # Symbolic tray preview on light & dark
    sym_x = 1110
    _draw_text(ctx, "Symbolic (Tray)", sym_x, 164, 13, (0.28, 0.34, 0.44), bold=True)
    _draw_text(ctx, "Symbolic (Dark Panel)", sym_x, 524, 13, (0.72, 0.78, 0.86), bold=True)

    # Dark symbolic on light bar
    sym_48 = _load_png_surface(os.path.join(EXPORTS_DIR, "storium-symbolic-48.png"))
    sym_24 = _load_png_surface(os.path.join(EXPORTS_DIR, "storium-symbolic-24.png"))
    sym_16 = _load_png_surface(os.path.join(EXPORTS_DIR, "storium-symbolic-16.png"))

    # On dark panel (light symbolic)
    for idx, (s, lbl) in enumerate([(sym_48, "48px"), (sym_24, "24px"), (sym_16, "16px")]):
        px = sym_x + idx * 72
        ctx.set_source_surface(s, px, 560 + (48 - s.get_height()) // 2)
        ctx.paint()
        _draw_text(ctx, lbl, px, 630, 11, (0.68, 0.74, 0.82))

    # On light panel (tinted dark slate via mask)
    for idx, (s, lbl) in enumerate([(sym_48, "48px"), (sym_24, "24px"), (sym_16, "16px")]):
        px = sym_x + idx * 72
        ctx.save()
        ctx.set_source_rgb(0.18, 0.22, 0.29)
        ctx.mask_surface(s, px, 200 + (48 - s.get_height()) // 2)
        ctx.restore()
        _draw_text(ctx, lbl, px, 270, 11, (0.35, 0.42, 0.52))

    # Note about 512 and 1024 exports
    _draw_text(
        ctx,
        "512×512 & 1024×1024 exports in assets/branding/exports/",
        sym_x - 36,
        398,
        11,
        (0.40, 0.47, 0.56),
    )

    # --- Panel 3: Ubuntu App Grid Comparison ---
    _draw_rounded_rect(ctx, 48, 824, 1344, 216, 16)
    ctx.set_source_rgb(0.15, 0.17, 0.22)
    ctx.fill()
    _draw_text(
        ctx,
        "UBUNTU APP GRID COMPARISON (96px & 48px next to standard Yaru / GNOME icons)",
        72,
        856,
        13,
        (0.75, 0.80, 0.88),
        bold=True,
    )

    compare_items = [
        ("Storium", os.path.join(EXPORTS_DIR, "storium-128.png")),
        ("Files (Nautilus)", "/usr/share/icons/Yaru/256x256/apps/org.gnome.Nautilus.png"),
        ("Settings", "/usr/share/icons/Yaru/256x256/apps/org.gnome.Settings.png"),
        ("Terminal", "/usr/share/icons/Yaru/256x256/apps/org.gnome.Terminal.png"),
    ]

    cx = 100
    for label, path in compare_items:
        surf = _load_png_surface(path)
        if surf is not None:
            _draw_scaled_surface(ctx, surf, cx, 882, 96)
            _draw_scaled_surface(ctx, surf, cx + 116, 906, 48)
        _draw_text(ctx, label, cx + 12, 1008, 13, (0.86, 0.90, 0.95), bold=(label == "Storium"))
        cx += 310

    surface.write_to_png(out_path)


def main() -> None:
    master_svg = os.path.join(BRANDING_DIR, "icon.svg")
    small_svg = os.path.join(BRANDING_DIR, "icon-small.svg")
    symbolic_svg = os.path.join(BRANDING_DIR, "icon-symbolic.svg")

    for size in ALL_SIZES:
        src = small_svg if size in SMALL_SIZES else master_svg
        out = os.path.join(EXPORTS_DIR, f"storium-{size}.png")
        render_svg_to_png(src, out, size)
        print(f"Exported {out}")

    for size in SYMBOLIC_SIZES:
        out = os.path.join(EXPORTS_DIR, f"storium-symbolic-{size}.png")
        render_svg_to_png(symbolic_svg, out, size)
        print(f"Exported {out}")

    preview_path = os.path.join(BRANDING_DIR, "preview.png")
    build_preview_sheet(preview_path)
    print(f"Generated preview sheet: {preview_path}")


if __name__ == "__main__":
    main()
