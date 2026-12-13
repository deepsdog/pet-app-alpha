# Generates all Kumpaw icon/splash/logo exports from the brand pack.
# Usage: python3 tool/brand_assets.py branding/source/brand-2026-12 .
# (needs Pillow; the pack folder must hold foto-profil-A-ikon-K.png, icon-k.png,
#  logo-horizontal.png, mascot.png, foto-profil-B-maskot.png)
import sys, os, json
from PIL import Image, ImageDraw, ImageFilter
SRC, R = sys.argv[1], sys.argv[2]
YEL=(252,197,40); BRN=(78,45,23); CREAM=(255,247,228)
def p(*a): return os.path.join(R,*a)
full = Image.open(os.path.join(SRC,'foto-profil-A-ikon-K.png')).convert('RGB')  # 1080 full-bleed yellow
iconk = Image.open(os.path.join(SRC,'icon-k.png')).convert('RGBA')
logo_h = Image.open(os.path.join(SRC,'logo-horizontal.png')).convert('RGBA')
mascot = Image.open(os.path.join(SRC,'mascot.png')).convert('RGBA')
logo_h = logo_h.crop(logo_h.getchannel('A').getbbox())
mascot = mascot.crop(mascot.getchannel('A').getbbox())

# Brown K mark on transparent, extracted from the full-bleed icon by luminance.
def lum(c): return 0.299*c[0]+0.587*c[1]+0.114*c[2]
ly, lb = lum(YEL), lum(BRN)
g = full.convert('L')
alpha = g.point(lambda v: max(0, min(255, int(round((ly - v) / (ly - lb) * 255)))))
mark = Image.new('RGBA', full.size, BRN+(0,)); mark.putalpha(alpha)
mark = mark.crop(alpha.point(lambda v: 255 if v > 20 else 0).getbbox())

def master(n):  # full-bleed square, no transparency (iOS, Play, web)
    return full.resize((n, n), Image.LANCZOS)
def mask_round_rect(im, radius_frac=0.22):
    n = im.width; s = 4
    m = Image.new('L', (n*s, n*s), 0)
    ImageDraw.Draw(m).rounded_rectangle([0,0,n*s-1,n*s-1], radius=int(n*s*radius_frac), fill=255)
    out = im.convert('RGBA'); out.putalpha(m.resize((n,n), Image.LANCZOS)); return out
def mask_circle(im):
    n = im.width; s = 4
    m = Image.new('L', (n*s, n*s), 0); ImageDraw.Draw(m).ellipse([0,0,n*s-1,n*s-1], fill=255)
    out = im.convert('RGBA'); out.putalpha(m.resize((n,n), Image.LANCZOS)); return out
def place(canvas, im, box_w, box_h, cx, cy):
    r = min(box_w/im.width, box_h/im.height)
    im2 = im.resize((max(1,round(im.width*r)), max(1,round(im.height*r))), Image.LANCZOS)
    canvas.alpha_composite(im2, (round(cx-im2.width/2), round(cy-im2.height/2)))
    return im2.size
def save(im, *path):
    fp = p(*path); os.makedirs(os.path.dirname(fp), exist_ok=True); im.save(fp, optimize=True)

# Android launcher icons
for d, n in [('mdpi',48),('hdpi',72),('xhdpi',96),('xxhdpi',144),('xxxhdpi',192)]:
    save(mask_round_rect(master(n)), 'branding','android-res',f'mipmap-{d}','ic_launcher.png')
    save(mask_circle(master(n)), 'branding','android-res',f'mipmap-{d}','ic_launcher_round.png')
    fg = n*108//48
    c = Image.new('RGBA', (fg, fg), (0,0,0,0))
    # keep the mark inside the 66dp safe circle (radius 33/108 of the canvas)
    import math
    half_diag = math.hypot(mark.width, mark.height)/2
    sc = (fg*33/108)*0.97/half_diag
    place(c, mark, mark.width*sc, mark.height*sc, fg/2, fg/2)
    save(c, 'branding','android-res',f'mipmap-{d}','ic_launcher_foreground.png')
