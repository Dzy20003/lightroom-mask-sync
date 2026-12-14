import os, shutil, tempfile, numpy as np, torch
from PIL import Image
from pathlib import Path
from sam2.build_sam import build_sam2_video_predictor

FR = Path(os.environ["TEMP"]) / "lrmask_frames"
ckpt = os.path.join(os.path.dirname(__file__), "ckpt", "sam2.1_hiera_base_plus.pt")
cfg = "configs/sam2.1/sam2.1_hiera_b+.yaml"
items = [p for p in sorted(FR.glob("*.jpg"))]
scratch = Path(tempfile.mkdtemp(prefix="exp_seq_"))
for i, p in enumerate(items):
    shutil.copyfile(p, scratch / f"{i}.jpg")

im = Image.open(items[0])
w, h = im.size
pt = np.array([[0.4375 * w, 0.480938 * h]], dtype=np.float32)
box = np.array([0.4282 * w, 0.4184 * h, 0.4499 * w, 0.5485 * h], dtype=np.float32)
labels = np.array([1], dtype=np.int32)

for tag, kw in (("point", dict(points=pt, labels=labels)), ("box", dict(box=box))):
    pred = build_sam2_video_predictor(cfg, ckpt, device="cpu")
    st = pred.init_state(video_path=str(scratch))
    pred.add_new_points_or_box(st, frame_idx=0, obj_id=0, **kw)
    for fi, ids, logits in pred.propagate_in_video(st, start_frame_idx=0, max_frame_num_to_track=1):
        m = (logits[0, 0] > 0).cpu().numpy()
        ys, xs = np.nonzero(m)
        print(f"{tag}: frame{fi} area={len(xs)/(m.size)*100:.2f}% centroid=({xs.mean()/m.shape[1]:.3f},{ys.mean()/m.shape[0]:.3f})")
shutil.rmtree(scratch, ignore_errors=True)
