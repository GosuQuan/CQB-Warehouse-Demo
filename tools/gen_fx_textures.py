"""生成特效与程序化贴图（枪口焰、火花、烟、血、弹孔、瞄具分划、迷彩、警示条）。
用法: python tools/gen_fx_textures.py  -> 输出到 game/assets/fx/
"""
import os
import numpy as np
from PIL import Image, ImageFilter

OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "game", "assets", "fx")
os.makedirs(OUT, exist_ok=True)
rng = np.random.default_rng(7)


def save(name, arr):
    arr = np.clip(arr, 0.0, 1.0)
    img = Image.fromarray((arr * 255).astype(np.uint8), "RGBA")
    img.save(os.path.join(OUT, name))
    print("wrote", name, img.size)


def grid(n):
    y, x = np.mgrid[0:n, 0:n]
    c = (n - 1) / 2.0
    dx = (x - c) / c
    dy = (y - c) / c
    return dx, dy, np.sqrt(dx * dx + dy * dy), np.arctan2(dy, dx)


def fbm(n, octaves=5, seed=0):
    r = np.random.default_rng(seed)
    out = np.zeros((n, n))
    amp = 1.0
    total = 0.0
    for o in range(octaves):
        res = max(2, 2 ** (o + 2))
        small = r.random((res, res))
        img = Image.fromarray((small * 255).astype(np.uint8)).resize((n, n), Image.BICUBIC)
        out += np.asarray(img, dtype=np.float64) / 255.0 * amp
        total += amp
        amp *= 0.5
    return out / total


def muzzle_flash(n=256):
    dx, dy, r, a = grid(n)
    spikes = np.zeros_like(r)
    for k in range(9):
        ang = rng.uniform(-np.pi, np.pi)
        width = rng.uniform(0.08, 0.22)
        length = rng.uniform(0.45, 1.0)
        d = np.abs(np.angle(np.exp(1j * (a - ang))))
        spikes = np.maximum(spikes, np.exp(-(d / width) ** 2) * np.clip(1.0 - r / length, 0, 1) ** 1.5)
    core = np.exp(-(r / 0.22) ** 2)
    glow = np.exp(-(r / 0.55) ** 2) * 0.5
    v = np.clip(core * 1.6 + spikes * 1.1 + glow, 0, 1.6)
    rgb = np.stack([np.clip(v * 1.0, 0, 1), np.clip(v * 0.82, 0, 1), np.clip(v * 0.45, 0, 1)], -1)
    alpha = np.clip(v, 0, 1)
    save("muzzle_flash.png", np.concatenate([rgb, alpha[..., None]], -1))


def spark(n=64):
    dx, dy, r, a = grid(n)
    v = np.exp(-(r / 0.35) ** 2)
    save("spark.png", np.stack([np.ones_like(v), np.ones_like(v) * 0.9, np.ones_like(v) * 0.7, v], -1))


def smoke(n=128, seed=3):
    dx, dy, r, a = grid(n)
    n1 = fbm(n, 5, seed)
    v = np.clip((1.0 - r) * 1.6, 0, 1) * np.clip(n1 * 1.8 - 0.35, 0, 1)
    v = np.clip(v * 1.3, 0, 1)
    g = 0.85 + 0.15 * n1
    save("smoke.png", np.stack([g, g, g, v], -1))


def blood(n=128, seed=11):
    dx, dy, r, a = grid(n)
    n1 = fbm(n, 5, seed)
    edge = 0.55 + 0.35 * n1
    v = np.clip((edge - r) * 6.0, 0, 1)
    shade = 0.55 + 0.45 * n1
    rgb = np.stack([0.42 * shade, 0.02 * shade, 0.02 * shade], -1)
    save("blood.png", np.concatenate([rgb, v[..., None]], -1))


def blood_pool(n=256, seed=23):
    dx, dy, r, a = grid(n)
    n1 = fbm(n, 5, seed)
    edge = 0.6 + 0.3 * n1
    v = np.clip((edge - r) * 8.0, 0, 1)
    shade = 0.5 + 0.5 * n1
    rgb = np.stack([0.28 * shade, 0.012 * shade, 0.012 * shade], -1)
    save("blood_pool.png", np.concatenate([rgb, v[..., None]], -1))


def bullet_hole(n=128, seed=5):
    dx, dy, r, a = grid(n)
    n1 = fbm(n, 4, seed)
    ang_n = fbm(n, 3, seed + 1)
    hole = np.clip((0.16 + 0.05 * (ang_n - 0.5) - r) * 18.0, 0, 1)
    chip_r = 0.38 + 0.22 * (ang_n - 0.5)
    chip = np.clip((chip_r - r) * 7.0, 0, 1) * (0.6 + 0.4 * n1)
    soot = np.clip((0.62 - r) * 2.2, 0, 1) * 0.35
    alpha = np.clip(np.maximum(hole, chip * 0.9) + soot, 0, 1)
    g = 0.05 + 0.35 * chip * (1.0 - hole) + 0.25 * n1 * chip
    g = g * (1.0 - hole) + 0.015 * hole
    rgb = np.stack([g, g * 0.97, g * 0.93], -1)
    save("bullet_hole.png", np.concatenate([rgb, alpha[..., None]], -1))


