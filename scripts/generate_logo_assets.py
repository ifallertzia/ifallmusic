#!/usr/bin/env python3
"""Generate every app-branding image from the app's logo.

`assets/branding/ifall_cartoon_logo.png` is the single source of truth — the
cartoon of the round guy lost in his headphones with the "I fall music"
wordmark (the file first uploaded as `I Fall Music Cartoon Logo.png`). It is a
wide lockup on white, so this script derives three shapes from it:

  * the **lockup** — the whole logo, trimmed to its ink, for the in-app logo
    (home header, welcome, About, update dialog);
  * the **tile** — the lockup centred on a white square, for every launcher /
    app-icon slot (Android, iOS, macOS, web, desktop, Play listing);
  * the **mark** — a square close-up of the face and headphones, for the few
    places that need a square picture (empty states, artwork fallback).

Run after replacing the source:

    python3 scripts/generate_logo_assets.py

Requires Pillow (python3 -m pip install Pillow).
"""

from __future__ import annotations

from pathlib import Path

from PIL import Image

ROOT = Path(__file__).resolve().parent.parent
SOURCE = ROOT / "assets/branding/ifall_cartoon_logo.png"
ANDROID_RES = ROOT / "android/app/src/main/res"

# The lockup is exported at exactly this size, and branding.dart's
# `logoAspect` is the same ratio, so the in-app widget never crops the logo.
LOCKUP_SIZE = (1080, 640)

# The tile keeps the lockup inside the circle a launcher may mask the icon
# with: at 84% of the side the wordmark's corners stay clear of the rim.
TILE_INK_FRACTION = 0.84
TILE_RADIUS_FRACTION = 0.22

# Square close-up of the face: left/right stop short of the "I" and the "f"
# that sit either side of the character in the source.
MARK_BOX = (529, 155, 926, 552)  # x0, y0, x1, y1 in source pixels

ANDROID_MIPMAP = {"mdpi": 48, "hdpi": 72, "xhdpi": 96,
                  "xxhdpi": 144, "xxxhdpi": 192}
IOS_ICONS = {
    "Icon-App-20x20@1x.png": 20, "Icon-App-20x20@2x.png": 40,
    "Icon-App-20x20@3x.png": 60, "Icon-App-29x29@1x.png": 29,
    "Icon-App-29x29@2x.png": 58, "Icon-App-29x29@3x.png": 87,
    "Icon-App-40x40@1x.png": 40, "Icon-App-40x40@2x.png": 80,
    "Icon-App-40x40@3x.png": 120, "Icon-App-60x60@2x.png": 120,
    "Icon-App-60x60@3x.png": 180, "Icon-App-76x76@1x.png": 76,
    "Icon-App-76x76@2x.png": 152, "Icon-App-83.5x83.5@2x.png": 167,
    "Icon-App-1024@1x.png": 1024, "Icon-App-1024x1024@1x.png": 1024,
}
MACOS_ICONS = {"app_icon_16.png": 16, "app_icon_32.png": 32,
               "app_icon_64.png": 64, "app_icon_128.png": 128,
               "app_icon_256.png": 256, "app_icon_512.png": 512,
               "app_icon_1024.png": 1024}
WEB_ICONS = {"Icon-192.png": 192, "Icon-512.png": 512,
             "Icon-maskable-192.png": 192, "Icon-maskable-512.png": 512}


def _ink_bbox(image: Image.Image) -> tuple[int, int, int, int]:
    """Bounding box of the drawn ink (anything that is not paper-white)."""
    width, height = image.size
    pixels = image.load()
    left, top, right, bottom = width, height, 0, 0
    for y in range(height):
        for x in range(width):
            r, g, b = pixels[x, y]
            if (r + g + b) / 3 >= 160:
                continue
            left = min(left, x)
            top = min(top, y)
            right = max(right, x + 1)
            bottom = max(bottom, y + 1)
    if right <= left or bottom <= top:
        raise SystemExit("No ink found in the logo source — is it blank?")
    return (left, top, right, bottom)


def _clean_paper(image: Image.Image) -> Image.Image:
    """Flatten the source's off-white, slightly noisy paper to pure white.

    The uploaded PNG carries JPEG-style ringing in its background (values of
    253-255). Left alone it shows up as a dirty tile on the pure-white splash
    and launcher surfaces, so every pixel that is already almost white becomes
    exactly white. The anti-aliased edge of the ink is untouched.
    """
    rgb = image.convert("RGB")
    pixels = rgb.load()
    width, height = rgb.size
    for y in range(height):
        for x in range(width):
            r, g, b = pixels[x, y]
            if min(r, g, b) >= 240:
                pixels[x, y] = (255, 255, 255)
    return rgb


def _lockup(clean: Image.Image) -> Image.Image:
    left, top, right, bottom = _ink_bbox(clean)
    pad = round(min(right - left, bottom - top) * 0.04)
    cropped = clean.crop((left - pad, top - pad, right + pad, bottom + pad))
    return cropped.resize(LOCKUP_SIZE, Image.Resampling.LANCZOS)


