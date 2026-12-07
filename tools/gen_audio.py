# -*- coding: utf-8 -*-
"""tools/gen_audio.py -- CQB 仓库 Demo 全套音效离线合成 (仅 numpy, 无 scipy).

用法:
    python tools/gen_audio.py

输出:
    game/assets/audio/*.wav   44.1kHz / 16bit PCM (音效单声道, 循环立体声)
    shots/audio_check.png      波形 + 频谱校验拼图

所有随机数由固定 seed 驱动 (zlib.crc32 + 基础 seed), 完全可复现.
滤波器均为自行实现: 直接 II 型双二阶 (逐样本) + FFT 域零相位/环形卷积.
"""

from __future__ import annotations

import math
import os
import sys
import wave
import zlib

import numpy as np

if hasattr(sys.stdout, "reconfigure"):
    sys.stdout.reconfigure(encoding="utf-8", errors="replace")

SR = 44100
SEED_BASE = 20261207
PEAK_CAP = 10.0 ** (-1.5 / 20.0)          # 峰值上限 -1.5 dBFS (严于 -1 dBFS 要求)

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
OUT_DIR = os.path.join(ROOT, "game", "assets", "audio")
SHOT_DIR = os.path.join(ROOT, "shots")
SHOT_PNG = os.path.join(SHOT_DIR, "audio_check.png")

NL = chr(10)


# ======================================================================
#  基础 DSP 工具
# ======================================================================
def rng_for(tag, idx=0):
    """按名字派生确定性随机源 (不使用内置 hash, 避免 PYTHONHASHSEED 影响)."""
    seed = (SEED_BASE + zlib.crc32(tag.encode("utf-8")) + idx * 7919) % (2 ** 31)
    return np.random.default_rng(seed)


def db(x):
    return 20.0 * math.log10(max(float(x), 1e-12))


def rms(x):
    x = np.asarray(x, dtype=np.float64)
    return float(np.sqrt(np.mean(x * x))) if x.size else 0.0


def noise(rng, n):
    return rng.standard_normal(int(n))


def rbj(kind, f0, q, sr=SR):
    """RBJ 双二阶系数."""
    w0 = 2.0 * math.pi * f0 / sr
    cw, sw = math.cos(w0), math.sin(w0)
    al = sw / (2.0 * q)
    if kind == "lp":
        b = [(1 - cw) / 2.0, 1.0 - cw, (1 - cw) / 2.0]
        a = [1 + al, -2 * cw, 1 - al]
    elif kind == "hp":
        b = [(1 + cw) / 2.0, -(1 + cw), (1 + cw) / 2.0]
        a = [1 + al, -2 * cw, 1 - al]
    elif kind == "bp":
        b = [al, 0.0, -al]
        a = [1 + al, -2 * cw, 1 - al]
    else:
        raise ValueError(kind)
    return np.array(b) / a[0], np.array(a) / a[0]


def biquad(x, b, a):
    """直接 II 型转置结构递归双二阶 (纯 python, 无 scipy)."""
    n = len(x)
    y = np.zeros(n, dtype=np.float64)
    b0, b1, b2 = float(b[0]), float(b[1]), float(b[2])
    a1, a2 = float(a[1]), float(a[2])
    z1 = z2 = 0.0
    for i in range(n):
        x0 = float(x[i])
        y0 = b0 * x0 + z1
        z1 = b1 * x0 - a1 * y0 + z2
        z2 = b2 * x0 - a2 * y0
        y[i] = y0
    return y


def _mag_resp(kind, f0, q, freqs):
    f = np.maximum(freqs, 1e-6)
    if kind == "lp":
        return 1.0 / np.sqrt(1.0 + (f / f0) ** (2 * q))
    if kind == "hp":
        return 1.0 / np.sqrt(1.0 + (f0 / f) ** (2 * q))
    if kind == "bp":
        return 1.0 / np.sqrt(1.0 + ((f - f0) * q / f0) ** 2)
    raise ValueError(kind)


def fft_filter(x, kind, f0, q, sr=SR, circular=False):
    """FFT 域零相位滤波. circular=True 时为环形卷积, 输出严格周期 (用于循环音)."""
    n = len(x)
    if circular:
        freqs = np.fft.rfftfreq(n, 1.0 / sr)
        X = np.fft.rfft(x)
        return np.fft.irfft(X * _mag_resp(kind, f0, q, freqs), n=n)
    m = 1
    while m < 4 * n:
        m <<= 1
    p = (m - n) // 2
    xp = np.pad(x, (p, m - n - p), mode="reflect") if n > 1 else np.zeros(m)
    freqs = np.fft.rfftfreq(m, 1.0 / sr)
    X = np.fft.rfft(xp)
    y = np.fft.irfft(X * _mag_resp(kind, f0, q, freqs), n=m)
    return y[p:p + n]


def filt(x, kind, f0, q, sr=SR, circular=False):
    """短信号走双二阶 (最小相位, 瞬态够脆), 长信号走 FFT 域 (快)."""
    x = np.asarray(x, dtype=np.float64)
    if circular:
        return fft_filter(x, kind, f0, q, sr, circular=True)
    if len(x) <= 80000:
        b, a = rbj(kind, f0, q, sr)
        return biquad(x, b, a)
    return fft_filter(x, kind, f0, q, sr)


def burst_env(n, attack_s, tau, sr=SR):
    """极短起音 + 指数衰减."""
    n = int(n)
    t = np.arange(n)
    env = np.exp(-t / max(tau * sr, 1e-6))
    na = max(1, int(round(attack_s * sr)))
    ramp = np.linspace(0.0, 1.0, na) if na > 1 else np.ones(1)
    env[:na] *= ramp
    return env


def decay_env(n, tau, t0=0.0, attack=0.0006, sr=SR):
    """在 t0 位置起音的指数衰减包络."""
    n = int(n)
    env = np.zeros(n)
    i0 = int(t0 * sr)
    if i0 >= n:
        return env
    m = n - i0
    e = np.exp(-np.arange(m) / max(tau * sr, 1e-6))
    na = max(1, int(attack * sr))
    e[:na] *= np.linspace(0.0, 1.0, na)
    env[i0:] = e
    return env


def sweep(n, f_start, f_end, sr=SR, vib=0.0, vib_hz=0.0, phase0=0.0):
    """指数扫频正弦 (瞬时频率 f_start -> f_end)."""
    n = int(n)
    t = np.arange(n) / sr
    T = max(n / sr, 1e-6)
    k = math.log(max(f_end, 1e-3) / max(f_start, 1e-3)) / T
    if abs(k) < 1e-9:
        phase = 2 * math.pi * f_start * t
    else:
        phase = 2 * math.pi * f_start * (np.exp(k * t) - 1.0) / k
    if vib > 0.0:
        phase = phase + vib * np.sin(2 * math.pi * vib_hz * t)
    return np.sin(phase + phase0)


def modes(n, freqs, taus, amps, sr=SR, phase=None):
    """衰减正弦模态叠加 (金属声的基本单元)."""
    n = int(n)
    t = np.arange(n) / sr
    out = np.zeros(n)
    for i, (f, tau, a) in enumerate(zip(freqs, taus, amps)):
        ph = 0.0 if phase is None else float(phase[i])
        out += a * np.exp(-t / max(tau, 1e-4)) * np.sin(2 * math.pi * f * t + ph)
    return out


def saturate(x, drive=1.6):
    """轻微 tanh 饱和 (增加 '电子冲击感' 与谐波)."""
    d = max(float(drive), 1e-6)
    return np.tanh(np.asarray(x) * d) / math.tanh(d)


def fade_out(x, ms=25.0, sr=SR):
    """结尾淡出到零 (raised cosine)."""
    nf = int(sr * ms / 1000.0)
    x = np.array(x, dtype=np.float64, copy=True)
    if nf > 0 and len(x) > nf:
        w = 0.5 * (1.0 + np.cos(np.pi * np.linspace(0.0, 1.0, nf)))
        x[-nf:] *= w
    return x


