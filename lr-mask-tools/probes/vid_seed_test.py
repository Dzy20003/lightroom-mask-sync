# -*- coding: utf-8 -*-
import sys, numpy as np, torch, shutil, tempfile
from pathlib import Path
ROOT = Path(r"C:\Users\28013\Documents\deepseek-harness\项目\lrmask\lr-mask-tools")
sys.path.insert(0, str(ROOT))
from track_frames import load, CKPT, CONFIG
print("torch", torch.__version__, "cuda", torch.cuda.is_available())
from sam2.build_sam import build_sam2, build_sam2_video_predictor
from sam2.sam2_image_predictor import SAM2ImagePredictor

frames = Path(r"C:\Users\28013\AppData\Local\Temp\lrmask_frames")
names = ["DSC_0037", "DSC_0038", "DSC_0040", "DSC_0043"]
scratch = Path(tempfile.mkdtemp(prefix="lrmask_vt_"))
for i, n in enumerate(names):
    load(frames / f"{n}.jpg").save(scratch / f"{i:05d}.jpg", quality=95)

# good ref mask from DSC_0038 (ref frame index 1)
im = load(frames / "DSC_0038.jpg"); w, h = im.size
ip = SAM2ImagePredictor(build_sam2(CONFIG, str(CKPT), device="cuda"))
ip.set_image(np.array(im))
P = np.array([[0.455043*w, 0.367947*h]], np.float32)
ms, sc, _ = ip.predict(point_coords=P, point_labels=np.array([1]), multimask_output=True)
good = None
best = None
for m in ms:
    ys, xs = np.nonzero(m)
    if len(xs)==0: continue
    bw = (xs.max()-xs.min()+1)/w; bh=(ys.max()-ys.min()+1)/h
    if bw>=0.9 and bh>=0.9: continue
    a = int(m.sum())
    if best is None or a > best: best = a; good = m
print("good ref mask area", good.mean()*100)
ys, xs = np.nonzero(good)
box = [xs.min()/w, ys.min()/h, xs.max()/w, ys.max()/h]
print("bbox", box)

def run(mode):
    vp = build_sam2_video_predictor(CONFIG, str(CKPT), device="cuda")
    st = vp.init_state(video_path=str(scratch))
    if mode == "mask":
        vp.add_new_mask(st, frame_idx=1, obj_id=0, mask=good)
    elif mode == "box":
        vp.add_new_points_or_box(st, frame_idx=1, obj_id=0, box=np.array([box[0]*w, box[1]*h, box[2]*w, box[3]*h], np.float32))
    elif mode == "point":
        vp.add_new_points_or_box(st, frame_idx=1, obj_id=0,
            points=np.array([[0.455043*w, 0.367947*h]], np.float32), labels=np.array([1], np.int32))
    out = {}
    for rev in (False, True):
        for fi, ids, logits in vp.propagate_in_video(st, reverse=rev):
            for i, oid in enumerate(ids):
                mk = (logits[i,0] > 0).cpu().numpy()
                out.setdefault(fi, mk.mean()*100)
    print(mode, {names[k]: round(v,2) for k,v in sorted(out.items())})
    del vp, st

for mode in ["mask", "box", "point"]:
    run(mode)
shutil.rmtree(scratch, ignore_errors=True)
