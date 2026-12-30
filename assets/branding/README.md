# Storium Branding Assets

Source vector artwork and PNG exports for the **Storium** Linux desktop application icon.

## Source Files

- `icon.svg` — Master vector (`1024×1024` artboard, GNOME app icon grid with ~10% padding, named layers). Used for `48×48` through `1024×1024` exports and scalable desktop icons.
- `icon-small.svg` — Simplified small-size vector with thicker slabs, wider gaps, and a crisp border. Used for `16×16`, `24×24`, and `32×32` exports.
- `icon-symbolic.svg` — Single-colour symbolic vector for the system tray and light/dark panels.
- `render_icons.py` — Script to regenerate all PNG exports and the `preview.png` comparison sheet.

## Colour Palette

- **Accent gradient (top slab):** Deep teal `#0F766E` → mid ocean `#1D5F8A` → indigo `#3730A3` (with subtle top-edge `#FFFFFF` highlight at 30% opacity)
- **Middle slab (quiet tint):** `#AEBFD1` → `#94A7BC` (`#899EB5` in `icon-small.svg`)
- **Bottom slab (quietest tint):** `#CED9E5` → `#BAC8D7` (`#B6C4D3` in `icon-small.svg`)
- **Tile base (neutral soft white):** `#FFFFFF` → `#ECF1F6` (border `#CBD5E1` at 75% opacity)
- **Symbolic:** `#E2E8F0` (with `1.0` / `0.72` / `0.48` slab opacities, or themed by the desktop environment)

## Export Sizes

Generated in `assets/branding/exports/`:
- Full colour (`icon-small.svg`): `16`, `24`, `32` px (`storium-<size>.png`)
- Full colour (`icon.svg`): `48`, `64`, `128`, `256`, `512`, `1024` px (`storium-<size>.png`)
- Symbolic (`icon-symbolic.svg`): `16`, `24`, `32`, `48` px (`storium-symbolic-<size>.png`)

## Regenerating PNGs

Requires Python 3 with `gi` (`GdkPixbuf` 2.0) and `cairo` (installed by default on Ubuntu desktop):

```bash
python3 assets/branding/render_icons.py
```
