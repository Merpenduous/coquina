"""Build Coquina icon masters from Todd's marble mockup (1376x768: a marble tile in a bronze frame on white).

The bronze frame is left out: Android and iOS cut the icon to their own shapes, so a frame drawn into the image
would be clipped unevenly at the corners. The marble and the relief emblem become the full-bleed icon.

    python make.py <source-mockup.jpg> <out dir>

Writes full_1024 / full_dev_1024 (iOS, Expo icon, legacy Android), fg_1024 / fg_dev_1024 (Android adaptive
foreground: opaque, emblem inside the 72dp safe circle) and mono_1024 (Android 13 themed icon, white on clear).
"""
import sys, os
import numpy as np
from PIL import Image, ImageFilter

src, out = sys.argv[1], sys.argv[2]
os.makedirs(out, exist_ok=True)
im = np.asarray(Image.open(src).convert('RGB')).astype(np.float32)

# Marble inside the frame and its raised edge, measured on the mockup.
X0, X1, Y0, Y1 = 474, 902, 168, 582      # flat face inside the cushion bevel
CX, EY = 688, 342            # centre of the emblem (steam top ~172, wreath 490..885, base ~512)
EMBLEM_R = 200               # source px that enclose wreath, steam and pot
marble = im[Y0:Y1, X0:X1].copy()
H, W = marble.shape[:2]


def gblur(a, sigma):
    k = np.arange(-3 * sigma, 3 * sigma + 1)
    k = np.exp(-k ** 2 / (2 * sigma ** 2)); k /= k.sum()
    f = lambda v: np.convolve(np.pad(v, len(k) // 2, mode='reflect'), k, 'valid')
    return np.apply_along_axis(f, 1, np.apply_along_axis(f, 0, a))


def band_index(n, pad, lo_band, hi_band):
    """Grow an axis by `pad` each side by mirroring only a thin band at each edge (never the emblem)."""
    idx = np.empty(n + 2 * pad, int)
    for j in range(n + 2 * pad):
        i = j - pad
        if i < 0:
            t = (-i - 1) % (2 * lo_band); idx[j] = t if t < lo_band else 2 * lo_band - 1 - t
        elif i >= n:
            t = (i - n) % (2 * hi_band); idx[j] = n - 1 - (t if t < hi_band else 2 * hi_band - 1 - t)
        else:
            idx[j] = i
    return idx


PAD = 200
rows = band_index(H, PAD, 8, 60)      # wreath bottom is ~70 px above the face's lower edge
cols = band_index(W, PAD, 14, 14)     # wreath is ~16 px in from either side
# the steam starts at the face's top edge: give the mirrored top band plain marble there instead
bare = marble.copy()
sx0, sx1 = 650 - X0, 730 - X0
left, right = bare[0:12, sx0 - 40:sx0], bare[0:12, sx1:sx1 + 40]
bare[0:12, sx0:sx1] = np.concatenate([left, right[:, ::-1], left[:, ::-1], right], 1)[:, :sx1 - sx0]
padded = bare[rows][:, cols].copy()
padded[PAD:PAD + H, PAD:PAD + W] = marble
yy, xx = np.mgrid[0:H + 2 * PAD, 0:W + 2 * PAD]
# distance outside the real marble; soften the mirrored texture with distance so it reads as plain marble
dout = np.maximum(np.maximum(PAD - xx, xx - (PAD + W - 1)), np.maximum(PAD - yy, yy - (PAD + H - 1))).clip(0)
soft = np.stack([gblur(padded[..., c], 16) for c in range(3)], -1)
wsoft = np.clip(dout / 30, 0, 0.92)[..., None]
padded = padded * (1 - wsoft) + soft * wsoft
grain = np.random.default_rng(3).normal(0, 2.5, padded.shape) * (dout > 0)[..., None]
padded = np.clip(padded + grain, 0, 255)
qx = lambda x: x - X0 + PAD
qy = lambda y: y - Y0 + PAD


def emblem_alpha(img):
    """1 on the relief (bronze, gold, terracotta, steam shading), 0 on the marble."""
    mx, mn = img.max(-1), img.min(-1)
    sat = (mx - mn) / np.maximum(mx, 1)
    lum = img.mean(-1)
    d = np.hypot(xx - qx(CX), yy - qy(EY))
    a = np.maximum(np.clip((sat - 0.30) / 0.12, 0, 1), np.clip((175 - lum) / 30, 0, 1))
    return a * (d <= EMBLEM_R + 12)


def devify(img):
    mx, mn = img.max(-1), img.min(-1)
    d = np.hypot(xx - qx(CX), yy - qy(EY))
    keep = np.clip(((mx - mn) / np.maximum(mx, 1) - 0.24) / 0.10, 0, 1) * (d <= EMBLEM_R + 8)
    keep = np.asarray(Image.fromarray((keep * 255).astype(np.uint8))
                      .filter(ImageFilter.MinFilter(3)).filter(ImageFilter.MaxFilter(3))
                      .filter(ImageFilter.MaxFilter(3)).filter(ImageFilter.MinFilter(3))
                      .filter(ImageFilter.GaussianBlur(1))) / 255.0
    lum = img.mean(-1)
    char = np.stack([(lum - 120) * 0.45 + 45] * 3, -1).clip(20, 90)   # dark grey marble, veins kept
    return img * keep[..., None] + char * (1 - keep[..., None])


def render(a, cy, half, name):
    box = (qx(CX) - half, qy(cy) - half, qx(CX) + half, qy(cy) + half)
    Image.fromarray(np.clip(a, 0, 255).astype(np.uint8)).resize((1024, 1024), Image.LANCZOS, box=box) \
        .save(os.path.join(out, name))
    return box


dev = devify(padded)
HALF_FULL, CY_FULL = EMBLEM_R / 0.88, 362       # emblem fills 88%, sits a touch high like the mockup
HALF_FG, CY_FG = EMBLEM_R * 54 / 35.5, 350      # emblem inside a 35.5dp radius of the 54dp half
render(padded, CY_FULL, HALF_FULL, 'full_1024.png')
render(dev, CY_FULL, HALF_FULL, 'full_dev_1024.png')
render(padded, CY_FG, HALF_FG, 'fg_1024.png')
box = render(dev, CY_FG, HALF_FG, 'fg_dev_1024.png')

mx, mn = padded.max(-1), padded.min(-1)
sat = (mx - mn) / np.maximum(mx, 1)
d = np.hypot(xx - qx(CX), yy - qy(EY))
a = np.clip((sat - 0.24) / 0.10, 0, 1) * (d <= EMBLEM_R + 8)
# (the steam is marble-white relief, so it cannot be told from the marble and is left out of this layer)
# open (drop vein specks) then close (fill highlights inside the relief) with small kernels
a8 = Image.fromarray((a * 255).astype(np.uint8)).filter(ImageFilter.MinFilter(3)).filter(ImageFilter.MaxFilter(3)) \
    .filter(ImageFilter.MaxFilter(3)).filter(ImageFilter.MinFilter(3))
mono = Image.merge('RGBA', [Image.new('L', a8.size, 255)] * 3 + [a8])
mono.resize((1024, 1024), Image.LANCZOS, box=box).save(os.path.join(out, 'mono_1024.png'))
print('ok')
