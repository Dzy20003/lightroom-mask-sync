# -*- coding: utf-8 -*-
import sys, numpy as np
from pathlib import Path
ROOT = Path(r"C:\Users\28013\Documents\deepseek-harness\项目\lrmask\lr-mask-tools")
sys.path.insert(0, str(ROOT))
from track_frames import load, CKPT, CONFIG
from sam2.build_sam import build_sam2
from sam2.sam2_image_predictor import SAM2ImagePredictor
frames = Path(r"C:\Users\28013\AppData\Local\Temp\lrmask_frames")
pred = SAM2ImagePredictor(build_sam2(CONFIG, str(CKPT), device="cuda"))
for name, pt in [("DSC_0038",(0.4633,0.4112)), ("DSC_0038",(0.4550,0.3679)), ("DSC_0040",(0.4595,0.3721))]:
    im = load(frames / f"{name}.jpg"); w,h = im.size
    pred.set_image(np.array(im))
    P = np.array([[pt[0]*w, pt[1]*h]], np.float32)
    ms, sc, _ = pred.predict(point_coords=P, point_labels=np.array([1]), multimask_output=True)
    parts=[]
    for m,s in zip(ms,sc):
        ys,xs = np.nonzero(m)
        parts.append(f"a={m.mean()*100:.2f}% s={float(s):.3f}")
    print(name, pt, parts)