def place(buf, sig, at, gain, pan=0.0, sr=SR):
    """把单声道事件放到立体声缓冲的指定时刻, pan in [-1, 1]."""
    i = int(at * sr)
    m = len(sig)
    if i < 0 or i + m > buf.shape[1]:
        return
    gl = gain * math.sqrt(max(0.0, 1.0 - pan))
    gr = gain * math.sqrt(max(0.0, 1.0 + pan))
    buf[0, i:i + m] += sig * gl
    buf[1, i:i + m] += sig * gr


# ======================================================================
#  枪声
# ======================================================================
def _reverb_tail(rng, n, tau, lo, hi, refl=(), sr=SR):
    """指数衰减滤波噪声 + 早期反射 (室内/仓库混响尾)."""
    x = noise(rng, n)
    x = filt(x, "hp", lo, 0.7)
    x = filt(x, "lp", hi, 0.7)
    env = np.exp(-np.arange(n) / max(tau * sr, 1e-6))
    out = x * env
    for i, d in enumerate(refl):
        g = 0.5 * (0.6 ** i)
        j = int(d * sr)
        if 0 < j < n:
            out[j:] += out[:n - j] * g
    return out


def gen_rifle(rng, v, dur):
    """玩家步枪枪声: 瞬态爆裂 + 枪体中频共振 + 低频下扫 + 很短的室内尾音."""
    n = int(round(dur * SR))
    out = np.zeros(n)
    jit = float(rng.uniform(-0.06, 0.06))

    # 1) 瞬态爆裂 (宽带噪声, 极短包络)
    tl = float(rng.uniform(0.005, 0.0075))
    m = int((tl * 7 + 0.02) * SR)
    crack = noise(rng, m)
    crack = filt(crack, "hp", [430.0, 580.0, 350.0][v], 0.7)
    crack = filt(crack, "lp", [14200.0, 11500.0, 15500.0][v], 0.8)
    crack = crack * burst_env(m, 0.0003, tl)
    out[:m] += crack * 1.0

    # 2) 枪体中频共振 (带通噪声)
    bf = [700.0, 880.0, 1040.0][v] + jit * 400.0
    m2 = int(0.14 * SR)
    body = noise(rng, m2)
    body = filt(body, "bp", bf, 2.4)
    body = body * burst_env(m2, 0.001, 0.030 + 0.004 * v)
    out[:m2] += body * 0.55

    # 3) 低频冲击: 150 -> 50Hz 快速下扫 + 一点底鼓
    m3 = int(0.28 * SR)
    thump = sweep(m3, 150.0 + 12.0 * v + jit * 60.0, 48.0)
    thump = thump * burst_env(m3, 0.0012, [0.085, 0.068, 0.100][v])
    out[:m3] += thump * 0.85
    sub = np.sin(2 * math.pi * 62.0 * np.arange(m3) / SR) * burst_env(m3, 0.002, 0.10)
    out[:m3] += sub * 0.22

    # 4) 短室内尾音
    tail = _reverb_tail(rng, int(0.42 * SR), [0.058, 0.076, 0.092][v],
                        [480.0, 640.0, 390.0][v], [5600.0, 4600.0, 6200.0][v],
                        refl=((0.011, 0.023, 0.036), (0.009, 0.019, 0.031),
                              (0.014, 0.028, 0.044))[v])
    d = int(0.009 * SR)
    out[d:d + len(tail)] += tail * 0.30

    out = saturate(out, 1.8)
    return fade_out(out, 28.0)


def gen_rifle_far(rng, v, dur):
    """敌人步枪枪声: 更远更空, 明显仓库混响尾音."""
    n = int(round(dur * SR))
    out = np.zeros(n)
    jit = float(rng.uniform(-0.08, 0.08))

    # 1) 远距离瞬态 (高频被空气吸收)
    tl = float(rng.uniform(0.010, 0.014))
    m = int((tl * 7 + 0.02) * SR)
    crack = noise(rng, m)
    crack = filt(crack, "hp", [330.0, 290.0, 390.0][v], 0.7)
    crack = filt(crack, "lp", [6400.0, 4200.0, 7400.0][v], 0.8)
    crack = crack * burst_env(m, 0.0004, tl)
    out[:m] += crack * 0.72

    # 2) 枪体中频 (更闷, 稍长)
    bf = [560.0, 440.0, 670.0][v] + jit * 250.0
    m2 = int(0.22 * SR)
    body = noise(rng, m2)
    body = filt(body, "bp", bf, 1.9)
    body = body * burst_env(m2, 0.0015, [0.038, 0.056, 0.046][v])
    out[:m2] += body * 0.40

    # 3) 低频冲击 (距离衰减后仍有分量)
    m3 = int(0.34 * SR)
    thump = sweep(m3, 130.0 + 10.0 * v + jit * 50.0, 44.0)
    thump = thump * burst_env(m3, 0.0018, [0.085, 0.130, 0.105][v])
    out[:m3] += thump * 0.52

    # 4) 仓库混响尾: 早期反射 (平行墙颤动回声) + 扩散尾
    tail = _reverb_tail(rng, int(0.80 * SR), [0.165, 0.245, 0.200][v], 200.0,
                        [3700.0, 2500.0, 3050.0][v],
                        refl=((0.024, 0.047, 0.073, 0.104, 0.151),
                              (0.019, 0.038, 0.061, 0.089, 0.128),
                              (0.028, 0.053, 0.082, 0.117, 0.166))[v])
    d = int(0.016 * SR)
    out[d:d + len(tail)] += tail * 0.46

    # 5) 远处整体再压一层低通, 做出 '空' 的听感
    out = filt(out, "lp", [7400.0, 5300.0, 8800.0][v], 0.7)
    out = saturate(out, 1.4)
    return fade_out(out, 35.0)


# ======================================================================
#  武器操作音
# ======================================================================
def gen_dry_fire(rng, v, dur):
    """空仓击发: 短促金属咔哒."""
    n = int(round(dur * SR))
    out = np.zeros(n)
    fr = [2450.0 + 90 * v, 3780.0 + 140 * v, 5240.0 + 180 * v, 6900.0 + 220 * v]
    taus = [0.0095, 0.0068, 0.0050, 0.0038]
    amps = [1.0, 0.68, 0.42, 0.26]
    out += modes(n, fr, taus, amps, phase=rng.uniform(0, 2 * np.pi, 4))
    m = int(0.006 * SR)
    tick = noise(rng, m) * burst_env(m, 0.0002, 0.0012)
    out[:m] += tick * 0.75
    out += modes(n, [1780.0, 2620.0], [0.018, 0.012], [0.10, 0.07],
                 phase=rng.uniform(0, 2 * np.pi, 2))
    return fade_out(saturate(out, 1.5), 8.0)


def gen_mag_out(rng, v, dur):
    """卸弹匣: 塑料/金属摩擦 + 卡笋脱开 + 弹匣脱出."""
    n = int(round(dur * SR))
    out = np.zeros(n)
    # 摩擦
    m = int(0.11 * SR)
    fr = noise(rng, m)
    fr = filt(fr, "bp", 2100.0 + 260 * v, 1.2)
    env = np.exp(-np.arange(m) / (0.035 * SR))
    env[:6] *= np.linspace(0, 1, 6)
    out[:m] += fr * env * 0.55
    # 卡笋脱开 (金属咔哒)
    m2 = int(0.05 * SR)
    clack = modes(m2, [1180.0 + 40 * v, 1910.0 + 60 * v, 2860.0 + 90 * v],
                  [0.012, 0.009, 0.006], [1.0, 0.62, 0.36],
                  phase=rng.uniform(0, 2 * np.pi, 3))
    tk = noise(rng, m2) * burst_env(m2, 0.0002, 0.0018)
    clack = clack + tk * 0.6
    i0 = int(0.075 * SR)
    out[i0:i0 + m2] += clack * 0.8
    # 弹匣脱出下落 + 轻碰
    m3 = int(0.09 * SR)
    fall = sweep(m3, 300.0 + 30 * v, 120.0) * burst_env(m3, 0.001, 0.028)
    i1 = int(0.145 * SR)
    out[i1:i1 + m3] += fall * 0.55
    out[i1:i1 + m3] += noise(rng, m3) * burst_env(m3, 0.0008, 0.010) * 0.25
    return fade_out(out, 20.0)


