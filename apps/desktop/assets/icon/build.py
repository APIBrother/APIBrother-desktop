"""Build ../icon.icns and ../icon.ico from art-512.png.
art-512.png is the dark-scheme logo-icon.svg rendered to 512x512 (stretched to fill):
  rsvg-convert -w 512 -h 512 logo-icon.svg -o art-512.png
(logo-icon.svg committed in this dir; sha256 matches platform origin/dev dist/press/logo-icon.svg;
 white outer/#121215 inner/white detail)

ICNS: full-bleed art on Apple macOS icon grid (body = 824/1024, centred, soft drop shadow).
ICO:  Windows exe/Start/taskbar/Explorer icon — every entry PNG-compressed (Vista+), full-bleed
      source (no macOS grid/shadow), ~47 KB.
Run: uv run --with pillow --with numpy --with scipy python build.py"""
import os, shutil, struct, subprocess, tempfile
import numpy as np
from PIL import Image
from scipy import ndimage as ndi

HERE = os.path.dirname(os.path.abspath(__file__))
ART = Image.open(os.path.join(HERE, "art-512.png")).convert("RGBA")
BODY = 824 / 1024


def render(s):
    """macOS ICNS/1024 render: logo on macOS grid with shadow."""
    body = round(s * BODY)
    art = ART.resize((body, body), Image.LANCZOS)
    out = Image.new("RGBA", (s, s), (0, 0, 0, 0))
    off = (s - body) // 2
    a = np.zeros((s, s))
    a[off:off + body, off:off + body] = np.asarray(art)[..., 3] / 255
    sh = ndi.gaussian_filter(ndi.shift(a, (12 * s / 1024, 0), order=1), 12 * s / 1024) * 0.35
    out.putalpha(Image.fromarray((sh * 255 + 0.5).astype(np.uint8)))
    out.alpha_composite(art, (off, off))
    return out


def render_ico(s):
    """Windows ICO render: full-bleed logo, no grid/shadow."""
    return ART.resize((s, s), Image.LANCZOS)


# ICNS
slots = {"16x16": 16, "16x16@2x": 32, "32x32": 32, "32x32@2x": 64, "128x128": 128, "128x128@2x": 256,
         "256x256": 256, "256x256@2x": 512, "512x512": 512, "512x512@2x": 1024}
iconutil = shutil.which("iconutil")
if iconutil:
    with tempfile.TemporaryDirectory() as t:
        d = os.path.join(t, "icon.iconset")
        os.mkdir(d)
        for name, s in slots.items():
            render(s).save(os.path.join(d, f"icon_{name}.png"))
        subprocess.run([iconutil, "-c", "icns", d, "-o", os.path.join(HERE, "..", "icon.icns")], check=True)
else:
    print("iconutil not found (macOS only): icon.icns not rewritten, icon-1024.png is what CI builds it from")

# ICO: every entry PNG-compressed, full-bleed
from io import BytesIO

entries = []
for size in (256, 128, 96, 64, 48, 40, 32, 24, 20, 16):
    buf = BytesIO()
    render_ico(size).save(buf, "PNG", compress_level=9)
    entries.append((size, buf.getvalue()))

# Write ICO
ico_path = os.path.join(HERE, "..", "icon.ico")
with open(ico_path, "wb") as f:
    f.write(struct.pack("<HHH", 0, 1, len(entries)))  # reserved, type=1(icon), count
    offset = 6 + len(entries) * 16
    dir_entries = b""
    for size, payload in entries:
        w = size if size < 256 else 0
        h = size if size < 256 else 0
        dir_entries += struct.pack("<BBBBHHII", w, h, 0, 0, 1, 32, len(payload), offset)
        offset += len(payload)
    f.write(dir_entries)
    for _, payload in entries:
        f.write(payload)

render(1024).save(os.path.join(HERE, "icon-1024.png"))
