import os, numpy as np, torch
from PIL import Image
from sam2.build_sam import build_sam2
from sam2.sam2_image_predictor import SAM2ImagePredictor

ckpt = os.path.join(os.path.dirname(__file__), "ckpt", "sam2.1_hiera_base_plus.pt")
cfg = "configs/sam2.1/sam2.1_hiera_b+.yaml"
f = os.path.join(os.environ["TEMP"], "lrmask_frames", "0000_测试DSC_0395.jpg")
im = np.array(Image.open(f).convert("RGB"))
h, w = im.shape[:2]
pt = np.array([[0.4375 * w, 0.480938 * h]], dtype=np.float32)
box = np.array([0.4282 * w, 0.4184 * h, 0.4499 * w, 0.5485 * h], dtype=np.float32)

pred = SAM2ImagePredictor(build_sam2(cfg, ckpt, device="cpu"))
pred.set_image(im)

def report(tag, masks, scores):
    for i, m in enumerate(masks):
        ys, xs = np.nonzero(m)
        if len(xs) == 0:
            print(f"  {tag} mask{i}: empty score={scores[i]:.3f}"); continue
        print(f"  {tag} mask{i}: area={len(xs)/(w*h)*100:.2f}%  centroid=({xs.mean()/w:.3f},{ys.mean()/h:.3f})  score={scores[i]:.3f}")

print("--- point only (multimask) ---")
masks, scores, _ = pred.predict(point_coords=pt, point_labels=np.array([1]), multimask_output=True)
report("pt", masks, scores)

print("--- box only (multimask) ---")
masks, scores, _ = pred.predict(box=box, multimask_output=True)
report("box", masks, scores)

print("--- point + box (single) ---")
masks, scores, _ = pred.predict(point_coords=pt, point_labels=np.array([1]), box=box, multimask_output=False)
report("pt+box", masks, scores)
