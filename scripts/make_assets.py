"""Make the app icons and launch images from assets/icon-1024.png.

Usage: python scripts/make_assets.py
Needs Pillow (PIL).
"""
from pathlib import Path
from PIL import Image, ImageDraw

ROOT = Path(__file__).resolve().parent.parent
SRC = ROOT / "assets" / "icon-1024.png"
OUT = ROOT / "OpenShelf" / "Resources"

ICONS = {
    "Icon-29.png": 29,
    "Icon-29@2x.png": 58,
    "Icon-29@3x.png": 87,
    "Icon-40.png": 40,
    "Icon-40@2x.png": 80,
    "Icon-40@3x.png": 120,
    "Icon-60.png": 60,
    "Icon-60@2x.png": 120,
    "Icon-60@3x.png": 180,
    "Icon-76.png": 76,
    "Icon-76@2x.png": 152,
}

# name: (pixel width, pixel height) - file name is the UILaunchImageName + scale suffix.
LAUNCH = {
    "Launch-320x480.png": (320, 480),
    "Launch-320x568@2x.png": (640, 1136),
    "Launch-375x667@2x.png": (750, 1334),
    "Launch-414x736@3x.png": (1242, 2208),
    "Launch-375x812@3x.png": (1125, 2436),
    "Launch-414x896@3x.png": (1242, 2688),
    # iPad (iPad Air 9.7", iPad Pro 12.9"), portrait and landscape, 2x.
    "Launch-768x1024@2x.png": (1536, 2048),
    "Launch-1024x768@2x.png": (2048, 1536),
    "Launch-1024x1366@2x.png": (2048, 2732),
    "Launch-1366x1024@2x.png": (2732, 2048),
}

NAVY = (28, 56, 84, 255)


def main():
    OUT.mkdir(parents=True, exist_ok=True)
    icon = Image.open(SRC).convert("RGB")
    # The generated icon has white corners. Fill them with navy so the icon
    # is a full square (iOS applies its own rounded mask) and the launch
    # images have no white border.
    for corner in [(0, 0), (icon.width - 1, 0), (0, icon.height - 1), (icon.width - 1, icon.height - 1)]:
        ImageDraw.floodfill(icon, corner, NAVY[:3], thresh=45)
    icon = icon.convert("RGBA")
    for name, size in ICONS.items():
        img = icon.resize((size, size), Image.LANCZOS)
        img.save(OUT / name)
        print("icon", name, size)

    for name, size in LAUNCH.items():
        img = Image.new("RGBA", size, NAVY)
        mark = icon.resize((min(size) // 4, min(size) // 4), Image.LANCZOS)
        img.alpha_composite(mark, ((size[0] - mark.width) // 2, (size[1] - mark.height) // 2))
        img.convert("RGB").save(OUT / name)
        print("launch", name, size)


if __name__ == "__main__":
    main()