def gen_mag_in(rng, v, dur):
    """插弹匣: 插入滑动 + 到位咔哒."""
    n = int(round(dur * SR))
    out = np.zeros(n)
    m = int(0.13 * SR)
    fr = noise(rng, m)
    fr = filt(fr, "bp", 1650.0 + 220 * v, 1.1)
    env = np.exp(-np.arange(m) / (0.05 * SR))
    env[:8] *= np.linspace(0, 1, 8)
    out[:m] += fr * env * 0.5
    # 到位咔哒 (更亮)
    m2 = int(0.07 * SR)
    seat = modes(m2, [1820.0 + 70 * v, 3180.0 + 110 * v, 4420.0 + 150 * v],
                 [0.016, 0.012, 0.008], [1.0, 0.66, 0.4],
                 phase=rng.uniform(0, 2 * np.pi, 3))
    seat += noise(rng, m2) * burst_env(m2, 0.0002, 0.0022) * 0.7
    i0 = int(0.155 * SR)
    out[i0:i0 + m2] += seat * 0.85
    # 底部轻触
    m3 = int(0.05 * SR)
    bot = sweep(m3, 220.0, 90.0) * burst_env(m3, 0.001, 0.014)
    i1 = int(0.235 * SR)
    out[i1:i1 + m3] += bot * 0.35
    return fade_out(out, 20.0)


def gen_bolt_rack(rng, v, dur):
    """拉机柄上膛: 金属滑动 + 复进到位."""
    n = int(round(dur * SR))
    out = np.zeros(n)
    # 起手金属抓取声 (保证 <5ms 起音)
    m0 = int(0.006 * SR)
    grab = noise(rng, m0)
    grab = filt(grab, "bp", 4200.0 + 300 * v, 1.2)
    out[:m0] += grab * burst_env(m0, 0.0003, 0.0016) * 0.55
    # 拉开 (第一段)
    m = int(0.15 * SR)
    sl = noise(rng, m)
    sl = filt(sl, "bp", 3200.0 + 300 * v, 1.4)
    e = np.sin(np.pi * np.linspace(0, 1, m)) ** 0.9
    e[:6] *= np.linspace(0, 1, 6)
    out[:m] += sl * e * 0.5
    # 弹簧卡榫
    i0 = int(0.135 * SR)
    m2 = int(0.06 * SR)
    out[i0:i0 + m2] += modes(m2, [2050.0, 3120.0, 4600.0], [0.014, 0.010, 0.007],
                             [0.55, 0.38, 0.22], phase=rng.uniform(0, 2 * np.pi, 3))
    # 复进 (第二段, 更响)
    m3 = int(0.16 * SR)
    sl2 = noise(rng, m3)
    sl2 = filt(sl2, "bp", 3900.0 + 260 * v, 1.6)
    e2 = np.sin(np.pi * np.linspace(0, 1, m3)) ** 1.2
    i1 = int(0.165 * SR)
    out[i1:i1 + m3] += sl2 * e2 * 0.6
    # 到底咔哒
    i2 = int(0.268 * SR)
    m4 = int(0.055 * SR)
    cl = modes(m4, [1560.0 + 50 * v, 2680.0 + 80 * v, 3980.0 + 120 * v],
               [0.018, 0.013, 0.009], [0.85, 0.55, 0.32],
               phase=rng.uniform(0, 2 * np.pi, 3))
    cl += noise(rng, m4) * burst_env(m4, 0.0002, 0.002) * 0.55
    out[i2:i2 + m4] += cl * 0.8
    return fade_out(out, 22.0)


def gen_ads_in(rng, v, dur):
    """举枪/机瞄: 衣料摩擦 + 器械轻响."""
    n = int(round(dur * SR))
    out = np.zeros(n)
    m = int(0.11 * SR)
    cloth = noise(rng, m)
    cloth = filt(cloth, "hp", 2600.0 + 400 * v, 0.8)
    cloth = filt(cloth, "lp", 9500.0, 0.7)
    e = np.sin(np.pi * np.linspace(0, 1, m)) ** 0.8
    e[:8] *= np.linspace(0, 1, 8)
    out[:m] += cloth * e * 0.42
    # 瞄具/导轨轻响
    i0 = int(0.045 * SR)
    m2 = int(0.05 * SR)
    out[i0:i0 + m2] += modes(m2, [2680.0 + 120 * v, 3960.0 + 180 * v],
                             [0.014, 0.010], [0.34, 0.22],
                             phase=rng.uniform(0, 2 * np.pi, 2))
    # 身体动作低频
    m3 = int(0.09 * SR)
    low = noise(rng, m3)
    low = filt(low, "lp", 260.0, 0.9)
    out[:m3] += low * burst_env(m3, 0.004, 0.022) * 0.30
    return fade_out(out, 18.0)


# ======================================================================
#  移动音
# ======================================================================
def gen_footstep(rng, v, dur):
    """混凝土军靴脚步 (4 个变体)."""
    n = int(round(dur * SR))
    out = np.zeros(n)
    # 鞋跟瞬态
    m = int(0.03 * SR)
    heel = noise(rng, m)
    heel = filt(heel, "bp", 1700.0 + 320 * v, 1.1)
    heel = heel * burst_env(m, 0.0004, 0.006)
    out[:m] += heel * 0.42
    # 靴体低频闷响
    m2 = int(0.13 * SR)
    body = sweep(m2, 230.0 + 25 * v, 78.0 + 5 * v) * burst_env(m2, 0.001, 0.022)
    out[:m2] += body * 0.62
    thud = noise(rng, m2)
    thud = filt(thud, "lp", 420.0 + 60 * v, 0.9)
    thud = thud * burst_env(m2, 0.0008, 0.016)
    out[:m2] += thud * 0.5
    # 水泥砂砾摩擦
    m3 = int(0.07 * SR)
    grit = noise(rng, m3)
    grit = filt(grit, "bp", 4800.0 + 700 * v, 0.8)
    grit = grit * burst_env(m3, 0.002, 0.014)
    i0 = int(0.010 * SR)
    out[i0:i0 + m3] += grit * 0.26
    # 鞋底离地
    if v % 2 == 1:
        i1 = int(0.120 * SR)
        m4 = int(0.04 * SR)
        rel = noise(rng, m4)
        rel = filt(rel, "bp", 3200.0, 0.9)
        out[i1:i1 + m4] += rel * burst_env(m4, 0.001, 0.009) * 0.18
    return fade_out(out, 18.0)


def gen_land(rng, v, dur):
    """跳跃落地: 双脚重着地 + 装备碰撞."""
    n = int(round(dur * SR))
    out = np.zeros(n)
    for k, (g, dl) in enumerate(((0.95, 0.0), (0.55, 0.045))):
        m = int(0.12 * SR)
        body = sweep(m, 165.0 + 12 * v, 58.0) * burst_env(m, 0.0015, 0.040)
        i0 = int(dl * SR)
        out[i0:i0 + m] += body * g
        th = noise(rng, m)
        th = filt(th, "lp", 520.0, 0.9)
        out[i0:i0 + m] += th * burst_env(m, 0.001, 0.020) * 0.55 * g
        h = noise(rng, int(0.03 * SR))
        h = filt(h, "bp", 2000.0 + 400 * v, 1.1)
        out[i0:i0 + int(0.03 * SR)] += h * burst_env(int(0.03 * SR), 0.0004, 0.005) * 0.35 * g
    # 装备/挂件碰撞
    i1 = int(0.115 * SR)
    m2 = int(0.08 * SR)
    out[i1:i1 + m2] += modes(m2, [640.0 + 40 * v, 1420.0, 2380.0],
                             [0.022, 0.014, 0.009], [0.40, 0.24, 0.14],
                             phase=rng.uniform(0, 2 * np.pi, 3))
    # 鞋底擦地
    i2 = int(0.150 * SR)
    m3 = int(0.07 * SR)
    sc = noise(rng, m3)
    sc = filt(sc, "bp", 4200.0, 0.8)
    out[i2:i2 + m3] += sc * burst_env(m3, 0.003, 0.020) * 0.16
    return fade_out(out, 22.0)