with open(p('branding','android-res','values','ic_launcher_background.xml'),'w') as f:
    f.write('<?xml version="1.0" encoding="utf-8"?>\n<resources>\n    <color name="ic_launcher_background">#FCC528</color>\n</resources>\n')

# iOS app icons (no alpha)
cj = json.load(open(p('branding','ios-AppIcon.appiconset','Contents.json')))
for fn in sorted(os.listdir(p('branding','ios-AppIcon.appiconset'))):
    if fn.endswith('.png'):
        n = int(fn.split('-')[1].split('.')[0]); save(master(n), 'branding','ios-AppIcon.appiconset',fn)

# Play store
save(master(512), 'branding','play-store','icon-512.png')
fgph = Image.new('RGBA', (1024,500), CREAM+(255,))
d = ImageDraw.Draw(fgph); d.ellipse([-200,330,1224,900], fill=YEL+(255,))
place(fgph, logo_h, 520, 140, 330, 200)
place(fgph, mascot, 360, 330, 800, 270)
save(fgph.convert('RGB'), 'branding','play-store','feature-graphic-1024x500.png')

# Launch logo (Android, centered on yellow): brown K mark; iOS LaunchImage same
for name, n in [('launch_logo.png',720),('LaunchImage.png',200),('LaunchImage@2x.png',400),('LaunchImage@3x.png',600)]:
    c = Image.new('RGBA', (n,n), (0,0,0,0)); place(c, mark, n*0.5, n*0.5, n/2, n/2); save(c, 'branding','launch',name)

# Full splash images: cream, mascot + wordmark, yellow hill
for w,h in [(1080,1920),(1284,2778),(2048,2732)]:
    c = Image.new('RGBA', (w,h), CREAM+(255,)); d = ImageDraw.Draw(c)
    d.ellipse([-w*0.4, h*0.78, w*1.4, h*1.5], fill=YEL+(255,))
    u = min(w, h*0.56)
    place(c, mascot, u*0.62, u*0.62, w/2, h*0.42)
    place(c, logo_h, u*0.62, u*0.16, w/2, h*0.42+u*0.42)
    save(c.convert('RGB'), 'branding','splash',f'splash-{w}x{h}.png')

# Web: favicon, PWA icons
save(master(32), 'branding','web','favicon.png')
master(256).save(p('branding','web','favicon.ico'), sizes=[(16,16),(32,32),(48,48),(64,64)])
for n in (192,512):
    save(master(n), 'branding','web','icons',f'Icon-{n}.png')
    c = Image.new('RGBA',(n,n),YEL+(255,)); place(c, mark, n*0.62*0.75, n*0.62, n/2, n/2)  # maskable safe zone 80%
    save(c.convert('RGB'), 'branding','web','icons',f'Icon-maskable-{n}.png')
save(master(180), 'branding','web','icons','apple-touch-icon.png')

# In-app assets
for sub, n in [('',256),('2.0x',512),('3.0x',768)]:
    save(mask_round_rect(master(n)), 'assets','branding',sub,'kumpaw_logo.png') if sub else save(mask_round_rect(master(n)), 'assets','branding','kumpaw_logo.png')
    hw = n*2
    c = logo_h.resize((hw, round(logo_h.height*hw/logo_h.width)), Image.LANCZOS)
    save(c, *(['assets','branding'] + ([sub] if sub else []) + ['kumpaw_wordmark.png']))
    mw = n*5//4
    c = mascot.resize((mw, round(mascot.height*mw/mascot.width)), Image.LANCZOS)
    save(c, *(['assets','branding'] + ([sub] if sub else []) + ['kumpaw_mascot.png']))

# Sources
save(master(1024), 'branding','source','kumpaw-icon-1024.png')
save(mark, 'branding','source','kumpaw-k-mark.png')
for fn in ['icon-k.png','logo-horizontal.png','mascot.png','foto-profil-A-ikon-K.png','foto-profil-B-maskot.png']:
    Image.open(os.path.join(SRC,fn)).save(p('branding','source','brand-2026-12',fn), optimize=True) if os.makedirs(p('branding','source','brand-2026-12'),exist_ok=True) is None else None
print('ok', mark.size)
