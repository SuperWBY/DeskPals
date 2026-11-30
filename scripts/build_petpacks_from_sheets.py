#!/usr/bin/env python3
"""
Slice the 4 high-res transparent 4x2 sprite sheets generated via ChatCut
into standardized 256x256 .petpack bundles with 14 animated states each,
and generate docs/pet-preview.png for visual verification & README.
"""

from __future__ import annotations

import json
import math
import shutil
from pathlib import Path
from typing import Dict, List, Tuple
from PIL import Image, ImageDraw, ImageFont

ROOT = Path(__file__).resolve().parent.parent
RAW_DIR = ROOT / "Resources" / "RawSheets"
PETPACKS_DIR = ROOT / "Resources" / "PetPacks"
DOCS_PREVIEW_PATH = ROOT / "docs" / "pet-preview.png"

FRAME_SIZE = 256
BOTTOM_PAD = 12

# The 8 base poses generated in the 4x2 grid (row-major left-to-right, top-to-bottom)
GRID_STATES = [
    "idle", "hover", "coding", "drag",
    "happy", "remind", "sleep", "poke",
]

# Full 14-state spec: (state_name, base_pose, frames, fps, loop, motion_kind)
STATE_SPECS: List[Tuple[str, str, int, float, bool, str]] = [
    ("idle", "idle", 4, 5.0, True, "breathe"),
    ("hover", "hover", 4, 7.0, True, "wave"),
    ("walk", "idle", 4, 8.0, True, "walk"),
    ("coding", "coding", 4, 5.0, True, "type"),
    ("writing", "coding", 4, 5.0, True, "type"),
    ("browser", "hover", 4, 5.0, True, "breathe"),
    ("media", "sleep", 4, 4.0, True, "sway"),
    ("sit_edge", "idle", 4, 4.5, True, "sit_edge"),
    ("peek_side", "idle", 4, 5.5, True, "peek_side"),
    ("drag", "drag", 4, 8.0, True, "dangle"),
    ("happy", "happy", 4, 9.0, False, "bounce"),
    ("remind", "remind", 4, 7.5, True, "nudge"),
    ("sleep", "sleep", 4, 3.0, True, "sleep"),
    ("poke", "poke", 4, 9.5, False, "squash"),
]

PETS_META = [
    {
        "id": "lulu-capybara",
        "name": "噜噜",
        "renderMode": "smooth",
        "defaultScale": 0.44,
        "description": "头顶小橘子、穿橙色短裤的软萌水豚：戴圆框眼镜敲电脑、抛接橘子庆祝、举橙旗提醒。",
    },
    {
        "id": "roubao",
        "name": "肉包",
        "renderMode": "smooth",
        "defaultScale": 0.44,
        "description": "背有深棕斑块的翠绿大眼圆猫饼：温柔踩奶、拎起变搞笑长条猫、麻薯 Q 弹反应。",
    },
    {
        "id": "zhizhi",
        "name": "ZhiZhi",
        "renderMode": "smooth",
        "defaultScale": 0.44,
        "description": "琥珀金眼奶牛猫：招牌萌系歪头、招财挥手、戴青色耳机写代码、拎后颈变飞机耳。",
    },
    {
        "id": "cache-capy",
        "name": "Cache Capy",
        "renderMode": "pixelated",
        "defaultScale": 0.44,
        "description": "背着米色邮差包的像素水豚：从包里掏卷轴和绿码终端、紧抱小包、挥火漆急件提醒。",
    },
]


def find_split_valley(proj: List[int], nominal: int, search_radius: int) -> int:
    lo = max(0, nominal - search_radius)
    hi = min(len(proj) - 1, nominal + search_radius)
    best_idx = nominal
    best_val = proj[nominal]
    for i in range(lo, hi + 1):
        if proj[i] < best_val:
            best_val = proj[i]
            best_idx = i
    return best_idx


