#!/usr/bin/env python3
"""
Accurately crop the square pet tile on the left of each uploaded screenshot.
"""

from pathlib import Path
from PIL import Image

OUT_DIR = Path("/Users/qm/Desktop/AI日常/04-工具与资料/DeskPals/Resources/RefIcons")
OUT_DIR.mkdir(parents=True, exist_ok=True)

SOURCES = {
    "lulu-capybara": Path("/Users/qm/.gemini/antigravity/brain/a7533c44-0624-4504-a42b-8607b43fc21a/.user_uploaded/media_1796014954731_8207aecf.png"),
    "roubao": Path("/Users/qm/.gemini/antigravity/brain/a7533c44-0624-4504-a42b-8607b43fc21a/.user_uploaded/media_1796014967696_2f84ae09.png"),
    "zhizhi": Path("/Users/qm/.gemini/antigravity/brain/a7533c44-0624-4504-a42b-8607b43fc21a/.user_uploaded/media_1796014975306_74d6f705.png"),
    "cache-capy": Path("/Users/qm/.gemini/antigravity/brain/a7533c44-0624-4504-a42b-8607b43fc21a/.user_uploaded/media_1796014987199_c6328db0.png"),
}


def find_tile_box(img: Image.Image) -> tuple[int, int, int, int]:
    rgb = img.convert("RGB")
    w, h = rgb.size
    px = rgb.load()

    # Sample card/page background in the vertical gap between tile and text (around x=122..132, y=h//2)
    # Wait: for roubao, tile extends up to ~115, text starts ~140. Sample at x=125, y=h//2
    gap_c = px[min(w - 1, 126), h // 2]
    outer_c = px[5, 5]

    def is_tile_or_pet(x: int, y: int) -> bool:
        r, g, b = px[x, y]
        d_gap = abs(r - gap_c[0]) + abs(g - gap_c[1]) + abs(b - gap_c[2])
        d_out = abs(r - outer_c[0]) + abs(g - outer_c[1]) + abs(b - outer_c[2])
        # Tile bg is ~(215,210,200) or ~(224,220,213), while gap/outer are >= (231,230,226)
        return d_gap > 15 and d_out > 15

    # Find columns in 0..130 where at least 35% of rows belong to tile/pet
    cols = [x for x in range(0, min(130, w)) if sum(1 for y in range(0, h) if is_tile_or_pet(x, y)) > h * 0.35]
    x0, x1 = cols[0], cols[-1]

    # Find rows within [x0+4, x1-4] where at least 40% of columns belong to tile/pet
    rows = [
        y
        for y in range(0, h)
        if sum(1 for x in range(x0 + 3, max(x0 + 4, x1 - 3)) if is_tile_or_pet(x, y)) > max(1, (x1 - x0 - 6)) * 0.40
    ]
    y0, y1 = rows[0], rows[-1]
    return (x0 + 2, y0 + 2, x1 - 1, y1 - 1)


def main():
    for pet_id, src in SOURCES.items():
        img = Image.open(src).convert("RGBA")
        box = find_tile_box(img)
        cropped = img.crop(box)
        cw, ch = cropped.size
        side = max(cw, ch)
        bg = cropped.getpixel((2, 2))
        sq = Image.new("RGBA", (side, side), bg)
        sq.paste(cropped, ((side - cw) // 2, (side - ch) // 2))
        out = sq.resize((256, 256), Image.Resampling.LANCZOS)
        dest = OUT_DIR / f"{pet_id}.png"
        out.save(dest)
        print(f"{pet_id}: box={box}, cropped={cropped.size} -> {dest}")


if __name__ == "__main__":
    main()
