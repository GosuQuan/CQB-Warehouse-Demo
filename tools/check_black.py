import sys
import numpy as np
from PIL import Image

def analyze(path):
    im = np.asarray(Image.open(path).convert("RGB"))
    h, w, _ = im.shape
    mx = im.max(axis=2)
    black = mx < 6
    dark = mx < 16
    print(path)
    print("  size", (w, h), "pure-black frac %.3f" % black.mean(), "dark(<16) frac %.3f" % dark.mean())
    rows = np.where(dark.mean(axis=1) > 0.5)[0]
    cols = np.where(dark.mean(axis=0) > 0.5)[0]
    print("  rows >50%% dark:", (int(rows.min()), int(rows.max()), len(rows)) if rows.size else None)
    print("  cols >50%% dark:", (int(cols.min()), int(cols.max()), len(cols)) if cols.size else None)
    # 黑区边界：对每列找最上面的暗像素行
    top = []
    for x in range(0, w, max(1, w // 12)):
        ys = np.where(dark[:, x])[0]
        top.append((x, int(ys.min()) if ys.size else -1, int(ys.max()) if ys.size else -1))
    print("  per-column dark span (x, ymin, ymax):", top)
    # 黑区内是否有任何亮度变化
    if black.any():
        vals = mx[black]
        print("  black pixels: max", int(vals.max()), "mean %.2f" % vals.mean())

for p in sys.argv[1:]:
    analyze(p)
