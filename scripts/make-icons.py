"""Draws the NK Flow logo and every app icon made from it.

The mark: an N and a K sharing a stem, the K's arm rising into an arrow
(stock and sales flowing up), white on a rounded square. Each app has its own
colour so they're easy to tell apart on a taskbar: Inventory teal, POS amber,
Console slate. The brand logo (website, sign-up page) is teal.

Writes the Android launcher icons, the web icons, favicons and logo.svg, the
Windows .ico of each app, and docs/brand. Needs Pillow
(pip install pillow). Run from the project folder:

    python scripts/make-icons.py
"""
import os

from PIL import Image, ImageDraw

# The mark on a 512 grid: polylines drawn with round caps and joins.
STROKE = 46
PATHS = [
    [(128, 372), (128, 140), (248, 372), (248, 140)],  # N
    [(248, 270), (372, 146)],  # K's arm, rising
    [(300, 140), (378, 140), (378, 218)],  # its arrowhead
    [(298, 228), (384, 372)],  # K's leg
]
RADIUS = 116

COLOURS = {
    'teal': ('#14B8A6', '#0F5F59'),
    'amber': ('#F59E0B', '#C2410C'),
    'slate': ('#475569', '#0F172A'),
}
APPS = {'inventory_app': 'teal', 'pos_app': 'amber', 'console_app': 'slate'}


def rgb(h):
    return tuple(int(h[i:i + 2], 16) for i in (1, 3, 5))


def gradient(size, colour):
    """A top-left to bottom-right gradient filling size×size."""
    a, b = (rgb(c) for c in COLOURS[colour])
    small = Image.new('RGB', (64, 64))
    px = small.load()
    for y in range(64):
        for x in range(64):
            t = (x + y) / 126
            px[x, y] = tuple(round(a[i] + (b[i] - a[i]) * t) for i in range(3))
    return small.resize((size, size), Image.BILINEAR).convert('RGBA')


def draw_mark(d, scale, offset, fill):
    w = STROKE * scale
    for path in PATHS:
        pts = [(offset + x * scale, offset + y * scale) for x, y in path]
        d.line(pts, fill=fill, width=round(w), joint='curve')
        for x, y in pts:  # round caps
            d.ellipse((x - w / 2, y - w / 2, x + w / 2, y + w / 2), fill=fill)


def icon(size, colour='teal', *, rounded=True, padding=0.0, mark_scale=1.0):
    """The icon at size×size. `padding` leaves a transparent margin (a share
    of the size); `rounded=False` fills the square, for maskable icons that
    the system shapes itself; `mark_scale` shrinks the mark into the middle."""
    k = 4  # draw big, then shrink, for smooth edges
    s = size * k
    pad = round(s * padding)
    inner = s - 2 * pad
    bg = gradient(inner, colour)
    mask = Image.new('L', (inner, inner), 0)
    md = ImageDraw.Draw(mask)
    if rounded:
        md.rounded_rectangle((0, 0, inner - 1, inner - 1), radius=round(inner * RADIUS / 512), fill=255)
    else:
        md.rectangle((0, 0, inner, inner), fill=255)
    img = Image.new('RGBA', (s, s), (0, 0, 0, 0))
    img.paste(bg, (pad, pad), mask)
    scale = inner / 512 * mark_scale
    draw_mark(ImageDraw.Draw(img), scale, pad + (inner - 512 * scale) / 2, (255, 255, 255, 255))
    return img.resize((size, size), Image.LANCZOS)


def svg(colour='teal'):
    a, b = COLOURS[colour]
    paths = ''.join(f'<polyline points="{" ".join(f"{x},{y}" for x, y in p)}"/>' for p in PATHS)
    return (
        '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 512 512">'
        f'<defs><linearGradient id="g" x1="0" y1="0" x2="1" y2="1"><stop offset="0" stop-color="{a}"/>'
        f'<stop offset="1" stop-color="{b}"/></linearGradient></defs>'
        f'<rect width="512" height="512" rx="{RADIUS}" fill="url(#g)"/>'
        f'<g fill="none" stroke="#fff" stroke-width="{STROKE}" stroke-linecap="round" stroke-linejoin="round">'
        f'{paths}</g></svg>\n'
    )


