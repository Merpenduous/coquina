"""Write the icon masters into the Flutter repo (argv[2]) and the Expo app (argv[3])."""
import sys, os, json
from PIL import Image, ImageDraw

m, flutter, expo = sys.argv[1], sys.argv[2], sys.argv[3]
L = lambda n: Image.open(os.path.join(m, n))
full, full_dev = L('full_1024.png').convert('RGB'), L('full_dev_1024.png').convert('RGB')
fg, fg_dev, mono = L('fg_1024.png').convert('RGB'), L('fg_dev_1024.png').convert('RGB'), L('mono_1024.png').convert('RGBA')


def sized(im, px):
    return im.resize((px, px), Image.LANCZOS)


def shaped(im, px, round_):
    big = 4 * px
    a = Image.new('L', (big, big), 0)
    d = ImageDraw.Draw(a)
    if round_:
        d.ellipse((0, 0, big - 1, big - 1), fill=255)
    else:
        d.rounded_rectangle((0, 0, big - 1, big - 1), radius=big * 0.18, fill=255)
    out = sized(im, px).convert('RGBA')
    out.putalpha(a.resize((px, px), Image.LANCZOS))
    return out


DENS = {'mdpi': 1, 'hdpi': 1.5, 'xhdpi': 2, 'xxhdpi': 3, 'xxxhdpi': 4}
res = os.path.join(flutter, 'android', 'app', 'src')
for dn, k in DENS.items():
    main = os.path.join(res, 'main', 'res', f'mipmap-{dn}')
    dbg = os.path.join(res, 'debug', 'res', f'mipmap-{dn}')
    lp, ap = round(48 * k), round(108 * k)
    sized(fg, ap).save(os.path.join(main, 'ic_launcher_foreground.png'), optimize=True)
    sized(mono, ap).save(os.path.join(main, 'ic_launcher_monochrome.png'), optimize=True)
    shaped(full, lp, False).save(os.path.join(main, 'ic_launcher.png'), optimize=True)
    shaped(full, lp, True).save(os.path.join(main, 'ic_launcher_round.png'), optimize=True)
    sized(fg_dev, ap).save(os.path.join(dbg, 'ic_launcher_foreground.png'), optimize=True)
    shaped(full_dev, lp, False).save(os.path.join(dbg, 'ic_launcher.png'), optimize=True)
    shaped(full_dev, lp, True).save(os.path.join(dbg, 'ic_launcher_round.png'), optimize=True)

# iOS: every image in the set, opaque RGB (App Store rejects alpha in the 1024 marketing icon)
iset = os.path.join(flutter, 'ios', 'Runner', 'Assets.xcassets', 'AppIcon.appiconset')
for img in json.load(open(os.path.join(iset, 'Contents.json')))['images']:
    if 'filename' not in img:
        continue
    pt = float(img['size'].split('x')[0])
    px = round(pt * int(img['scale'].rstrip('x')))
    sized(full, px).save(os.path.join(iset, img['filename']), optimize=True)

# Expo
a = os.path.join(expo, 'apps', 'mobile', 'assets')
full.save(os.path.join(a, 'icon.png'), optimize=True)
full_dev.save(os.path.join(a, 'icon-dev.png'), optimize=True)
fg.save(os.path.join(a, 'android-icon-foreground.png'), optimize=True)
fg_dev.save(os.path.join(a, 'android-icon-foreground-dev.png'), optimize=True)
mono.save(os.path.join(a, 'android-icon-monochrome.png'), optimize=True)
print('ok')