# ======================================================================
#  命中音
# ======================================================================
def gen_impact_concrete(rng, v, dur):
    """子弹击中混凝土: 碎裂 + 灰尘 (v1/v2 带跳弹尖啸)."""
    n = int(round(dur * SR))
    out = np.zeros(n)
    # 主碎裂瞬态
    m = int(0.05 * SR)
    cr = noise(rng, m)
    cr = filt(cr, "bp", 2400.0 + 450 * v, 1.0)
    out[:m] += cr * burst_env(m, 0.0003, 0.010) * 0.6
    # 低频闷响
    m2 = int(0.1 * SR)
    th = sweep(m2, 210.0 + 20 * v, 88.0) * burst_env(m2, 0.001, 0.022)
    out[:m2] += th * 0.42
    # 碎屑颗粒
    n_ticks = 8 + 4 * v
    for i in range(n_ticks):
        t = 0.012 + rng.random() * 0.15
        mm = int(0.012 * SR)
        tick = noise(rng, mm)
        tick = filt(tick, "bp", 3200.0 + rng.random() * 5200.0, 1.4)
        g = 0.10 + 0.16 * rng.random()
        i0 = int(t * SR)
        out[i0:i0 + mm] += tick * burst_env(mm, 0.0003, 0.0022) * g
    # 跳弹尖啸 (变体 1/2)
    if v in (1, 2):
        i1 = int(0.020 * SR)
        m3 = int(0.27 * SR)
        f_hi = 3600.0 + 900.0 * v
        wh = sweep(m3, f_hi, 620.0 + 120 * v, vib=0.25, vib_hz=38.0)
        env = np.exp(-np.arange(m3) / (0.10 * SR))
        env[:10] *= np.linspace(0, 1, 10)
        out[i1:i1 + m3] += wh * env * 0.30
        # 二次弹跳
        i2 = int(0.185 * SR)
        m4 = int(0.14 * SR)
        wh2 = sweep(m4, 2400.0 - 300 * v, 520.0, vib=0.2, vib_hz=44.0)
        out[i2:i2 + m4] += wh2 * np.exp(-np.arange(m4) / (0.045 * SR)) * 0.16
    return fade_out(out, 25.0)


def gen_impact_metal(rng, v, dur):
    """子弹击中金属: 清脆 '叮' + 余振 (不谐和模态)."""
    n = int(round(dur * SR))
    out = np.zeros(n)
    fr = [520.0 + 40 * v, 1180.0 + 90 * v, 1740.0 + 130 * v,
          2630.0 + 170 * v, 3900.0 + 240 * v]
    taus = [0.30, 0.24, 0.19, 0.13, 0.085]
    amps = [0.85, 1.0, 0.72, 0.5, 0.33]
    out += modes(n, fr, taus, amps, phase=rng.uniform(0, 2 * np.pi, 5))
    # 起音脆响
    m = int(0.008 * SR)
    out[:m] += noise(rng, m) * burst_env(m, 0.0002, 0.0016) * 0.5
    # 高频余振
    out += modes(n, [3120.0 + 120 * v, 4680.0 + 200 * v], [0.10, 0.06], [0.26, 0.16],
                 phase=rng.uniform(0, 2 * np.pi, 2))
    # 金属板轻微震动噪声
    m2 = int(0.09 * SR)
    nz = noise(rng, m2)
    nz = filt(nz, "bp", 5200.0 + 400 * v, 1.6)
    out[:m2] += nz * burst_env(m2, 0.0008, 0.014) * 0.20
    return fade_out(out, 28.0)


def gen_impact_wood(rng, v, dur):
    """子弹击中木头: 闷响 + 木屑."""
    n = int(round(dur * SR))
    out = np.zeros(n)
    m = int(0.12 * SR)
    th = noise(rng, m)
    th = filt(th, "lp", 520.0 + 90 * v, 0.9)
    out[:m] += th * burst_env(m, 0.0008, 0.026) * 0.7
    body = sweep(m, 260.0 + 30 * v, 105.0) * burst_env(m, 0.001, 0.026)
    out[:m] += body * 0.45
    # 木板共振
    out += modes(n, [168.0 + 12 * v, 312.0 + 20 * v, 536.0 + 30 * v],
                 [0.055, 0.040, 0.028], [0.55, 0.35, 0.20],
                 phase=rng.uniform(0, 2 * np.pi, 3))
    # 木屑开裂
    for i in range(5 + 3 * v):
        t = 0.006 + rng.random() * 0.11
        mm = int(0.01 * SR)
        tk = noise(rng, mm)
        tk = filt(tk, "bp", 1800.0 + rng.random() * 4200.0, 1.5)
        i0 = int(t * SR)
        out[i0:i0 + mm] += tk * burst_env(mm, 0.0003, 0.002) * (0.08 + 0.14 * rng.random())
    return fade_out(out, 22.0)


def gen_impact_flesh(rng, v, dur):
    """子弹击中人体: 沉闷钝响."""
    n = int(round(dur * SR))
    out = np.zeros(n)
    m = int(0.1 * SR)
    th = noise(rng, m)
    th = filt(th, "lp", 420.0 + 60 * v, 0.9)
    out[:m] += th * burst_env(m, 0.0008, 0.022) * 0.85
    body = sweep(m, 132.0 + 16 * v, 62.0) * burst_env(m, 0.0012, 0.022)
    out[:m] += body * 0.55
    # 湿润感
    m2 = int(0.06 * SR)
    wet = noise(rng, m2)
    wet = filt(wet, "hp", 1200.0, 0.8)
    out[:m2] += wet * burst_env(m2, 0.0006, 0.010) * 0.20
    return fade_out(out, 20.0)


def gen_whiz(rng, v, dur):
    """子弹掠过耳边: 爆裂 + 呼啸下坠."""
    n = int(round(dur * SR))
    out = np.zeros(n)
    # 音爆
    m = int(0.012 * SR)
    crack = noise(rng, m)
    crack = filt(crack, "bp", 3600.0 + 700 * v, 1.2)
    out[:m] += crack * burst_env(m, 0.0002, 0.0022) * 0.7
    # 呼啸 (多普勒下坠)
    m2 = int(0.22 * SR)
    f_hi = 3200.0 + 700 * v
    f_lo = 780.0 + 160 * v
    wh = sweep(m2, f_hi, f_lo, vib=0.18, vib_hz=32.0 + 6 * v)
    e = np.exp(-np.arange(m2) / (0.075 * SR))
    e[:8] *= np.linspace(0, 1, 8)
    out[:m2] += wh * e * 0.42
    # 气流噪声
    m3 = int(0.2 * SR)
    nz = noise(rng, m3)
    nz = filt(nz, "bp", 2200.0 + 400 * v, 1.0)
    out[:m3] += nz * e[:m3] * 0.18
    return fade_out(out, 24.0)


