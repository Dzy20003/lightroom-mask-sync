# -*- coding: utf-8 -*-
import sys, numpy as np
from pathlib import Path
ROOT = Path(r"C:\Users\28013\Documents\deepseek-harness\项目\lrmask\lr-mask-tools")
sys.path.insert(0, str(ROOT))
from track_frames import load, CKPT, CONFIG
from sam2.build_sam import build_sam2
from sam2.sam2_image_predictor import SAM2ImagePredictor

frames = Path(r"C:\Users\28013\AppData\Local\Temp\lrmask_frames")
pts = {"DSC_0038": (0.455043,0.367947), "DSC_0037": (0.4539,0.3644),
       "DSC_0040": (0.4578,0.3722), "DSC_0043": (0.4600,0.3717)}
pred = SAM2ImagePredictor(build_sam2(CONFIG, str(CKPT), device="cuda"))
for name, pt in pts.items():
    im = load(frames / f"{name}.jpg"); w,h = im.size
    pred.set_image(np.array(im))
    P = np.array([[pt[0]*w, pt[1]*h]], np.float32)
    masks, scores, low = pred.predict(point_coords=P, point_labels=np.array([1]), multimask_output=True)
    parts = []
    for i,(m,s) in enumerate(zip(masks,scores)):
        ys,xs = np.nonzero(m)
        parts.append(f"[{i}] a={m.mean()*100:.2f}% s={float(s):.3f} box=({xs.min()/w:.3f},{ys.min()/h:.3f},{xs.max()/w:.3f},{ys.max()/h:.3f})")
    print(name, " | ".join(parts))
