#!/usr/bin/env python3
"""
Upgrades an 8x9 (1536x1872) V1 Hermes/Petdex pet spritesheet into an 8x11 (1536x2288)
V2 spritesheet by stitching a 16-direction mouse-gaze sprite grid into Rows 9 and 10.

Reading order of the 16 gaze cells (clockwise from North):
  Row 9  (0..7):  N, NNE, NE, ENE, E, ESE, SE, SSE
  Row 10 (8..15): S, SSW, SW, WSW, W, WNW, NW, NNW

Usage:
  python3 scripts/upgrade-pet-v2-gaze.py --input /path/to/lulu-16dir.png --pet lulu-capybara-2
"""

from __future__ import annotations

import argparse
import json
import math
import os
import shutil
import sys
from collections import deque
from pathlib import Path
from typing import Tuple

from PIL import Image

CELL_W = 192
CELL_H = 208
COLS = 8
V1_ROWS = 9
V2_ROWS = 11


def remove_solid_background_if_needed(cell: Image.Image, tolerance: float = 42.0) -> Image.Image:
    """If corners are opaque, gently flood-fill remove uniform background with soft edge feathering."""
    rgba = cell.convert("RGBA")
    w, h = rgba.size
    px = rgba.load()

    corners = [(0, 0), (w - 1, 0), (0, h - 1), (w - 1, h - 1)]
    opaque_corners = [px[x, y][:3] for (x, y) in corners if px[x, y][3] > 235]
    if len(opaque_corners) < 3:
        return rgba

    # Estimate uniform background color from median/mean of opaque corners
    bg_r = sum(c[0] for c in opaque_corners) / len(opaque_corners)
    bg_g = sum(c[1] for c in opaque_corners) / len(opaque_corners)
    bg_b = sum(c[2] for c in opaque_corners) / len(opaque_corners)

    def color_dist(rgb: Tuple[int, int, int]) -> float:
        return math.sqrt((rgb[0] - bg_r) ** 2 + (rgb[1] - bg_g) ** 2 + (rgb[2] - bg_b) ** 2)

    visited = bytearray(w * h)
    q: deque[Tuple[int, int]] = deque()
    for cx, cy in corners:
        if color_dist(px[cx, cy][:3]) <= tolerance:
            visited[cy * w + cx] = 1
            q.append((cx, cy))

    while q:
        x, y = q.popleft()
        r, g, b, _ = px[x, y]
        px[x, y] = (r, g, b, 0)
        for nx, ny in ((x - 1, y), (x + 1, y), (x, y - 1), (x, y + 1)):
            if 0 <= nx < w and 0 <= ny < h:
                idx = ny * w + nx
                if not visited[idx]:
                    d = color_dist(px[nx, ny][:3])
                    if d <= tolerance:
                        visited[idx] = 1
                        q.append((nx, ny))
                    elif d <= tolerance * 1.45:
                        # Soft anti-aliased edge feathering
                        nr, ng, nb, na = px[nx, ny]
                        alpha_factor = (d - tolerance) / (tolerance * 0.45)
                        px[nx, ny] = (nr, ng, nb, int(na * max(0.0, min(1.0, alpha_factor))))
                        visited[idx] = 1

    return rgba


def fit_to_reference_cell(cell: Image.Image, target_char_h: int, target_bottom_y: int) -> Image.Image:
    """Crops transparent margins and scales character to match Row 0 Frame 0 proportions and foot baseline."""
    cleaned = remove_solid_background_if_needed(cell)
    bbox = cleaned.getbbox()
    out = Image.new("RGBA", (CELL_W, CELL_H), (0, 0, 0, 0))
    if not bbox:
        return out

    cropped = cleaned.crop(bbox)
    cw, ch = cropped.size
    if cw <= 0 or ch <= 0:
        return out

    max_w = CELL_W - 12
    scale = min(target_char_h / float(ch), max_w / float(cw))
    new_w = max(1, int(round(cw * scale)))
    new_h = max(1, int(round(ch * scale)))
    resized = cropped.resize((new_w, new_h), Image.Resampling.LANCZOS)

    paste_x = (CELL_W - new_w) // 2
    paste_y = max(2, min(CELL_H - new_h, target_bottom_y - new_h))
    out.paste(resized, (paste_x, paste_y), resized)
    return out


