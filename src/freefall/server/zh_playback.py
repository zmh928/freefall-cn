"""Read-only hint for NetEase's red pause button on an already captured frame.

This cannot identify the player or song, grant a click, or prove a task done.
Only used when the foreground player's own menu is available but may be stale.
"""

from __future__ import annotations

import re
from io import BytesIO

from PIL import Image, ImageChops

from ..types import Frame

# A horizontal scan through the disc crosses red, two white bars separated by
# red, then red. Verify the rest of the glyph and both skip controls below.
_STRIPE = re.compile(rb"(?<!\xff)\xff{5,32}\x00{1,10}\xff{1,14}\x00{1,10}\xff{5,32}(?!\xff)")


def _button(red, light, x, y, size):
    def at(image, dx, dy):
        return image[round(x + dx * size), round(y + dy * size)]

    # The pause symbol has two parallel white strokes, not a play triangle.
    for dy in (-0.14, 0, 0.14):
        if any(at(light, dx, dy) < 175 for dx in (-0.104, 0.104)):
            return False
        if not all(at(red, dx, dy) for dx in (-0.31, 0, 0.31)):
            return False
    for side in (-1, 1):
        if not at(red, 0, 0.38 * side) or at(red, 0, 0.58 * side):
            return False
        if any(at(red, dx, 0.42 * side) for dx in (-0.42, 0.42)):
            return False
        # Previous/next are contrasting glyphs on the same horizontal strip.
        # A pause glyph alone (e.g. cover art or another window) isn't enough.
        cx = side * 1.27
        bg = at(light, cx, 0.35)
        if not any(abs(at(light, cx + step * 0.04, 0) - bg) > 65 for step in range(-3, 4)):
            return False
    return True


def pause_visible(frame: Frame) -> bool:
    try:
        with Image.open(BytesIO(frame.jpeg), formats=["JPEG"]) as source:
            if source.size != (frame.width, frame.height) or max(source.size) > 4096:
                return False
            band = source.crop((0, source.height // 3, source.width, source.height)).convert("RGB")
        r, g, _ = band.split()
        mask = ImageChops.subtract(r, g).point(lambda v: 255 if v > 75 else 0)
        pixels, light = mask.load(), g.load()
        rows = mask.tobytes()
        for y in range(band.height - 1, -1, -1):
            for m in _STRIPE.finditer(rows[y * band.width : (y + 1) * band.width]):
                size = m.end() - m.start()
                x = (m.start() + m.end() - 1) / 2
                if not (18 <= size <= 88 and 1.6 * size <= x < band.width - 1.6 * size):
                    continue
                if size * 0.62 <= y < band.height - size * 0.62 and _button(pixels, light, x, y, size):
                    return True
    except (ValueError, OSError, IndexError, Image.DecompressionBombError):
        pass  # missing or unreadable pixels are not a pause or play verdict
    return False
