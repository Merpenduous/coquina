"""Build Coquina icon masters from Todd's mockup (1408x768, tile on cream).

Writes to the folder given as argv[2]:
  full_1024.png      opaque full-bleed square (iOS / Expo icon / Play listing)
  full_dev_1024.png  same with the terracotta turned charcoal (dev build)
  fg_1024.png        Android adaptive foreground, 108dp canvas, opaque, emblem inside the 72dp circle
  fg_dev_1024.png
  mono_1024.png      Android 13 themed-icon layer (white on transparent), same geometry as fg
"""
import sys, os
import numpy as np
from PIL import Image, ImageFilter

src, out = sys.argv[1], sys.argv[2]
os.makedirs(out, exist_ok=True)
im = np.asarray(Image.open(src).convert('RGB')).astype(np.float32)

CX, CY, DISC_R = 706, 360, 203          # navy disc, measured
EY = 335                                # vertical centre of the whole emblem (steam top 103 .. wreath 552)
X0, Y0, S = 431, 97, 546                # square crop inside the tile bevel
crop = im[Y0:Y0 + S, X0:X0 + S].copy()


def gblur(a, sigma):
    k = np.arange(-3 * sigma, 3 * sigma + 1)
    k = np.exp(-k ** 2 / (2 * sigma ** 2)); k /= k.sum()
    f = lambda v: np.convolve(np.pad(v, len(k) // 2, mode='reflect'), k, 'valid')
    return np.apply_along_axis(f, 1, np.apply_along_axis(f, 0, a))


def fill(img, bad):
    """Replace bad pixels with a smooth average of nearby good ones, plus faint grain."""
    good = (~bad).astype(np.float32)
    est = np.zeros_like(img)
    done = np.zeros(bad.shape, bool)
    for sigma in (3, 6, 12, 24, 48):
        den = gblur(good, sigma)
        num = np.stack([gblur(img[..., c] * good, sigma) for c in range(3)], -1)
        ok = (den > 0.05) & ~done
        est[ok] = (num / np.maximum(den, 1e-6)[..., None])[ok]
        done |= ok
    grain = np.random.default_rng(7).normal(0, 3.5, img.shape)
    return np.where(bad[..., None], np.clip(est + grain, 0, 255), img)


def dilate(mask, n):
    return np.asarray(Image.fromarray((mask * 255).astype(np.uint8)).filter(ImageFilter.MaxFilter(n))) > 0


# --- fill the cream that shows in the rounded tile corners -------------------
r, g, b = crop[..., 0], crop[..., 1], crop[..., 2]
lum = 0.299 * r + 0.587 * g + 0.114 * b
yy, xx = np.mgrid[0:S, 0:S]
near_corner = (np.minimum(xx, S - 1 - xx) < 80) & (np.minimum(yy, S - 1 - yy) < 80)
plate = fill(crop, dilate(near_corner & (((r - b) < 55) | (lum > 175)), 7))

# --- a steam-free copy, used only to grow texture past the tile's edges ------
r, g, b = plate[..., 0], plate[..., 1], plate[..., 2]
steam = (yy < 46) & (np.abs(xx - (CX - X0 + 10)) < 45) & ((g / np.maximum(r, 1)) > 0.72)
plate_bare = fill(plate, dilate(steam, 9))

PAD = 260
def band_index(n, pad, lo_band, hi_band):
    """Indices that grow an axis by `pad` each side by mirroring only a thin band at each edge,
    so the disc and wreath (which sit close to the edges) are never pulled into the padding."""
    idx = np.empty(n + 2 * pad, int)
    for j in range(n + 2 * pad):
        i = j - pad
        if i < 0:
            t = (-i - 1) % (2 * lo_band)
            idx[j] = t if t < lo_band else 2 * lo_band - 1 - t
        elif i >= n:
            t = (i - n) % (2 * hi_band)
            idx[j] = n - 1 - (t if t < hi_band else 2 * hi_band - 1 - t)
        else:
            idx[j] = i
    return idx


rows = band_index(S, PAD, 36, 60)      # top band ends above the disc (disc top is plate row 63)
cols = band_index(S, PAD, 30, 28)      # wreath starts ~37 px in from the left, ends ~32 from the right
padded = plate_bare[rows][:, cols].copy()
# lay the real plate back over the padding, feathering its outer 14 px
fe = 14
edge = np.minimum(np.minimum(xx, S - 1 - xx), np.minimum(yy, S - 1 - yy)).astype(np.float32)
wgt = np.clip(edge / fe, 0, 1)[..., None]
padded[PAD:PAD + S, PAD:PAD + S] = plate * wgt + padded[PAD:PAD + S, PAD:PAD + S] * (1 - wgt)
qx = lambda x: x - X0 + PAD               # source -> padded coords
qy = lambda y: y - Y0 + PAD


def emblem_parts(img, cx, cy):
    r, g, b = img[..., 0], img[..., 1], img[..., 2]
    lum = 0.299 * r + 0.587 * g + 0.114 * b
    h, w_ = lum.shape
    yy, xx = np.mgrid[0:h, 0:w_]
    d = np.hypot(xx - cx, yy - cy)
    disc = (d <= DISC_R) & (yy <= cy + 194)
    navy = np.clip((b - r + 15) / 30, 0, 1) * np.clip((120 - lum) / 40, 0, 1)
    gold = np.clip((g / np.maximum(r, 1) - 0.70) / 0.08, 0, 1) * np.clip((lum - 95) / 30, 0, 1)
    return d, disc, navy, gold


def devify(img, cx, cy):
    d, disc, navy, gold = emblem_parts(img, cx, cy)
    keep = np.maximum(disc.astype(np.float32), gold * (d <= 265))
    keep = np.asarray(Image.fromarray((keep * 255).astype(np.uint8))
                      .filter(ImageFilter.MaxFilter(5)).filter(ImageFilter.GaussianBlur(2))) / 255.0
    lum = 0.299 * img[..., 0] + 0.587 * img[..., 1] + 0.114 * img[..., 2]
    char = np.stack([lum * 0.42 + 8] * 3, -1)          # dark stone, ~#2B2B2B to #444
    return img * keep[..., None] + char * (1 - keep[..., None])


def render(a, half, name, mode='RGB'):
    box = (qx(CX) - half, qy(EY) - half, qx(CX) + half, qy(EY) + half)
    Image.fromarray(np.clip(a, 0, 255).astype(np.uint8), mode).resize((1024, 1024), Image.LANCZOS, box=box) \
        .save(os.path.join(out, name))


dev = devify(padded, qx(CX), qy(CY))
EMBLEM_R = 252                            # source px that enclose steam, wreath and pot
HALF_FULL = EMBLEM_R / 0.86               # full square: emblem fills 86% of the half-width
HALF_FG = EMBLEM_R * 54 / 35.5            # adaptive: emblem inside a 35.5dp radius of the 54dp half
render(padded, HALF_FULL, 'full_1024.png')
render(dev, HALF_FULL, 'full_dev_1024.png')
render(padded, HALF_FG, 'fg_1024.png')
render(dev, HALF_FG, 'fg_dev_1024.png')

# --- monochrome: white where the emblem is, transparent elsewhere ------------
d, disc, navy, gold = emblem_parts(padded, qx(CX), qy(CY))
inner = disc & (d <= DISC_R - 8)
alpha = np.where(inner, 1 - navy, gold * (d <= 262) * ~disc)
alpha = np.clip((alpha - 0.35) / 0.3, 0, 1)
a8 = Image.fromarray((alpha * 255).astype(np.uint8)).filter(ImageFilter.MedianFilter(5))
mono = Image.merge('RGBA', [Image.new('L', a8.size, 255)] * 3 + [a8])
box = (qx(CX) - HALF_FG, qy(EY) - HALF_FG, qx(CX) + HALF_FG, qy(EY) + HALF_FG)
mono.resize((1024, 1024), Image.LANCZOS, box=box).save(os.path.join(out, 'mono_1024.png'))
print('ok')