def infer_grid(img: Image.Image, layout: str) -> Tuple[int, int]:
    if layout == "4x4":
        return (4, 4)
    if layout == "8x2":
        return (8, 2)
    ratio = img.width / max(1.0, float(img.height))
    return (8, 2) if ratio >= 2.0 else (4, 4)


def main() -> int:
    parser = argparse.ArgumentParser(description="Stitch 16-direction gaze sheet into a Petdex V2 pet.")
    parser.add_argument("--input", required=True, help="Path to generated 16-direction image (PNG/WebP/JPG)")
    parser.add_argument("--pet", default="lulu-capybara-2", help="Pet folder slug inside ~/.hermes/pets/")
    parser.add_argument("--layout", choices=["auto", "4x4", "8x2"], default="auto", help="Grid layout of input image")
    args = parser.parse_args()

    input_path = Path(args.input).expanduser().resolve()
    if not input_path.is_file():
        print(f"Error: input image not found: {input_path}", file=sys.stderr)
        return 1

    pet_dir = Path.home() / ".hermes" / "pets" / args.pet
    sprite_path = pet_dir / "spritesheet.webp"
    pet_json_path = pet_dir / "pet.json"
    if not sprite_path.is_file():
        print(f"Error: spritesheet not found: {sprite_path}", file=sys.stderr)
        return 1

    # Load existing spritesheet and extract Row 0 Frame 0 reference geometry
    base_sheet = Image.open(sprite_path).convert("RGBA")
    if base_sheet.width != COLS * CELL_W or base_sheet.height < V1_ROWS * CELL_H:
        print(f"Error: unexpected base spritesheet size {base_sheet.size} (expected width 1536, height >= 1872)", file=sys.stderr)
        return 1

    backup_path = pet_dir / "spritesheet.v1.bak.webp"
    if not backup_path.exists():
        shutil.copy2(sprite_path, backup_path)
        print(f"Backed up V1 spritesheet to {backup_path}")

    ref_cell = base_sheet.crop((0, 0, CELL_W, CELL_H))
    ref_bbox = ref_cell.getbbox()
    if ref_bbox:
        target_char_h = max(80, ref_bbox[3] - ref_bbox[1])
        target_bottom_y = min(CELL_H, ref_bbox[3])
    else:
        target_char_h = CELL_H - 12
        target_bottom_y = CELL_H - 4

    gaze_img = Image.open(input_path).convert("RGBA")
    grid_cols, grid_rows = infer_grid(gaze_img, args.layout)
    print(f"Using {grid_cols}x{grid_rows} layout on {gaze_img.size} -> fitting to h={target_char_h}px, footY={target_bottom_y}px")

    # Build V2 1536x2288 sheet preserving Rows 0..8 verbatim
    v2_sheet = Image.new("RGBA", (COLS * CELL_W, V2_ROWS * CELL_H), (0, 0, 0, 0))
    v2_sheet.paste(base_sheet.crop((0, 0, COLS * CELL_W, V1_ROWS * CELL_H)), (0, 0))

    src_cell_w = gaze_img.width / float(grid_cols)
    src_cell_h = gaze_img.height / float(grid_rows)

    for idx in range(16):
        sr = idx // grid_cols
        sc = idx % grid_cols
        crop_box = (
            int(round(sc * src_cell_w)),
            int(round(sr * src_cell_h)),
            int(round((sc + 1) * src_cell_w)),
            int(round((sr + 1) * src_cell_h)),
        )
        raw_cell = gaze_img.crop(crop_box)
        fitted = fit_to_reference_cell(raw_cell, target_char_h=target_char_h, target_bottom_y=target_bottom_y)

        dest_row = 9 + (idx // COLS)
        dest_col = idx % COLS
        v2_sheet.paste(fitted, (dest_col * CELL_W, dest_row * CELL_H), fitted)

    v2_sheet.save(sprite_path, "WEBP", lossless=True, method=6)
    print(f"Saved V2 spritesheet: {sprite_path} ({v2_sheet.size})")

    if pet_json_path.is_file():
        with pet_json_path.open("r", encoding="utf-8") as f:
            meta = json.load(f)
        meta["spriteVersionNumber"] = 2
        with pet_json_path.open("w", encoding="utf-8") as f:
            json.dump(meta, f, ensure_ascii=False, indent=2)
            f.write("\n")
        print(f"Updated {pet_json_path} -> spriteVersionNumber: 2")

    return 0


if __name__ == "__main__":
    raise SystemExit(main())
