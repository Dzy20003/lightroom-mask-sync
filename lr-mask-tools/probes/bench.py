import os, time, numpy as np, torch
from PIL import Image
from pathlib import Path
from sam2.build_sam import build_sam2
from sam2.sam2_image_predictor import SAM2ImagePredictor

FR = Path(os.environ["TEMP"]) / "lrmask_frames"
ckpt = os.path.join(os.path.dirname(__file__), "ckpt", "sam2.1_hiera_base_plus.pt")
cfg = "configs/sam2.1/sam2.1_hiera_b+.yaml"
frame = sorted(FR.glob("*.jpg"))[0]
im = Image.open(frame).convert("RGB")
if max(im.size) > 1600:
    k = 1600 / max(im.size)
    im = im.resize((round(im.size[0]*k), round(im.size[1]*k)), Image.LANCZOS)
arr = np.array(im)
w, h = im.size
pt = np.array([[0.4375*w, 0.4809*h]], np.float32)
labels = np.array([1], np.int32)

for dev in ("cpu", "cuda"):
    if dev == "cuda" and not torch.cuda.is_available():
        print("cuda unavailable"); continue
    t0 = time.time()
    pred = SAM2ImagePredictor(build_sam2(cfg, ckpt, device=dev))
    load = time.time() - t0
    pred.set_image(arr)
    t0 = time.time()
    n = 3
    for _ in range(n):
        pred.set_image(arr)
        pred.predict(point_coords=pt, point_labels=labels, multimask_output=False)
    per = (time.time() - t0) / n
    print(f"{dev}: model load {load:.2f}s | set_image+segment {per*1000:.0f} ms/frame")