def slice_4x2_sheet(sheet: Image.Image) -> Dict[str, Image.Image]:
    w, h = sheet.size
    alpha = sheet.getchannel("A")
    px = alpha.load()

    col_sum = [sum(1 for y in range(h) if px[x, y] > 18) for x in range(w)]
    row_sum = [sum(1 for x in range(w) if px[x, y] > 18) for y in range(h)]

    x_splits = [0]
    for k in (1, 2, 3):
        x_splits.append(find_split_valley(col_sum, int(w * k / 4), 70))
    x_splits.append(w)

    y_split = find_split_valley(row_sum, h // 2, 70)
    y_splits = [0, y_split, h]

    poses: Dict[str, Image.Image] = {}
    idx = 0
    for r in range(2):
        for c in range(4):
            cell = sheet.crop((x_splits[c], y_splits[r], x_splits[c + 1], y_splits[r + 1]))
            # Clean very faint alpha dust (<16) and trim bounding box
            rgba = cell.convert("RGBA")
            data = rgba.getdata()
            cleaned = [
                (R, G, B, 0) if A < 18 else (R, G, B, A)
                for (R, G, B, A) in data
            ]
            rgba.putdata(cleaned)
            bbox = rgba.getbbox()
            if bbox:
                rgba = rgba.crop(bbox)
            poses[GRID_STATES[idx]] = rgba
            idx += 1
    return poses


def normalize_pose(pose: Image.Image, target_box: int, resample: Image.Resampling) -> Image.Image:
    pw, ph = pose.size
    if pw == 0 or ph == 0:
        return Image.new("RGBA", (FRAME_SIZE, FRAME_SIZE), (0, 0, 0, 0))
    scale = min(target_box / pw, target_box / ph)
    nw = max(1, round(pw * scale))
    nh = max(1, round(ph * scale))
    resized = pose.resize((nw, nh), resample)
    canvas = Image.new("RGBA", (FRAME_SIZE, FRAME_SIZE), (0, 0, 0, 0))
    ox = (FRAME_SIZE - nw) // 2
    oy = FRAME_SIZE - BOTTOM_PAD - nh
    canvas.paste(resized, (ox, max(4, oy)), resized)
    return canvas


def animate_frame(base: Image.Image, frame_idx: int, motion: str, resample: Image.Resampling) -> Image.Image:
    phase = frame_idx * (math.pi / 2.0)  # 0, pi/2, pi, 3pi/2
    canvas = Image.new("RGBA", (FRAME_SIZE, FRAME_SIZE), (0, 0, 0, 0))

    if motion == "peek_side":
        # Shift toward right edge and crop slightly so pet peeks from screen edge
        peek_dx = int(round(68 + 6 * math.sin(phase)))
        canvas.paste(base, (peek_dx, 0), base)
        return canvas

    if motion == "sit_edge":
        dy = int(round(10 + 2 * math.sin(phase)))
        canvas.paste(base, (0, dy), base)
        return canvas

    # Subtle scale / rotation / translation per frame while keeping crisp quality
    sx, sy = 1.0, 1.0
    dx, dy = 0.0, 0.0
    angle = 0.0

    if motion == "breathe":
        sy = 1.0 + 0.022 * math.sin(phase)
        sx = 1.0 - 0.012 * math.sin(phase)
    elif motion == "wave":
        angle = 2.6 * math.sin(phase)
        dy = -3.0 * abs(math.sin(phase))
    elif motion == "walk":
        dx = 5.0 * math.sin(phase)
        dy = -6.0 * abs(math.cos(phase))
        angle = 2.0 * math.sin(phase)
    elif motion == "type":
        dy = -2.0 * abs(math.sin(phase * 2))
        sx = 1.0 + 0.015 * math.sin(phase)
    elif motion == "sway":
        angle = 2.5 * math.sin(phase)
    elif motion == "dangle":
        angle = 5.0 * math.sin(phase)
        dy = 3.0 * math.sin(phase * 2)
    elif motion == "bounce":
        dy = -14.0 * max(0.0, math.sin(phase))
        sy = 1.04 if dy < -2 else 0.96
        sx = 1.0 / sy
    elif motion == "nudge":
        angle = 3.5 * math.sin(phase)
        dy = -4.0 * abs(math.sin(phase))
    elif motion == "sleep":
        sy = 1.0 + 0.03 * math.sin(phase)
        sx = 1.0 + 0.015 * math.sin(phase)
    elif motion == "squash":
        sy = 1.0 - 0.08 * math.sin(phase)
        sx = 1.0 + 0.07 * math.sin(phase)
        dx = 4.0 * math.cos(phase)

    nw = max(1, round(FRAME_SIZE * sx))
    nh = max(1, round(FRAME_SIZE * sy))
    scaled = base.resize((nw, nh), resample)
    if abs(angle) > 0.1:
        scaled = scaled.rotate(angle, resample=Image.Resampling.BICUBIC, expand=False)

    px = round((FRAME_SIZE - nw) / 2.0 + dx)
    py = round((FRAME_SIZE - nh) - BOTTOM_PAD + BOTTOM_PAD + dy)
    canvas.paste(scaled, (px, py), scaled)
    return canvas


def main():
    if PETPACKS_DIR.exists():
        shutil.rmtree(PETPACKS_DIR)
    PETPACKS_DIR.mkdir(parents=True, exist_ok=True)
    DOCS_PREVIEW_PATH.parent.mkdir(parents=True, exist_ok=True)

    # Preview image: 4 rows x 8 columns (all 8 signature poses)
    cell_w, cell_h = 148, 152
    margin_left = 176
    header_h = 46
    preview_sheet = Image.new(
        "RGBA",
        (margin_left + cell_w * len(GRID_STATES) + 20, header_h + cell_h * len(PETS_META) + 20),
        (247, 245, 240, 255),
    )
    draw = ImageDraw.Draw(preview_sheet)
    font = ImageFont.load_default()

    for c_idx, st in enumerate(GRID_STATES):
        draw.text((margin_left + c_idx * cell_w + 48, 16), st.upper(), fill=(60, 56, 50, 255), font=font)

    for r_idx, pet in enumerate(PETS_META):
        pet_id = pet["id"]
        raw_path = RAW_DIR / f"{pet_id}-sheet.png"
        if not raw_path.exists():
            raise FileNotFoundError(f"Missing raw sheet: {raw_path}")

        sheet = Image.open(raw_path).convert("RGBA")
        poses = slice_4x2_sheet(sheet)

        resample = (
            Image.Resampling.NEAREST
            if pet["renderMode"] == "pixelated"
            else Image.Resampling.LANCZOS
        )

        # Normalize base poses cleanly to 256x256
        norm_poses: Dict[str, Image.Image] = {}
        for name, raw_pose in poses.items():
            target_box = 224 if name != "drag" else 234
            norm_poses[name] = normalize_pose(raw_pose, target_box=target_box, resample=resample)

        pack_dir = PETPACKS_DIR / f"{pet_id}.petpack"
        sprites_dir = pack_dir / "sprites"
        sprites_dir.mkdir(parents=True, exist_ok=True)

        # Preview icon = idle pose
        norm_poses["idle"].save(pack_dir / "preview.png")

        states_manifest: Dict[str, Dict] = {}
        for state_name, base_name, frame_count, fps, loop, motion in STATE_SPECS:
            base_img = norm_poses[base_name]
            strip = Image.new("RGBA", (FRAME_SIZE * frame_count, FRAME_SIZE), (0, 0, 0, 0))
            for f in range(frame_count):
                fr = animate_frame(base_img, f, motion, resample=resample)
                strip.paste(fr, (f * FRAME_SIZE, 0))
            strip.save(sprites_dir / f"{state_name}.png")
            states_manifest[state_name] = {
                "sheet": f"sprites/{state_name}.png",
                "frames": frame_count,
                "fps": fps,
                "loop": loop,
            }

        manifest = {
            "schemaVersion": 1,
            "id": pet_id,
            "name": pet["name"],
            "author": "DeskPals",
            "version": "1.0.0",
            "description": pet["description"],
            "renderMode": pet["renderMode"],
            "frameSize": {"width": FRAME_SIZE, "height": FRAME_SIZE},
            "defaultScale": pet["defaultScale"],
            "anchor": {
                "bottomOffset": 4,
                "headBadgeOffset": {"x": 0, "y": -6},
                "bubbleOriginOffset": {"x": 0, "y": -10},
            },
            "states": states_manifest,
        }
        (pack_dir / "manifest.json").write_text(
            json.dumps(manifest, ensure_ascii=False, indent=2) + "\n", encoding="utf-8"
        )

        # Render into docs/pet-preview.png
        ry = header_h + r_idx * cell_h
        draw.rounded_rectangle(
            [16, ry + 8, margin_left - 14, ry + cell_h - 8],
            radius=10,
            fill=(234, 230, 223, 255),
            outline=(216, 211, 200, 255),
        )
        draw.text((28, ry + 62), pet_id, fill=(44, 43, 40, 255), font=font)
        for c_idx, st in enumerate(GRID_STATES):
            rx = margin_left + c_idx * cell_w + 8
            draw.rounded_rectangle(
                [rx, ry + 8, rx + 132, ry + 140],
                radius=10,
                fill=(255, 255, 255, 255),
                outline=(216, 211, 200, 255),
            )
            thumb = norm_poses[st].resize((120, 120), resample)
            preview_sheet.paste(thumb, (rx + 6, ry + 14), thumb)

    preview_sheet.save(DOCS_PREVIEW_PATH)
    print(f"Built 4 high-detail petpacks in {PETPACKS_DIR}")
    print(f"Saved preview sheet to {DOCS_PREVIEW_PATH}")


if __name__ == "__main__":
    main()