def _tile(lockup: Image.Image, side: int = 1024) -> Image.Image:
    tile = Image.new("RGB", (side, side), (255, 255, 255))
    width = round(side * TILE_INK_FRACTION)
    height = round(width * lockup.height / lockup.width)
    tile.paste(lockup.resize((width, height), Image.Resampling.LANCZOS),
               ((side - width) // 2, (side - height) // 2))
    return tile


def _rounded_tile(lockup: Image.Image, side: int) -> Image.Image:
    """The tile with rounded corners, on transparency (Android splash)."""
    tile = _tile(lockup, side).convert("RGBA")
    mask = Image.new("L", (side * 4, side * 4), 0)
    from PIL import ImageDraw
    ImageDraw.Draw(mask).rounded_rectangle(
        (0, 0, side * 4 - 1, side * 4 - 1),
        radius=round(side * 4 * TILE_RADIUS_FRACTION),
        fill=255,
    )
    tile.putalpha(mask.resize((side, side), Image.Resampling.LANCZOS))
    return tile


def _mark(clean: Image.Image, side: int = 1024) -> Image.Image:
    return clean.crop(MARK_BOX).resize((side, side), Image.Resampling.LANCZOS)


def save(image: Image.Image, path: Path, size: int) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    resized = image.resize((size, size), Image.Resampling.LANCZOS)
    if image.mode == "RGBA":
        resized = resized.convert("RGBA")
    else:
        # App icons must not carry alpha (the App Store rejects it), so the
        # square slots are always saved as opaque RGB.
        resized = resized.convert("RGB")
    resized.save(path, "PNG", optimize=True)
    print(path.relative_to(ROOT))


def main() -> None:
    if not SOURCE.is_file():
        raise SystemExit(f"Logo source not found: {SOURCE}")

    uploaded = Image.open(SOURCE)
    width, height = uploaded.size
    if width < 500 or height < 500:
        raise SystemExit(f"Logo source must be at least 500x500: {uploaded.size}")

    clean = _clean_paper(uploaded)
    lockup = _lockup(clean)
    tile = _tile(lockup)
    mark = _mark(clean)

    # In-app assets. `sidify_logo.png` is the whole logo; `sidify_mark.png` is
    # the square close-up. Both names are referenced throughout the Flutter UI
    # (see lib/config/branding.dart), so they stay as they are.
    lockup.save(ROOT / "assets/images/sidify_logo.png", "PNG", optimize=True)
    print("assets/images/sidify_logo.png")
    save(mark, ROOT / "assets/images/sidify_mark.png", 1024)

    for density, size in ANDROID_MIPMAP.items():
        save(tile, ANDROID_RES / f"mipmap-{density}/ic_launcher.png", size)
    # The splash draws this centred on black, so it keeps its own rounded
    # corners and lets the black window background show through them.
    _rounded_tile(lockup, 512).save(
        ANDROID_RES / "drawable/sidify_splash_logo.png", "PNG", optimize=True)
    print("android/app/src/main/res/drawable/sidify_splash_logo.png")

    ios = ROOT / "ios/Runner/Assets.xcassets/AppIcon.appiconset"
    for name, size in IOS_ICONS.items():
        target = ios / name
        if target.exists() or name.startswith("Icon-App-1024"):
            save(tile, target, size)
    launch_images = ROOT / "ios/Runner/Assets.xcassets/LaunchImage.imageset"
    for name in ("LaunchImage.png", "LaunchImage@2x.png", "LaunchImage@3x.png"):
        if (launch_images / name).exists():
            save(tile, launch_images / name, 512)

    macos = ROOT / "macos/Runner/Assets.xcassets/AppIcon.appiconset"
    for name, size in MACOS_ICONS.items():
        save(tile, macos / name, size)

    for name, size in WEB_ICONS.items():
        icon = tile
        if "maskable" in name:
            # A maskable icon needs a safe-zone margin inside its canvas.
            canvas = Image.new("RGB", tile.size, (255, 255, 255))
            inner = tile.resize((int(tile.width * 0.72), int(tile.height * 0.72)),
                                Image.Resampling.LANCZOS)
            canvas.paste(inner, ((tile.width - inner.width) // 2,
                                 (tile.height - inner.height) // 2))
            icon = canvas
        save(icon, ROOT / "web/icons" / name, size)
    save(tile, ROOT / "web/favicon.png", 64)
    save(tile, ROOT / "fastlane/metadata/android/en-US/images/icon.png", 512)

    # Keep the Play listing's feature artwork aligned with the launcher icon.
    feature_graphic = ROOT / "fastlane/metadata/android/en-US/images/featureGraphic.png"
    if feature_graphic.exists():
        graphic = Image.open(feature_graphic).convert("RGBA")
        if graphic.size == (1024, 500):
            small = tile.resize((280, 280), Image.Resampling.LANCZOS)
            graphic.alpha_composite(small.convert("RGBA"), (80, 110))
            graphic.save(feature_graphic, "PNG", optimize=True)
            print(feature_graphic.relative_to(ROOT))

    # Regenerate desktop icons from the same tile.
    windows_ico = ROOT / "windows/runner/resources/app_icon.ico"
    windows_ico.parent.mkdir(parents=True, exist_ok=True)
    ico_source = ROOT / ".cache/ifallmusic_app_icon.png"
    ico_source.parent.mkdir(parents=True, exist_ok=True)
    tile.resize((256, 256), Image.Resampling.LANCZOS).save(ico_source, "PNG")
    Image.open(ico_source).save(windows_ico, "ICO",
                                sizes=[(16, 16), (32, 32), (48, 48), (64, 64),
                                       (128, 128), (256, 256)])
    ico_source.unlink(missing_ok=True)
    print(windows_ico.relative_to(ROOT))
    save(tile, ROOT / "linux/runner/resources/app_icon.png", 256)


if __name__ == "__main__":
    main()
