#!/usr/bin/env python3
"""Frames the raw App Store screenshots (tool/appstore/raw/<lang>/*.png,
from tool/appstore_test.dart) with a caption: 1290x2796 PNG, iPhone 6.9".
Output: branding/app-store/screenshots/<lang>/N_name.png"""
from pathlib import Path
from PIL import Image, ImageDraw, ImageFilter, ImageFont

ROOT = Path(__file__).resolve().parent.parent
W, H = 1290, 2796
SUN, INK, CREAM = (252, 197, 40), (78, 45, 23), (255, 247, 228)
CAPTIONS = {
    "id": {
        "1_lost": "Anabul hilang?\nUmumkan ke sekitar",
        "2_live": "Bagikan lokasi live\nsaat mencari",
        "3_services": "Layanan hewan\nterverifikasi",
        "4_communities": "Gabung komunitas\npecinta hewan",
        "5_feed": "Bagikan momen\nanabulmu",
        "6_profile": "Profil untuk\nsetiap anabul",
    },
    "en": {
        "1_lost": "Lost pet? Alert\npet owners nearby",
        "2_live": "Share your live\nlocation while searching",
        "3_services": "Verified pet\nservices nearby",
        "4_communities": "Join pet lover\ncommunities",
        "5_feed": "Share your pet's\nbest moments",
        "6_profile": "A profile for\nevery pet",
    },
}

font = ImageFont.truetype(str(ROOT / "assets/fonts/Fredoka-700.ttf"), 108)

for lang, caps in CAPTIONS.items():
    out = ROOT / "branding/app-store/screenshots" / lang
    out.mkdir(parents=True, exist_ok=True)
    for name, text in caps.items():
        shot = Image.open(ROOT / f"tool/appstore/raw/{lang}/{name}.png").convert("RGB")
        sw = 1030
        sh = round(shot.height * sw / shot.width)
        shot = shot.resize((sw, sh), Image.LANCZOS)
        canvas = Image.new("RGB", (W, H), SUN)
        d = ImageDraw.Draw(canvas)
        d.multiline_text((W // 2, 270), text, font=font, fill=INK, anchor="mm",
                         align="center", spacing=18)
        x, y = (W - sw) // 2, 500
        radius = 64
        shadow = Image.new("L", (W, H), 0)
        ImageDraw.Draw(shadow).rounded_rectangle((x, y + 18, x + sw, y + sh + 18), radius, fill=110)
        shadow = shadow.filter(ImageFilter.GaussianBlur(28))
        canvas.paste(Image.new("RGB", (W, H), INK), (0, 0), shadow)
        border = 14
        d.rounded_rectangle((x - border, y - border, x + sw + border, y + sh + border),
                            radius + border, fill=INK)
        mask = Image.new("L", (sw, sh), 0)
        ImageDraw.Draw(mask).rounded_rectangle((0, 0, sw - 1, sh - 1), radius, fill=255)
        canvas.paste(shot, (x, y), mask)
        canvas.save(out / f"{name}.png")
        print("wrote", out / f"{name}.png")
