#!/usr/bin/env python3
"""从选定的极简夜读小猫头鹰图（assets/branding/app_icon_source.png）生成 Fork 的 Android 启动图标。

输出：
- mipmap-{mdpi..xxxhdpi}/ic_launcher.png            传统方形图标（API 24–25 回退）
- mipmap-{mdpi..xxxhdpi}/ic_launcher_foreground.png 自适应图标前景层（透明底，左下探出并向外延伸，裁切不露直边）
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

# 自适应图标 108dp 画布上的排版（单位 dp / 源像素）：角色包围盒 65.4×66dp 居中安全区。
SCALE = 0.0528
OFFSET_X = 21.3
OFFSET_Y = 5.9
MASTER = 1536
EXTEND = 432  # 向左、向下各延伸的源像素，保证各厂商遮罩裁切处不露直线切边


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


def layer_rgba(mask, color):
    rgba = np.zeros((MASTER, MASTER, 4), np.uint8)
    rgba[:, :, 0], rgba[:, :, 1], rgba[:, :, 2] = color
    rgba[:, :, 3] = np.where(mask, 255, 0)
    return rgba


def extended_canvas(rgba):
    """向左与向下用边缘像素延展（源像素空间），避免直切边进入图标遮罩范围。"""
    h, w = rgba.shape[:2]
    ext = np.zeros((h + EXTEND, w + EXTEND, 4), np.uint8)
    ext[:h, EXTEND:EXTEND + w] = rgba
    ext[:h, :EXTEND] = np.repeat(ext[:h, EXTEND:EXTEND + 1], EXTEND, axis=1)
    ext[h:, :] = np.repeat(ext[h - 1:h, :], EXTEND, axis=0)
    return ext


def master_canvas(ext_rgba):
    px_per_dp = MASTER / 108.0
    factor = SCALE * px_per_dp
    ew = round(ext_rgba.shape[1] * factor)
    eh = round(ext_rgba.shape[0] * factor)
    scaled = Image.fromarray(ext_rgba, "RGBA").resize((ew, eh), Image.Resampling.LANCZOS)
    canvas = Image.new("RGBA", (MASTER, MASTER), (0, 0, 0, 0))
    x = round(OFFSET_X * px_per_dp - EXTEND * factor)
    y = round(OFFSET_Y * px_per_dp)
    canvas.alpha_composite(scaled, (x, y))
    return canvas


def save_densities(master, name, folder=None):
    for density, size in (("mdpi", 48), ("hdpi", 72), ("xhdpi", 96), ("xxhdpi", 144), ("xxxhdpi", 192)):
        # 自适应图层按 108dp 画布：mdpi 108px，其余按 density
        px = round(size / 48 * 108)
        out = (RES / folder if folder else RES / f"mipmap-{density}") / f"{name}.png"
        out.parent.mkdir(parents=True, exist_ok=True)
        master.resize((px, px), Image.Resampling.LANCZOS).save(out)


def main():
    labels = classify()
    owl_mask = labels == 1
    accent_mask = labels == 2
    # 原图左缘在耳下有一小段内凹（切边不连续），补成连续的身体左缘，向左延伸时不产生横向缝隙。
    left_bleed = np.zeros((MASTER, MASTER), bool)
    left_bleed[300:1100, 0:44] = True
    character = owl_mask | accent_mask | left_bleed

    fg_rgba = np.zeros((MASTER, MASTER, 4), np.uint8)
    fg_rgba[character] = (*OWL, 255)
    fg_rgba[accent_mask] = (*ACCENT, 255)
    fg_master = master_canvas(extended_canvas(fg_rgba))
    save_densities(fg_master, "ic_launcher_foreground")

    mono_rgba = layer_rgba(owl_mask | left_bleed, (255, 255, 255))
    mono_master = master_canvas(extended_canvas(mono_rgba))
    save_densities(mono_master, "ic_launcher_mono")

    # 传统方形图标与品牌图直接使用选定候选原图。
    source = Image.open(SRC).convert("RGB")
    if source.size != (MASTER, MASTER):
        source = source.resize((MASTER, MASTER), Image.Resampling.LANCZOS)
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