def status_icon(px):
    """The white mark alone on transparent, for Android's status bar (which
    draws notification icons as silhouettes): it fills the 24dp box less 1dp."""
    k = 4
    s = px * k
    img = Image.new('RGBA', (s, s), (0, 0, 0, 0))
    left, top, right, bottom = 105, 117, 407, 395  # the mark's extent on the 512 grid, strokes included
    scale = (s * 22 / 24) / (right - left)
    off_x = (s - (right - left) * scale) / 2 - left * scale
    off_y = (s - (bottom - top) * scale) / 2 - top * scale
    w = STROKE * scale
    d = ImageDraw.Draw(img)
    for path in PATHS:
        pts = [(off_x + x * scale, off_y + y * scale) for x, y in path]
        d.line(pts, fill=(255, 255, 255, 255), width=round(w), joint='curve')
        for x, y in pts:
            d.ellipse((x - w / 2, y - w / 2, x + w / 2, y + w / 2), fill=(255, 255, 255, 255))
    return img.resize((px, px), Image.LANCZOS)


ICO_SIZES = [(16, 16), (20, 20), (24, 24), (32, 32), (40, 40), (48, 48), (64, 64), (128, 128), (256, 256)]


def save_ico(path, colour):
    # Each size drawn on its own, so the small ones stay sharp.
    imgs = [icon(w, colour) for w, _ in ICO_SIZES]
    imgs[-1].save(path, sizes=ICO_SIZES, append_images=imgs[:-1])


def main():
    root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    android = {'mdpi': 48, 'hdpi': 72, 'xhdpi': 96, 'xxhdpi': 144, 'xxxhdpi': 192}
    for app, colour in APPS.items():
        base = os.path.join(root, 'apps', app)
        for density, px in android.items():
            path = os.path.join(base, 'android', 'app', 'src', 'main', 'res', f'mipmap-{density}', 'ic_launcher.png')
            if os.path.isdir(os.path.dirname(path)):
                icon(px, colour, padding=0.06).save(path)
                # Notifications' status-bar icon (24dp: px / 2 at these densities).
                stat = os.path.join(base, 'android', 'app', 'src', 'main', 'res', f'drawable-{density}', 'ic_stat_nk.png')
                os.makedirs(os.path.dirname(stat), exist_ok=True)
                status_icon(px // 2).save(stat)
        web = os.path.join(base, 'web')
        if os.path.isdir(web):
            icon(32, colour).save(os.path.join(web, 'favicon.png'))
            save_ico(os.path.join(web, 'favicon.ico'), colour)
            with open(os.path.join(web, 'favicon.svg'), 'w', encoding='utf-8', newline='\n') as f:
                f.write(svg(colour))
            icon(180, colour, rounded=False).save(os.path.join(web, 'icons', 'apple-touch-icon.png'))
            for px in (192, 512):
                icon(px, colour).save(os.path.join(web, 'icons', f'Icon-{px}.png'))
                # Maskable: the system crops to a circle or squircle, so keep the mark in the middle 80%.
                icon(px, colour, rounded=False, mark_scale=0.8).save(
                    os.path.join(web, 'icons', f'Icon-maskable-{px}.png'))
        ico = os.path.join(base, 'windows', 'runner', 'resources', 'app_icon.ico')
        if os.path.isdir(os.path.dirname(ico)):
            save_ico(ico, colour)
        print('icons written for', app)

    brand = os.path.join(root, 'docs', 'brand')
    os.makedirs(brand, exist_ok=True)
    for colour in COLOURS:
        with open(os.path.join(brand, f'nkflow-{colour}.svg'), 'w', encoding='utf-8', newline='\n') as f:
            f.write(svg(colour))
        icon(1024, colour).save(os.path.join(brand, f'nkflow-{colour}.png'))
    print('brand files written to docs/brand')


if __name__ == '__main__':
    main()