def gen_shell(rng, v, dur):
    """弹壳落地: 黄铜在混凝土上弹跳."""
    n = int(round(dur * SR))
    out = np.zeros(n)
    times = [0.0015, 0.062, 0.121, 0.190][: 3 + (v % 2)]
    gains = [1.0 * [1.0, 0.78, 1.18][v], 0.66 * [1.0, 0.8, 1.2][v],
             0.42 * [1.0, 0.8, 1.2][v], 0.26 * [1.0, 0.8, 1.2][v]]
    for i, (t, g) in enumerate(zip(times, gains)):
        mm = int(0.09 * SR)
        sc = 1.0 + 0.065 * v
        fr = [2870.0 * sc, 4620.0 * sc, 6180.0 * sc]
        taus = [(0.040 - 0.006 * i) * (1.0 - 0.12 * v), (0.030 - 0.005 * i) * (1.0 - 0.12 * v),
                (0.022 - 0.004 * i) * (1.0 - 0.12 * v)]
        amp = [1.0, 0.6, 0.35]
        tk = modes(mm, fr, taus, amp, phase=rng.uniform(0, 2 * np.pi, 3))
        tk += noise(rng, mm) * burst_env(mm, 0.0002, 0.0014) * 0.55
        i0 = int(t * SR)
        out[i0:i0 + mm] += tk * g * 0.75
        if i == 0:
            body = sweep(mm, 420.0, 180.0) * burst_env(mm, 0.001, 0.014)
            out[i0:i0 + mm] += body * 0.30
    # 滚动摩擦
    i1 = int(0.215 * SR)
    m2 = int(0.09 * SR)
    roll = noise(rng, m2)
    roll = filt(roll, "bp", 3400.0, 1.0)
    out[i1:i1 + m2] += roll * np.exp(-np.arange(m2) / (0.03 * SR)) * 0.12
    return fade_out(out, 24.0)


# ======================================================================
#  UI / 玩家受击
# ======================================================================
def gen_hitmarker(rng, v, dur):
    """命中提示音: 干净短促 '嗒'."""
    n = int(round(dur * SR))
    out = np.zeros(n)
    out += modes(n, [1650.0 + 40 * v, 2420.0 + 60 * v], [0.011, 0.0075], [1.0, 0.55],
                 phase=rng.uniform(0, 2 * np.pi, 2))
    m = int(0.003 * SR)
    out[:m] += noise(rng, m) * burst_env(m, 0.0001, 0.0006) * 0.30
    return fade_out(out, 5.0)


def gen_kill_confirm(rng, v, dur):
    """击杀确认音: 比命中提示更低更沉."""
    n = int(round(dur * SR))
    out = np.zeros(n)
    out += modes(n, [620.0 + 20 * v, 930.0 + 30 * v, 1390.0 + 40 * v],
                 [0.050, 0.036, 0.024], [1.0, 0.66, 0.38],
                 phase=rng.uniform(0, 2 * np.pi, 3))
    m = int(0.004 * SR)
    out[:m] += noise(rng, m) * burst_env(m, 0.0002, 0.0009) * 0.22
    return fade_out(out, 10.0)


def gen_player_hit(rng, v, dur):
    """玩家受击: 低频钝响 + 轻微耳鸣."""
    n = int(round(dur * SR))
    out = np.zeros(n)
    m = int(0.14 * SR)
    th = noise(rng, m)
    th = filt(th, "lp", 330.0 + 40 * v, 0.9)
    out[:m] += th * burst_env(m, 0.0008, 0.030) * 0.9
    body = sweep(m, 104.0 + 8 * v, 52.0) * burst_env(m, 0.0012, 0.036)
    out[:m] += body * 0.6
    # 耳鸣 (高, 很轻, 慢起)
    t = np.arange(n) / SR
    ring_env = (1.0 - np.exp(-t / 0.020)) * np.exp(-t / 0.16)
    ring = np.sin(2 * math.pi * (3850.0 + 120 * v) * t) * ring_env
    ring += np.sin(2 * math.pi * (5150.0 + 160 * v) * t) * ring_env * 0.45
    out += ring * 0.045
    # 整体轻微低通 (耳压感)
    out = filt(out, "lp", 5200.0, 0.7)
    return fade_out(out, 25.0)


# ======================================================================
#  循环音 (立体声, 首尾无缝)
# ======================================================================
def _circ_noise(rng, n, kind, f0, q, sr=SR):
    """环形滤波噪声: 输出严格周期, 用于无缝循环."""
    x = noise(rng, n)
    return fft_filter(x, kind, f0, q, sr, circular=True)


def gen_amb_loop(rng, v=0, dur=10.0):
    """仓库环境底噪: 50/100Hz 嗡鸣 + 通风气流 + 偶发金属吱呀/滴水."""
    n = int(round(dur * SR))
    L = np.zeros(n)
    R = np.zeros(n)
    t = np.arange(n) / SR
    # 低频嗡鸣 (50/100Hz, 周期整除 10s)
    for ch, (buf, ph) in enumerate(((L, 0.0), (R, 0.7))):
        hum = (np.sin(2 * math.pi * 50.0 * t + ph) * 0.055
               + np.sin(2 * math.pi * 100.0 * t + ph * 1.3) * 0.038)
        # 缓慢起伏 (0.1/0.2/0.3 Hz -> 10s 内整数个周期)
        lfo = (1.0
               + 0.12 * np.sin(2 * math.pi * 0.1 * t + 0.5 + ch)
               + 0.07 * np.sin(2 * math.pi * 0.2 * t + 1.9)
               + 0.05 * np.sin(2 * math.pi * 0.3 * t + 3.1))
        buf += hum * lfo
    # 通风气流 (环形滤波, 低频轰鸣 + 少量高频气流)
    airL = filt(_circ_noise(rng, n, "lp", 420.0, 0.7), "hp", 45.0, 0.7, circular=True)
    hissL = _circ_noise(rng, n, "bp", 3600.0, 0.35)
    hissR = _circ_noise(rng, n, "bp", 3600.0, 0.35)
    airR = filt(_circ_noise(rng, n, "lp", 420.0, 0.7), "hp", 45.0, 0.7, circular=True)
    swp = 0.88 + 0.12 * np.sin(2 * math.pi * 0.1 * t)
    L += airL * 0.070 * swp + hissL * 0.022
    R += airR * 0.070 * swp + hissR * 0.022
    buf = np.vstack([L, R])
    # 偶发事件: 远处金属吱呀 / 滴水 / 远端撞击
    creaks = [(1.35, -0.5), (3.72, 0.45), (6.15, -0.25), (8.30, 0.6)]
    for i, (at, pan) in enumerate(creaks):
        d = 0.35 + 0.12 * i
        f0 = 240.0 + 70.0 * i
        nn = int(d * SR)
        tt = np.arange(nn) / SR
        bend = f0 * (1.0 + 0.22 * np.sin(2 * math.pi * (0.6 + 0.2 * i) * tt + i))
        ph = 2 * math.pi * np.cumsum(bend) / SR
        s = np.sin(ph)
        env = np.sin(np.pi * np.linspace(0, 1, nn)) ** 1.6
        nz = _circ_noise(rng, nn, "bp", f0 * 2.4, 3.0)
        sig = (s * 0.85 + nz * 0.25) * env * 0.075
        place(buf, sig, at, 1.0, pan)
    # 滴水
    drips = [(2.45, 0.3), (5.60, -0.6), (8.85, 0.15)]
    for i, (at, pan) in enumerate(drips):
        nn = int(0.30 * SR)
        tt = np.arange(nn) / SR
        f = 980.0 + 260.0 * i
        s = np.sin(2 * math.pi * (f * tt + 900.0 * tt * tt))
        env = np.exp(-tt / 0.035)
        nz = _circ_noise(rng, nn, "bp", f, 4.0)
        sig = (s * 0.8 + nz * 0.4) * env * 0.10
        place(buf, sig, at, 1.0, pan)
    # 远处一次钝响
    nn = int(0.6 * SR)
    tt = np.arange(nn) / SR
    thud = sweep(nn, 120.0, 55.0) * np.exp(-tt / 0.07)
    thud += _circ_noise(rng, nn, "lp", 300.0, 0.8) * np.exp(-tt / 0.05) * 0.4
    place(buf, thud * 0.06, 4.55, 1.0, 0.0)
    return buf.T


