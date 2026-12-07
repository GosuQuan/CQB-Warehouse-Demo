"""为贴图写入 Godot 导入配置（.import）。

无编辑器导入时，Godot 无法自动识别法线贴图，会把它当 sRGB 处理，导致光照方向错误。
这里显式指定：法线贴图 normal_map=1（线性 + 法线压缩），其余贴图 normal_map=2（禁用）。
用法: python tools/make_import_files.py
"""
import os

ROOT = os.path.normpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "game", "assets"))
NORMAL_HINTS = ("_nor_gl", "_normal", "_nor_", "_n.")

PARAMS = """compress/mode={mode}
compress/high_quality=false
compress/lossy_quality=0.7
compress/normal_map={normal}
compress/channel_pack=0
mipmaps/generate=true
mipmaps/limit=-1
roughness/mode=0
process/fix_alpha_border=true
process/premult_alpha=false
process/normal_map_invert_y=false
process/size_limit=0
detect_3d/compress_to=0
"""


def is_normal(name):
    low = name.lower()
    return any(h in low for h in NORMAL_HINTS)


def write_import(path):
    normal = 1 if is_normal(os.path.basename(path)) else 2
    lossless = path.lower().endswith(".png")
    params = PARAMS.format(mode=0 if lossless else 2, normal=normal)
    imp = path + ".import"
    head = ""
    if os.path.exists(imp):
        with open(imp, "r", encoding="utf-8") as f:
            txt = f.read()
        head = txt.split("[params]")[0]
    if not head:
        head = '[remap]\n\nimporter="texture"\ntype="CompressedTexture2D"\n\n'
    with open(imp, "w", encoding="utf-8", newline="\n") as f:
        f.write(head + "[params]\n\n" + params)
    return normal


def main():
    n = 0
    normals = 0
    for base, _dirs, files in os.walk(ROOT):
        if os.sep + "models" in base:
            continue  # glTF 自带贴图由 glTF 导入器处理
        for fn in files:
            if fn.lower().endswith((".jpg", ".jpeg", ".png")):
                if write_import(os.path.join(base, fn)) == 1:
                    normals += 1
                n += 1
    print("写入导入配置:", n, "个贴图，其中法线贴图", normals)


if __name__ == "__main__":
    main()