def reticle(n=256):
    dx, dy, r, a = grid(n)
    ring = np.exp(-((r - 0.55) / 0.022) ** 2)
    dot = np.exp(-(r / 0.045) ** 2)
    ticks = (np.exp(-(np.abs(dx) / 0.012) ** 2) * (np.abs(dy) > 0.55) * (np.abs(dy) < 0.72)) + \
            (np.exp(-(np.abs(dy) / 0.012) ** 2) * (np.abs(dx) > 0.55) * (np.abs(dx) < 0.72))
    v = np.clip(ring + dot + ticks * 0.8, 0, 1)
    rgb = np.stack([np.ones_like(v), np.ones_like(v) * 0.12, np.ones_like(v) * 0.08], -1)
    save("reticle.png", np.concatenate([rgb, v[..., None]], -1))


def camo(n=512, seed=31):
    n1 = fbm(n, 5, seed)
    n2 = fbm(n, 5, seed + 7)
    n3 = fbm(n, 4, seed + 13)
    base = np.array([0.33, 0.34, 0.24])
    dark = np.array([0.14, 0.15, 0.11])
    tan = np.array([0.52, 0.47, 0.34])
    img = np.zeros((n, n, 3)) + base
    img[n1 > 0.52] = dark
    img[n2 > 0.60] = tan
    img[(n3 > 0.66) & (n1 < 0.45)] = np.array([0.22, 0.24, 0.17])
    weave = 0.92 + 0.08 * ((np.indices((n, n)).sum(0) % 2))
    img = img * weave[..., None]
    save("camo.png", np.concatenate([img, np.ones((n, n, 1))], -1))


def hazard(w=256, h=64):
    y, x = np.mgrid[0:h, 0:w]
    stripe = ((x + y) // 32) % 2
    yellow = np.array([0.85, 0.66, 0.06])
    black = np.array([0.05, 0.05, 0.05])
    img = np.where(stripe[..., None] == 0, yellow, black)
    wear = fbm(max(w, h), 4, 41)[:h, :w]
    img = img * (0.75 + 0.25 * wear[..., None])
    save("hazard.png", np.concatenate([img, np.ones((h, w, 1))], -1))


def glove_fabric(n=256, seed=51):
    n1 = fbm(n, 5, seed)
    g = 0.16 + 0.08 * n1
    rgb = np.stack([g, g, g * 1.02], -1)
    save("glove.png", np.concatenate([rgb, np.ones((n, n, 1))], -1))


def gun_metal(n=512, seed=61):
    base = fbm(n, 6, seed)
    r = np.random.default_rng(seed + 1)
    streak = np.zeros((n, n))
    for _ in range(1100):
        y = r.integers(0, n)
        x0 = r.integers(0, n)
        length = r.integers(8, 80)
        streak[y, x0:x0 + length] += r.uniform(0.1, 0.5)
    streak = np.clip(streak, 0, 1)
    rough = np.clip(0.45 + (base - 0.5) * 0.3 + streak * 0.22, 0, 1)
    h = base * 0.5 + streak * 0.35
    dx = np.roll(h, -1, 1) - np.roll(h, 1, 1)
    dy = np.roll(h, -1, 0) - np.roll(h, 1, 0)
    nx = -dx * 2.2
    ny = -dy * 2.2
    nz = np.ones_like(h)
    ln = np.sqrt(nx * nx + ny * ny + nz * nz)
    nrm = np.stack([nx / ln * 0.5 + 0.5, ny / ln * 0.5 + 0.5, nz / ln * 0.5 + 0.5], -1)
    save("gun_rough.png", np.stack([rough, rough, rough, np.ones_like(rough)], -1))
    save("gun_n.png", np.concatenate([nrm, np.ones((n, n, 1))], -1))


def cardboard(n=512, seed=71):
    base = fbm(n, 5, seed)
    g = 0.56 + 0.1 * (base - 0.5)
    rgb = np.stack([g * 1.0, g * 0.77, g * 0.5], -1)
    y, x = np.indices((n, n))
    rgb *= (0.975 + 0.025 * np.sin(x * 2 * np.pi / 7.0))[..., None]
    tape = np.abs(y - n * 0.46) < n * 0.03
    rgb[tape] = rgb[tape] * 0.55 + np.array([0.78, 0.7, 0.56]) * 0.45
    edge = np.minimum(np.minimum(x, n - 1 - x), np.minimum(y, n - 1 - y)) / (n * 0.03)
    rgb *= np.clip(0.72 + 0.28 * edge, 0, 1)[..., None]
    label = (x > n * 0.62) & (x < n * 0.84) & (y > n * 0.62) & (y < n * 0.8)
    rgb[label] = np.array([0.86, 0.85, 0.8])
    save("cardboard.png", np.concatenate([rgb, np.ones((n, n, 1))], -1))


gun_metal()
cardboard()
muzzle_flash()
spark()
smoke()
blood()
blood_pool()
bullet_hole()
reticle()
camo()
hazard()
glove_fabric()
print("done ->", os.path.abspath(OUT))
