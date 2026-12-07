# -*- coding: utf-8 -*-
"""最终音效构建（全部真实录音，无合成）

源素材与下载地址（放到 tools/_dl2/ 下对应位置）：
  OGA CC0  qubodupImpact  -> 石头/金属/木头/血肉 弹着音
     https://opengameart.org/sites/default/files/qubodupImpact.7z
  OGA CC-BY 3.0 (Michel Baradari, apollo-music.de) -> 霰弹枪开火、弹壳落地、跳弹呼啸
     https://opengameart.org/sites/default/files/shots.7z
  OGA CC0  silencer.wav   -> 消音器枪声
     https://opengameart.org/sites/default/files/silencer.wav
  Mixkit Free License    -> 脚步声
     https://assets.mixkit.co/active_storage/sfx/{id}/{id}.wav

依赖：pip install soundfile numpy（只做解码/裁切，不产生任何声音）
"""
import numpy as np, soundfile as sf, os

OUT = 'game/assets/audio'
QB  = 'tools/_dl2/ex/impact/qubodupImpact/'
SH  = 'tools/_dl2/ex/shots/shots/'

def load(path):
    x, sr = sf.read(path, always_2d=True)
    return x.mean(axis=1), sr

def variant(src, out, f=1.0, maxlen=1.0, head=0.0, peak=0.95, fade=0.03):
    """f: 变速系数(>1 更高更短)；head: 起点秒"""
    mono, sr = load(src)
    a = int(head*sr)
    seg = mono[a:]
    if f != 1.0:
        n_out = int(len(seg)/f)
        idx = np.clip((np.arange(n_out)*f).astype(np.int64), 0, len(seg)-1)
        seg = seg[idx]
    seg = seg[:int(maxlen*sr)]
    if len(seg) < 64:
        return
    fo = int(fade*sr)
    if fo > 1 and len(seg) > fo*2:
        seg[-fo:] *= np.linspace(1, 0, fo)
    seg = seg/np.abs(seg).max()*peak
    sf.write(os.path.join(OUT, out), seg, sr, subtype='PCM_16')
    print('  %-26s %.2fs  (源 %s f=%.2f)' % (out, len(seg)/sr, os.path.basename(src), f))

print('[弹着音] qubodup CC0')
variant(QB+'qubodupImpactStone.flac', 'impact_concrete_1.wav', 1.00, 0.55)
variant(QB+'qubodupImpactStone.flac', 'impact_concrete_2.wav', 0.93, 0.55)
variant(QB+'qubodupImpactStone.flac', 'impact_concrete_3.wav', 1.07, 0.55)
variant(QB+'qubodupImpactMetal.flac',  'impact_metal_1.wav',   1.00, 0.55)
variant(QB+'qubodupImpactMetal.flac',  'impact_metal_2.wav',   0.92, 0.55)
variant(QB+'qubodupImpactMetal.flac',  'impact_metal_3.wav',   1.08, 0.55)
variant(QB+'qubodupImpactWood.flac',   'impact_wood_1.wav',    1.00, 0.55)
variant(QB+'qubodupImpactWood.flac',   'impact_wood_2.wav',    0.94, 0.55)
variant(QB+'qubodupImpactMeat01.flac', 'impact_flesh_1.wav',   1.00, 0.55)
variant(QB+'qubodupImpactMeat02.flac', 'impact_flesh_2.wav',   0.96, 0.55)

print('[落地] 混凝土重摔')
variant(QB+'qubodupImpactStone.flac', 'land.wav', 0.80, 0.60, peak=0.95)

print('[枪声] 霰弹枪实录（当突击步枪主枪声）')
variant(SH+'shotgun.wav', 'rifle_shot_1.wav', 1.0, 0.55, peak=0.95, fade=0.05)

print('[弹壳落地 / 跳弹呼啸] CC-BY 3.0')
variant(SH+'pistol.wav', 'shell_1.wav', 1.00, 0.60)
variant(SH+'pistol.wav', 'shell_2.wav', 0.92, 0.60)
variant(SH+'pistol.wav', 'shell_3.wav', 1.08, 0.60)
variant(SH+'rifle.wav',  'whiz_1.wav',  1.00, 0.55)
variant(SH+'rifle.wav',  'whiz_2.wav',  0.94, 0.55)
variant(SH+'rifle.wav',  'whiz_3.wav',  1.06, 0.55)
