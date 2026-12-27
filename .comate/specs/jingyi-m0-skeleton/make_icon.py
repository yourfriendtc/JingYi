"""Generate the M0 placeholder AppIcon (1024x1024 PNG) without third-party libraries.

Warm paper background + three rounded ink-green bars (subtitle lines).
Run from any directory: python make_icon.py
"""
from __future__ import annotations

import math
import struct
import zlib
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]
OUT = ROOT / "JingYi" / "Resources" / "Assets.xcassets" / "AppIcon.appiconset" / "AppIcon-1024.png"

WIDTH = HEIGHT = 1024
PAPER = (0xF6, 0xF2, 0xE9)
INK = (0x15, 0x23, 0x1D)
ACCENT = (0x3E, 0x7C, 0x66)

# (x0, y0, x1, y1, color) — exclusive x1, y1
BARS = [
    (156, 372, 868, 452, INK),
    (156, 476, 684, 556, INK),
    (156, 628, 780, 708, ACCENT),
]


def new_image() -> list[bytearray]:
    row = bytearray(PAPER * WIDTH)
    return [bytearray(row) for _ in range(HEIGHT)]


def fill_pill(rows: list[bytearray], x0: int, y0: int, x1: int, y1: int, color: tuple[int, int, int]) -> None:
    height = y1 - y0
    radius = height / 2.0
    for y in range(y0, y1):
        center_y = y - y0 + 0.5
        dy = abs(center_y - radius)
        inset = radius - math.sqrt(max(radius * radius - dy * dy, 0.0))
        start_x = int(round(x0 + inset))
        end_x = int(round(x1 - inset))
        if end_x <= start_x:
            continue
        rows[y][start_x * 3:end_x * 3] = bytes(color) * (end_x - start_x)


def write_png(path: Path, rows: list[bytearray]) -> None:
    raw = b"".join(b"\x00" + bytes(row) for row in rows)

    def chunk(tag: bytes, data: bytes) -> bytes:
        return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF)

    ihdr = struct.pack(">IIBBBBB", WIDTH, HEIGHT, 8, 2, 0, 0, 0)
    png = b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", ihdr) + chunk(b"IDAT", zlib.compress(raw, 9)) + chunk(b"IEND", b"")
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(png)


def main() -> None:
    rows = new_image()
    for bar in BARS:
        fill_pill(rows, *bar)
    write_png(OUT, rows)
    print(f"wrote {OUT} ({OUT.stat().st_size} bytes)")


if __name__ == "__main__":
    main()