def gen_music_loop(rng, v=0, dur=16.0):
    """紧张感氛围: 低沉持续 drone, 缓慢起伏, 无旋律."""
    n = int(round(dur * SR))
    t = np.arange(n) / SR
    L = np.zeros(n)
    R = np.zeros(n)
    base = 55.0
    # (倍数, 幅度, 颤动深度, LFO 整数周期数/16)
    parts = [(1.0, 0.90, 0.30, 1), (1.5, 0.52, 0.22, 1), (2.0, 0.40, 0.16, 2),
             (3.0, 0.24, 0.11, 1), (4.0, 0.13, 0.08, 2), (6.0, 0.085, 0.05, 1),
             (8.0, 0.045, 0.035, 3)]
    for i, (mult, amp, depth, lfo_n) in enumerate(parts):
        f = base * mult
        fl = f                       # 左: 整数周期
        fr = f + 1.0 / 16.0          # 右: +0.0625Hz, 16s 内仍是整数周期
        lfo_f = lfo_n / 16.0
        ph = 0.37 * i
        envL = 1.0 + depth * np.sin(2 * math.pi * lfo_f * t + ph)
        envR = 1.0 + depth * np.sin(2 * math.pi * lfo_f * t + ph + 1.3)
        L += np.sin(2 * math.pi * fl * t + ph) * amp * envL
        R += np.sin(2 * math.pi * fr * t + ph + 0.6) * amp * envR
    # 整体极慢起伏 (16s 内整数周期)
    swell = 0.86 + 0.14 * np.sin(2 * math.pi * (1.0 / 16.0) * t + 0.9)
    L *= swell
    R *= swell
    # 低频空气噪声床 (环形滤波 -> 严格周期)
    airL = _circ_noise(rng, n, "lp", 220.0, 0.7)
    airR = _circ_noise(rng, n, "lp", 220.0, 0.7)
    airL = filt(airL, "hp", 40.0, 0.7, circular=True)
    airR = filt(airR, "hp", 40.0, 0.7, circular=True)
    L += airL * 0.05
    R += airR * 0.05
    # 极低的高频微光, 增加空间感
    sh = np.sin(2 * math.pi * 660.0 * t) * 0.012 * (0.5 + 0.5 * np.sin(2 * math.pi * (2 / 16.0) * t))
    L += sh
    R += np.sin(2 * math.pi * 660.0625 * t + 0.4) * 0.012 * (0.5 + 0.5 * np.sin(2 * math.pi * (2 / 16.0) * t + 0.8))
    return np.vstack([L, R]).T


# ======================================================================
#  文件清单
# ======================================================================
# (文件名, 组, 生成器, 组内变体序号, 时长, 目标 RMS dBFS)
SPECS = [
    ("rifle_shot_1.wav", "rifle", gen_rifle, 0, 0.62, -16.0),
    ("rifle_shot_2.wav", "rifle", gen_rifle, 1, 0.66, -16.0),
    ("rifle_shot_3.wav", "rifle", gen_rifle, 2, 0.58, -16.0),
    ("rifle_shot_far_1.wav", "rifle_far", gen_rifle_far, 0, 0.88, -22.0),
    ("rifle_shot_far_2.wav", "rifle_far", gen_rifle_far, 1, 0.94, -22.0),
    ("rifle_shot_far_3.wav", "rifle_far", gen_rifle_far, 2, 0.98, -22.0),
    ("dry_fire.wav", "dry", gen_dry_fire, 0, 0.08, -27.0),
    ("mag_out.wav", "mag", gen_mag_out, 0, 0.25, -24.0),
    ("mag_in.wav", "mag", gen_mag_in, 0, 0.30, -24.0),
    ("bolt_rack.wav", "bolt", gen_bolt_rack, 0, 0.35, -22.0),
    ("ads_in.wav", "ads", gen_ads_in, 0, 0.15, -29.0),
    ("footstep_1.wav", "footstep", gen_footstep, 0, 0.20, -22.0),
    ("footstep_2.wav", "footstep", gen_footstep, 1, 0.20, -22.0),
    ("footstep_3.wav", "footstep", gen_footstep, 2, 0.20, -22.0),
    ("footstep_4.wav", "footstep", gen_footstep, 3, 0.20, -22.0),
    ("land.wav", "land", gen_land, 0, 0.25, -19.0),
    ("impact_concrete_1.wav", "concrete", gen_impact_concrete, 0, 0.35, -23.0),
    ("impact_concrete_2.wav", "concrete", gen_impact_concrete, 1, 0.35, -23.0),
    ("impact_concrete_3.wav", "concrete", gen_impact_concrete, 2, 0.35, -23.0),
    ("impact_metal_1.wav", "metal", gen_impact_metal, 0, 0.40, -23.0),
    ("impact_metal_2.wav", "metal", gen_impact_metal, 1, 0.40, -23.0),
    ("impact_metal_3.wav", "metal", gen_impact_metal, 2, 0.40, -23.0),
    ("impact_wood_1.wav", "wood", gen_impact_wood, 0, 0.25, -23.0),
    ("impact_wood_2.wav", "wood", gen_impact_wood, 1, 0.25, -23.0),
    ("impact_flesh_1.wav", "flesh", gen_impact_flesh, 0, 0.20, -23.0),
    ("impact_flesh_2.wav", "flesh", gen_impact_flesh, 1, 0.20, -23.0),
    ("whiz_1.wav", "whiz", gen_whiz, 0, 0.30, -25.0),
    ("whiz_2.wav", "whiz", gen_whiz, 1, 0.30, -25.0),
    ("whiz_3.wav", "whiz", gen_whiz, 2, 0.30, -25.0),
    ("shell_1.wav", "shell", gen_shell, 0, 0.35, -28.0),
    ("shell_2.wav", "shell", gen_shell, 1, 0.35, -28.0),
    ("shell_3.wav", "shell", gen_shell, 2, 0.35, -28.0),
    ("hitmarker.wav", "ui", gen_hitmarker, 0, 0.05, -25.0),
    ("kill_confirm.wav", "ui", gen_kill_confirm, 0, 0.12, -27.0),
    ("player_hit_1.wav", "player_hit", gen_player_hit, 0, 0.35, -18.0),
    ("player_hit_2.wav", "player_hit", gen_player_hit, 1, 0.35, -18.0),
    ("amb_warehouse_loop.wav", "loop", gen_amb_loop, 0, 10.0, -33.0),
    ("music_tension_loop.wav", "loop", gen_music_loop, 0, 16.0, -31.0),
]

LOOP_FILES = ("amb_warehouse_loop.wav", "music_tension_loop.wav")
TOL = 0.012


# ======================================================================
#  写入 / 读取
# ======================================================================
def write_wav(path, data, sr=SR):
    x = np.asarray(data, dtype=np.float64)
    if x.ndim == 1:
        x = x[:, None]
    peak = float(np.max(np.abs(x))) if x.size else 0.0
    if peak > PEAK_CAP:
        x = x * (PEAK_CAP / peak)
    q = np.clip(np.round(x * 32767.0), -32768.0, 32767.0).astype("<i2")
    with wave.open(path, "wb") as w:
        w.setnchannels(x.shape[1])
        w.setsampwidth(2)
        w.setframerate(sr)
        w.writeframes(q.tobytes())


def read_wav(path):
    with wave.open(path, "rb") as w:
        nch, sw, sr, nf = w.getnchannels(), w.getsampwidth(), w.getframerate(), w.getnframes()
        raw = w.readframes(nf)
    d = np.frombuffer(raw, dtype="<i2").astype(np.float64) / 32768.0
    return d.reshape(-1, nch), sr


