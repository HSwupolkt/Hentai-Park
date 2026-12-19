#!/usr/bin/env python3
"""从选定的极简夜读小猫头鹰图（assets/branding/app_icon_source.png）生成 Fork 的 Android 启动图标。

输出：
- mipmap-{mdpi..xxxhdpi}/ic_launcher.png            传统方形图标（API 24–25 回退），直接使用选定原图
- mipmap-{mdpi..xxxhdpi}/ic_launcher_foreground.png 自适应图标前景层：原图等比缩放到 108dp 画布的中央 72dp 可见区，不拉伸、不改动图形
- mipmap-{mdpi..xxxhdpi}/ic_launcher_mono.png       主题单色图标层（白色 alpha 蒙版：身体与瞳孔保留，眼睛/喙/书镂空）
- assets/branding/app_icon.png                      1024 像素品牌图标

运行前安装 Pillow 与 opencv-python。
"""
from pathlib import Path
import shutil
import numpy as np
from PIL import Image
import cv2

ROOT = Path(__file__).resolve().parent.parent
SRC = ROOT / "assets/branding/app_icon_source.png"
RES = ROOT / "clients/android/app/src/main/res"

# 取色自选定候选 C2_夜读小猫头鹰_极简乙
BACKGROUND = (103, 163, 214)  # #67A3D6 天蓝背景
OWL = (79, 50, 73)            # #4F3249 深茄紫
ACCENT = (242, 194, 101)      # #F2C265 柔金黄

# 自适应图标 108dp 画布，Android 实际可见区是中央 72dp（外层 18dp 为出血）。
# 把 1536 原图等比缩放到 72dp 正方形放在 (18dp, 18dp)：可见区域所见即原图本身，无拉伸、无补边。
MASTER = 1536
VISIBLE_DP = 72
INSET_DP = 18


def classify():
    img = Image.open(SRC).convert("RGB")
    if img.size != (MASTER, MASTER):
        img = img.resize((MASTER, MASTER), Image.Resampling.LANCZOS)
    a = np.asarray(img).astype(np.float32)
    cols = np.array([BACKGROUND, OWL, ACCENT], dtype=np.float32)
    dist = ((a[:, :, None, :] - cols[None, None, :, :]) ** 2).sum(axis=3)
    labels = dist.argmin(axis=2).astype(np.uint8)
    labels = cv2.medianBlur(labels, 5)
    return labels


def master_canvas(art_rgba):
    """画布 108dp（1536px）：把 72dp 原图（1024px）等比放在中央 (18dp, 18dp)，其余透明。"""
    side = round(MASTER * VISIBLE_DP / 108)
    inset = round(MASTER * INSET_DP / 108)
    scaled = Image.fromarray(art_rgba, "RGBA").resize((side, side), Image.Resampling.LANCZOS)
    canvas = Image.new("RGBA", (MASTER, MASTER), (0, 0, 0, 0))
    canvas.alpha_composite(scaled, (inset, inset))
    return canvas


def save_densities(master, name, folder=None):
    for density, size in (("mdpi", 48), ("hdpi", 72), ("xhdpi", 96), ("xxhdpi", 144), ("xxxhdpi", 192)):
        # 自适应图层按 108dp 画布：mdpi 108px，其余按 density
        px = round(size / 48 * 108)
        out = (RES / folder if folder else RES / f"mipmap-{density}") / f"{name}.png"
        out.parent.mkdir(parents=True, exist_ok=True)
        master.resize((px, px), Image.Resampling.LANCZOS).save(out)


def main():
    source = Image.open(SRC).convert("RGB")
    if source.size != (MASTER, MASTER):
        source = source.resize((MASTER, MASTER), Image.Resampling.LANCZOS)
    labels = classify()

    # 前景层：原始图像像素直接等比缩放进中央 72dp 可见区，不重绘、不拉伸、不补边。
    fg_rgba = np.zeros((MASTER, MASTER, 4), np.uint8)
    fg_rgba[:, :, :3] = np.asarray(source)
    fg_rgba[:, :, 3] = 255
    fg_master = master_canvas(fg_rgba)
    save_densities(fg_master, "ic_launcher_foreground")

    mono = np.zeros((MASTER, MASTER, 4), np.uint8)
    mono[:, :, 0], mono[:, :, 1], mono[:, :, 2] = 255, 255, 255
    mono[:, :, 3] = np.where(labels == 1, 255, 0).astype(np.uint8)
    mono_master = master_canvas(mono)
    save_densities(mono_master, "ic_launcher_mono")

    # 传统方形图标与品牌图直接使用选定候选原图。
    for density, size in (("mdpi", 48), ("hdpi", 72), ("xhdpi", 96), ("xxhdpi", 144), ("xxxhdpi", 192)):
        source.resize((size, size), Image.Resampling.LANCZOS).save(RES / f"mipmap-{density}" / "ic_launcher.png")
    source.resize((1024, 1024), Image.Resampling.LANCZOS).save(ROOT / "assets/branding/app_icon.png")

    # 自适应图标背景色与图层引用
    (RES / "drawable/ic_launcher_bg.xml").write_text(
        '<?xml version="1.0" encoding="utf-8"?>\n'
        '<shape xmlns:android="http://schemas.android.com/apk/res/android">\n'
        '    <solid android:color="#FF67A3D6"/>\n'
        '</shape>\n', encoding="utf-8", newline="\n")
    (RES / "mipmap-anydpi-v26/ic_launcher.xml").write_text(
        '<?xml version="1.0" encoding="utf-8"?>\n'
        '<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">\n'
        '    <background android:drawable="@drawable/ic_launcher_bg"/>\n'
        '    <foreground android:drawable="@mipmap/ic_launcher_foreground"/>\n'
        '    <monochrome android:drawable="@mipmap/ic_launcher_mono"/>\n'
        '</adaptive-icon>\n', encoding="utf-8", newline="\n")
    old_mono = RES / "drawable/ic_launcher_mono.xml"
    if old_mono.exists():
        old_mono.unlink()
    print("Fork 图标已生成。")


if __name__ == "__main__":
    main()