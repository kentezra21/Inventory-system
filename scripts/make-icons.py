"""Draws the NK Flow app icons: white "NK" on a deep-teal rounded square.

Writes the Android launcher icons, the web icons and favicon, and the
Windows .ico for the POS, Inventory and Console apps. Needs Pillow
(pip install pillow). Run from the project folder:

    python scripts/make-icons.py
"""
import os

from PIL import Image, ImageDraw, ImageFont

TEAL = (15, 118, 110, 255)  # #0F766E, the apps' accent
WHITE = (255, 255, 255, 255)
APPS = ['pos_app', 'inventory_app', 'console_app']
FONTS = [r'C:\Windows\Fonts\segoeuib.ttf', r'C:\Windows\Fonts\arialbd.ttf',
         '/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf']


def font(size):
    for f in FONTS:
        if os.path.exists(f):
            return ImageFont.truetype(f, size)
    return ImageFont.load_default()


def icon(size, *, rounded=True, padding=0.0):
    """The mark at size×size. `padding` leaves a transparent margin (as a
    share of the size) and `rounded=False` fills the square (for maskable
    icons, which the system shapes itself)."""
    scale = 4  # draw big, then shrink, for smooth edges
    s = size * scale
    img = Image.new('RGBA', (s, s), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    pad = int(s * padding)
    box = (pad, pad, s - pad - 1, s - pad - 1)
    if rounded:
        d.rounded_rectangle(box, radius=int((s - 2 * pad) * 0.24), fill=TEAL)
    else:
        d.rectangle((0, 0, s, s), fill=TEAL)
    inner = s - 2 * pad
    f = font(int(inner * (0.42 if rounded else 0.34)))
    text = 'NK'
    l, t, r, b = d.textbbox((0, 0), text, font=f)
    d.text(((s - (r - l)) / 2 - l, (s - (b - t)) / 2 - t), text, font=f, fill=WHITE)
    return img.resize((size, size), Image.LANCZOS)


def main():
    root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    android = {'mdpi': 48, 'hdpi': 72, 'xhdpi': 96, 'xxhdpi': 144, 'xxxhdpi': 192}
    for app in APPS:
        base = os.path.join(root, 'apps', app)
        for density, px in android.items():
            path = os.path.join(base, 'android', 'app', 'src', 'main', 'res', f'mipmap-{density}', 'ic_launcher.png')
            if os.path.isdir(os.path.dirname(path)):
                icon(px, padding=0.06).save(path)
        web = os.path.join(base, 'web')
        if os.path.isdir(web):
            icon(32).save(os.path.join(web, 'favicon.png'))
            for px in (192, 512):
                icon(px).save(os.path.join(web, 'icons', f'Icon-{px}.png'))
                icon(px, rounded=False).save(os.path.join(web, 'icons', f'Icon-maskable-{px}.png'))
        ico = os.path.join(base, 'windows', 'runner', 'resources', 'app_icon.ico')
        if os.path.isdir(os.path.dirname(ico)):
            icon(256).save(ico, sizes=[(16, 16), (24, 24), (32, 32), (48, 48), (64, 64), (128, 128), (256, 256)])
        print('icons written for', app)


if __name__ == '__main__':
    main()