def band_energy(x, sr, n_bands=32, fmin=50.0, fmax=16000.0):
    mono = x.mean(axis=1) if x.ndim == 2 else x
    n = len(mono)
    X = np.abs(np.fft.rfft(mono * np.hanning(n)))
    freqs = np.fft.rfftfreq(n, 1.0 / sr)
    edges = fmin * (fmax / fmin) ** (np.linspace(0, 1, n_bands + 1))
    e = np.zeros(n_bands)
    for i in range(n_bands):
        i0 = int(np.searchsorted(freqs, edges[i]))
        i1 = max(int(np.searchsorted(freqs, edges[i + 1])), i0 + 1)
        e[i] = X[i0:i1].sum()
    return e / (e.sum() + 1e-12)


def centroid(x, sr):
    mono = x.mean(axis=1) if x.ndim == 2 else x
    n = len(mono)
    X = np.abs(np.fft.rfft(mono * np.hanning(n)))
    f = np.fft.rfftfreq(n, 1.0 / sr)
    s = X.sum()
    return float((f * X).sum() / s) if s > 0 else 0.0


def onset_ms(x, sr):
    a = np.max(np.abs(x), axis=1) if x.ndim == 2 else np.abs(x)
    pk = float(a.max())
    if pk <= 0:
        return 0.0
    idx = int(np.argmax(a > 0.1 * pk))
    return 1000.0 * idx / sr


def circ_smooth_rms(ch, sr, smooth_ms=50.0):
    """环形移动 RMS (周期一致), 用于判断接缝处的电平台阶."""
    n = ch.shape[1]
    L = max(2, int(sr * smooth_ms / 1000.0))
    L = min(L, n)
    kernel = np.zeros(n)
    kernel[:L] = 1.0 / L
    K = np.fft.rfft(kernel)
    Y = np.fft.rfft(ch * ch, axis=1)
    e2 = np.fft.irfft(Y * K[None, :], n=n, axis=1)
    return np.sqrt(np.maximum(e2, 0.0))


def seam_report(x, sr, win_ms=10.0, smooth_ms=250.0):
    """循环首尾检查.

    注意: 纯 10ms 窗口 RMS 对低频内容 (50Hz 嗡鸣 / 55Hz drone) 本来就随相位起伏,
    不能单独当作'无缝'判据. 这里给出四个指标:
      rms_diff_db  - 头尾 10ms 原始 RMS 差 (参考值)
      env_diff_db  - 头尾 10ms 的 50ms 平滑包络差 (真正的'电平台阶')
      jump_ratio   - 接缝样本跳变 / 常规样本跳变 (<=1 表示无缝无爆音)
      spec_sim     - 头尾 10ms 频谱余弦相似度 (接近 1 表示音色连续)
    """
    ch = x.T if x.ndim == 2 else x[None, :]
    w = int(sr * win_ms / 1000.0)
    head = ch[:, :w]
    tail = ch[:, -w:]
    rh, rt = rms(head), rms(tail)
    rms_diff_db = abs(db(rh) - db(rt))
    diffs = np.abs(np.diff(ch, axis=1))
    typ = float(np.percentile(diffs, 95.0))
    jump = float(np.max(np.abs(ch[:, 0] - ch[:, -1])))
    env = circ_smooth_rms(ch, sr, smooth_ms)
    eh, et = rms(env[:, :w]), rms(env[:, -w:])
    env_diff_db = abs(db(eh) - db(et))
    bh = band_energy(head.T, sr, n_bands=16)
    bt = band_energy(tail.T, sr, n_bands=16)
    spec_sim = float(np.dot(bh, bt) / (np.linalg.norm(bh) * np.linalg.norm(bt) + 1e-12))
    return {
        "rms_diff_db": rms_diff_db,
        "env_diff_db": env_diff_db,
        "spec_sim": spec_sim,
        "jump": jump,
        "typ": typ,
        "jump_ratio": (jump / typ) if typ > 0 else 0.0,
        "head_rms": rh,
        "tail_rms": rt,
    }


# ======================================================================
#  拼图
# ======================================================================
CMAP_ANCHOR = np.array([
    [0.00, 0.00, 0.05],
    [0.22, 0.08, 0.36],
    [0.47, 0.28, 0.34],
    [0.74, 0.58, 0.22],
    [0.94, 0.86, 0.28],
    [1.00, 1.00, 0.72],
])


def cmap(t):
    t = np.clip(np.asarray(t, dtype=np.float64), 0.0, 1.0)
    pos = t * (len(CMAP_ANCHOR) - 1)
    i = np.clip(pos.astype(int), 0, len(CMAP_ANCHOR) - 2)
    f = (pos - i)[..., None]
    return CMAP_ANCHOR[i] * (1.0 - f) + CMAP_ANCHOR[i + 1] * f


def stft(x, sr, nfft=1024, hop=256):
    mono = x.mean(axis=1) if x.ndim == 2 else x
    n = len(mono)
    if n < nfft:
        mono = np.pad(mono, (0, nfft - n))
        n = nfft
    w = np.hanning(nfft)
    nfr = 1 + (n - nfft) // hop
    strides = (mono.strides[0] * hop, mono.strides[0])
    frames = np.lib.stride_tricks.as_strided(mono, shape=(nfr, nfft), strides=strides) * w
    return np.abs(np.fft.rfft(frames, axis=1)).T


