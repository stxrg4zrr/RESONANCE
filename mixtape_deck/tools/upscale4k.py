"""
upscale4k.py - simple AI image enhancer that upscales pictures to 4K (3840x2160).

Install:
    pip install opencv-contrib-python numpy

Get a model (pick one, put the .pb file next to this script):
    EDSR_x4.pb    best quality, slow      (Saafke/EDSR_Tensorflow on GitHub)
    FSRCNN_x4.pb  fast, decent quality    (Saafke/FSRCNN_Tensorflow on GitHub)
    ESPCN_x4.pb   fastest                 (fannymonori/TF-ESPCN on GitHub)

Usage (command line):
    python upscale4k.py input.jpg output.png --model EDSR_x4.pb

Usage (as a module):
    from upscale4k import enhance_to_4k
    enhance_to_4k("photo.jpg", "photo_4k.png", model_path="EDSR_x4.pb")

Without a model file it falls back to Lanczos resize + sharpening (no AI).
"""
import argparse
import os

import cv2
import numpy as np

TARGET_W, TARGET_H = 3840, 2160


def _load_sr(model_path):
    """Load a dnn_superres model; the name and scale come from the filename."""
    name = os.path.basename(model_path).split("_")[0].lower()  # edsr / fsrcnn / espcn
    scale = int(os.path.splitext(model_path)[0][-1])  # ...x4 -> 4
    sr = cv2.dnn_superres.DnnSuperResImpl_create()
    sr.readModel(model_path)
    sr.setModel(name, scale)
    return sr


def _fit_to_4k(img, keep_aspect=True):
    """Resize to 4K. Keeps aspect ratio and pads with black bars if needed."""
    h, w = img.shape[:2]
    if not keep_aspect:
        return cv2.resize(img, (TARGET_W, TARGET_H), interpolation=cv2.INTER_LANCZOS4)
    scale = min(TARGET_W / w, TARGET_H / h)
    nw, nh = int(round(w * scale)), int(round(h * scale))
    interp = cv2.INTER_LANCZOS4 if scale > 1 else cv2.INTER_AREA
    resized = cv2.resize(img, (nw, nh), interpolation=interp)
    canvas = np.zeros((TARGET_H, TARGET_W, 3), dtype=np.uint8)
    y, x = (TARGET_H - nh) // 2, (TARGET_W - nw) // 2
    canvas[y:y + nh, x:x + nw] = resized
    return canvas


def _sharpen(img, amount=0.5):
    blur = cv2.GaussianBlur(img, (0, 0), 2)
    return cv2.addWeighted(img, 1 + amount, blur, -amount, 0)


def enhance_to_4k(src, dst, model_path=None, keep_aspect=True, max_input_side=1000):
    img = cv2.imread(src, cv2.IMREAD_COLOR)
    if img is None:
        raise FileNotFoundError(f"Could not read image: {src}")

    if model_path and os.path.exists(model_path):
        # AI models are heavy, so shrink very large inputs before the AI pass.
        h, w = img.shape[:2]
        if max(h, w) > max_input_side:
            s = max_input_side / max(h, w)
            img = cv2.resize(img, (int(w * s), int(h * s)), interpolation=cv2.INTER_AREA)
        print("Running AI upscale...")
        img = _load_sr(model_path).upsample(img)
    else:
        print("No model found, using Lanczos fallback (no AI).")

    out = _fit_to_4k(img, keep_aspect)
    out = _sharpen(out, 0.4)
    cv2.imwrite(dst, out)
    print(f"Saved {dst} ({out.shape[1]}x{out.shape[0]})")
    return dst


if __name__ == "__main__":
    p = argparse.ArgumentParser(description="Upscale an image to 4K with AI")
    p.add_argument("input")
    p.add_argument("output")
    p.add_argument("--model", default=None, help="path to EDSR/FSRCNN/ESPCN .pb file")
    p.add_argument("--stretch", action="store_true", help="ignore aspect ratio")
    a = p.parse_args()
    enhance_to_4k(a.input, a.output, a.model, keep_aspect=not a.stretch)