def render_collage(entries, path):
    from PIL import Image, ImageDraw, ImageFont

    def font(size):
        for p in ("C:/Windows/Fonts/segoeui.ttf", "C:/Windows/Fonts/arial.ttf",
                  "C:/Windows/Fonts/verdana.ttf", "C:/Windows/Fonts/consola.ttf"):
            if os.path.exists(p):
                try:
                    return ImageFont.truetype(p, size)
                except Exception:
                    pass
        return ImageFont.load_default()

    f_title = font(22)
    f_name = font(14)
    f_meta = font(11)

    cols = 3
    bw, bh = 470, 196
    lab_h, wave_h, spec_h, gap = 20, 66, 92, 18
    margin = 16
    rows = (len(entries) + cols - 1) // cols
    W = cols * bw + (cols + 1) * margin
    H = 74 + rows * bh + 26
    img = Image.new("RGB", (W, H), (16, 18, 24))
    dr = ImageDraw.Draw(img)
    dr.text((margin, 16), "CQB Warehouse Demo - Audio Check (44.1kHz / 16bit PCM)",
            fill=(235, 238, 245), font=f_title)
    dr.text((margin, 44), "waveform (cyan) + log-frequency spectrogram  |  peak/RMS/centroid dBFS, Hz",
            fill=(150, 158, 172), font=f_meta)

    for idx, (name, x, sr, meta) in enumerate(entries):
        r, c = divmod(idx, cols)
        x0 = margin + c * (bw + margin)
        y0 = 74 + r * bh
        dr.text((x0, y0), name, fill=(238, 241, 248), font=f_name)
        dr.text((x0 + bw - 210, y0 + 3),
                "dur %.3fs  peak %.1f dB  cen %.0fHz" % (meta["dur"], meta["peak_db"], meta["cen"]),
                fill=(140, 148, 162), font=f_meta)

        wy = y0 + lab_h
        dr.rectangle([x0, wy, x0 + bw, wy + wave_h], fill=(22, 25, 32))
        dr.line([(x0, wy + wave_h // 2), (x0 + bw, wy + wave_h // 2)], fill=(56, 62, 74))
        mono = x.mean(axis=1) if x.ndim == 2 else x
        pk = max(float(np.max(np.abs(mono))), 1e-9)
        cols_idx = np.linspace(0, len(mono), bw + 1).astype(int)
        mins = np.minimum.reduceat(mono, cols_idx[:-1])
        maxs = np.maximum.reduceat(mono, cols_idx[:-1])
        for i in range(bw):
            y1 = wy + wave_h // 2 - (maxs[i] / pk) * (wave_h // 2 - 2)
            y2 = wy + wave_h // 2 - (mins[i] / pk) * (wave_h // 2 - 2)
            dr.line([(x0 + i, y1), (x0 + i, y2)], fill=(104, 214, 255))

        sy = wy + wave_h + 4
        S = stft(x, sr)
        fmax = min(sr / 2.0, 16000.0)
        fmin = 40.0
        Sdb = 20.0 * np.log10(S / (S.max() + 1e-12) + 1e-12)
        freqs = np.fft.rfftfreq(S.shape[0], 1.0 / sr)
        spec = np.zeros((spec_h, bw, 3), dtype=np.float64)
        for rr in range(spec_h):
            f_top = fmax * (fmin / fmax) ** (rr / spec_h)
            f_bot = fmax * (fmin / fmax) ** ((rr + 1) / spec_h)
            i0 = int(np.searchsorted(freqs, f_bot))
            i1 = max(int(np.searchsorted(freqs, f_top)), i0 + 1)
            row = Sdb[i0:i1, :].max(axis=0)
            fi = np.linspace(0, len(row) - 1, bw).astype(int)
            vals = row[fi]
            t = np.clip((vals + 72.0) / 72.0, 0.0, 1.0)
            spec[spec_h - 1 - rr] = cmap(t)
        img.paste(Image.fromarray((spec * 255).astype(np.uint8)), (x0, sy))
        dr.rectangle([x0, sy, x0 + bw, sy + spec_h], outline=(46, 50, 60))
        dr.text((x0 + 4, sy + spec_h + 2), "16k", fill=(110, 118, 130), font=f_meta)
        dr.text((x0 + bw - 34, sy + spec_h + 2), "40", fill=(110, 118, 130), font=f_meta)

    img.save(path)
    return path


# ======================================================================
#  主流程
# ======================================================================
def main():
    os.makedirs(OUT_DIR, exist_ok=True)
    os.makedirs(SHOT_DIR, exist_ok=True)
    errors = []
    entries = []
    rows = []

    for name, group, fn, vidx, dur, target_rms in SPECS:
        rng = rng_for(group, vidx)
        raw = fn(rng, vidx, dur)
        raw = np.asarray(raw, dtype=np.float64)
        if raw.ndim == 1:
            raw = raw[:, None]
        n_expect = int(round(dur * SR))
        if raw.shape[0] != n_expect:
            raw = np.pad(raw, ((0, max(0, n_expect - raw.shape[0])), (0, 0)),
                         mode="constant")[:n_expect]
        pk = float(np.max(np.abs(raw)))
        if pk > 0:
            raw = raw / pk * 0.9
        g = (10.0 ** (target_rms / 20.0)) / max(rms(raw), 1e-9)
        raw = raw * g
        pk2 = float(np.max(np.abs(raw)))
        if pk2 > PEAK_CAP:
            raw = raw * (PEAK_CAP / pk2)
        path = os.path.join(OUT_DIR, name)
        write_wav(path, raw, SR)

        x, sr = read_wav(path)
        dur_a = len(x) / sr
        pk_a = float(np.max(np.abs(x)))
        rms_a = rms(x)
        cen = centroid(x, sr)
        on = onset_ms(x, sr)
        nclip = int(np.sum(np.max(np.abs(x), axis=1) >= 32767.0 / 32768.0))
        is_loop = name in LOOP_FILES
        meta = {"dur": dur_a, "peak_db": db(pk_a), "rms_db": db(rms_a),
                "cen": cen, "onset": on, "clip": nclip}
        rows.append((name, meta))
        entries.append((name, x, sr, meta))

        # --- 断言 ---
        if pk_a > 10 ** (-1.0 / 20.0) + 1e-9:
            errors.append("%s: peak %.2f dBFS > -1 dBFS" % (name, db(pk_a)))
        if nclip > 0:
            errors.append("%s: %d clipped samples" % (name, nclip))
        if is_loop:
            if len(x) != int(round(dur * SR)):
                errors.append("%s: loop length %d != %d" % (name, len(x), int(round(dur * SR))))
        else:
            if abs(dur_a - dur) > TOL:
                errors.append("%s: duration %.4f not within %.3f of %.3f" % (name, dur_a, TOL, dur))
            if on > 5.0:
                errors.append("%s: onset %.2f ms > 5 ms" % (name, on))

    # --- 循环首尾无缝断言 ---
    loop_reports = []
    for name in LOOP_FILES:
        x, sr = read_wav(os.path.join(OUT_DIR, name))
        rep = seam_report(x, sr)
        loop_reports.append((name, rep))
        if rep["env_diff_db"] > 0.60:
            errors.append("%s: seam level step %.3f dB > 0.60 dB" % (name, rep["env_diff_db"]))
        if rep["jump_ratio"] > 2.0:
            errors.append("%s: seam jump ratio %.2f > 2.0 (click)" % (name, rep["jump_ratio"]))
        if rep["spec_sim"] < 0.90:
            errors.append("%s: head/tail spectral similarity %.3f < 0.90" % (name, rep["spec_sim"]))
        if rep["rms_diff_db"] > 3.0:
            errors.append("%s: head/tail 10ms RMS diff %.3f dB > 3.0 dB" % (name, rep["rms_diff_db"]))

    # --- 同组变体差异断言 ---
    groups = {}
    for name, group, fn, vidx, dur, tr in SPECS:
        groups.setdefault(group, []).append(name)
    var_tables = {}
    for group, names in groups.items():
        if len(names) < 2:
            continue
        vecs = []
        for nm in names:
            x, sr = read_wav(os.path.join(OUT_DIR, nm))
            vecs.append(band_energy(x, sr))
        d = np.zeros((len(names), len(names)))
        for i in range(len(names)):
            for j in range(len(names)):
                d[i, j] = float(np.sum(np.abs(vecs[i] - vecs[j]))) / 2.0
        var_tables[group] = (names, d)
        off = d[~np.eye(len(names), dtype=bool)]
        if float(off.min()) < 0.04:
            errors.append("%s: variant spectral distance too small (%.4f < 0.04)" % (group, off.min()))

    # --- 输出表格 ---
    print("")
    print("=" * 108)
    print("%-24s %8s %10s %10s %10s %9s" % ("file", "dur(s)", "peak(dBFS)", "rms(dBFS)", "cen(Hz)", "onset(ms)"))
    print("-" * 108)
    for name, m in rows:
        print("%-24s %8.3f %10.2f %10.2f %10.1f %9.2f"
              % (name, m["dur"], m["peak_db"], m["rms_db"], m["cen"], m["onset"]))
    print("=" * 108)

    print("")
    print("LOOP seam check (head/tail 10ms):")
    for name, rep in loop_reports:
        print("  %-24s samples=%d  head10ms_rms=%.5f tail10ms_rms=%.5f  raw_rms_diff=%.3f dB  "
              "env_step=%.4f dB  seam_jump=%.6f (typ %.6f, ratio %.2f)  spec_sim=%.4f"
              % (name, len(read_wav(os.path.join(OUT_DIR, name))[0]), rep["head_rms"], rep["tail_rms"],
                 rep["rms_diff_db"], rep["env_diff_db"], rep["jump"], rep["typ"],
                 rep["jump_ratio"], rep["spec_sim"]))

    print("")
    print("Variant spectral distance (L1 of normalized band energy, 0=identical, 1=opposite):")
    for group, (names, d) in var_tables.items():
        print("  %-10s min=%.3f  max=%.3f" % (group, float(d[~np.eye(len(names), dtype=bool)].min()),
                                              float(d[~np.eye(len(names), dtype=bool)].max())))
        print("      " + "  ".join("%s:%.3f" % (names[j][:12], d[i, j])
                                   for j in range(len(names)) for i in [0] if False))
        for i in range(len(names)):
            print("      %-22s " % names[i] + "  ".join("%.3f" % v for v in d[i]))

    # --- 拼图 ---
    png = render_collage(entries, SHOT_PNG)
    print("")
    print("collage: %s" % png)

    if errors:
        print("")
        print("ASSERTION FAILURES (%d):" % len(errors))
        for e in errors:
            print("  FAIL " + e)
        return 1
    print("")
    print("ALL ASSERTIONS PASSED")
    return 0


if __name__ == "__main__":
    sys.exit(main())
