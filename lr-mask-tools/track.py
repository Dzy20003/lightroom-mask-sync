"""Track one object across a burst with SAM 2.1 and emit LR hint coordinates.

Usage:
  python track.py --ref A.dng --point 0.4453,0.4047 --targets B.dng C.dng --out hints.txt

Output: hints.txt lines "<filename> x y" (normalized 0..1, same space as
Lightroom's Mask ReferencePoint), plus report.json and optional overlays.
"""
import argparse, json, os, sys, tempfile, shutil
from pathlib import Path

import numpy as np
import torch

CKPT = os.environ.get(
    "SAM2_CKPT",
    r"C:\Users\28013\Documents\deepseek-harness\项目\lr-mask-tools\ckpt\sam2.1_hiera_base_plus.pt",
)
CONFIG = "configs/sam2.1/sam2.1_hiera_b+.yaml"


def load_frame(path: Path):
    """Return an HxWx3 uint8 RGB array for a DNG/JPEG file.

    Half-size decode (~1500px) is preferred: the embedded preview is often only
    256px wide, which quantises the prompt to 0.4% of the frame.
    """
    suffix = path.suffix.lower()
    if suffix in (".dng", ".cr2", ".nef", ".arw", ".raf", ".orf", ".rw2"):
        import rawpy
        try:
            with rawpy.imread(str(path)) as raw:
                rgb = raw.postprocess(half_size=True, use_camera_wb=True, no_auto_bright=True)
            if rgb.shape[1] >= 800:
                return np.array(rgb)
        except Exception as exc:
            print(f"  ! half-size decode failed for {path.name}: {exc}")
        try:
            with rawpy.imread(str(path)) as raw:
                thumb = raw.extract_thumb()
                if thumb.format == rawpy.ThumbFormat.JPEG:
                    import io
                    from PIL import Image
                    return np.array(Image.open(io.BytesIO(thumb.data)).convert("RGB"))
                if thumb.format == rawpy.ThumbFormat.BITMAP:
                    return np.array(thumb.data)
        except Exception as exc:
            print(f"  ! thumbnail decode failed for {path.name}: {exc}")
        raise RuntimeError(f"cannot decode {path}")
    from PIL import Image
    return np.array(Image.open(path).convert("RGB"))


def centroid(mask):
    ys, xs = np.nonzero(mask)
    if len(xs) == 0:
        return None, 0
    return (float(xs.mean()), float(ys.mean())), len(xs)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--ref", required=True, help="reference frame (has the object mask)")
    ap.add_argument("--point", required=True, help="x,y normalized reference hint point")
    ap.add_argument("--targets", nargs="+", required=True)
    ap.add_argument("--out", default="hints.txt")
    ap.add_argument("--overlay-dir", default=None)
    args = ap.parse_args()

    ref = Path(args.ref).expanduser().resolve()
    targets = [Path(t).expanduser().resolve() for t in args.targets]
    all_files = [ref] + targets
    rx, ry = [float(v) for v in args.point.split(",")]

    device = "cuda" if torch.cuda.is_available() else "cpu"
    print(f"device={device} frames={len(all_files)}")

    # 1) extract frames to a temp jpeg dir (SAM2 video predictor wants jpegs)
    work = Path(tempfile.mkdtemp(prefix="lrmask_frames_"))
    from PIL import Image
    sizes = {}
    for i, f in enumerate(all_files):
        img = load_frame(f)
        sizes[f.name] = (img.shape[1], img.shape[0])
        Image.fromarray(img).save(work / f"{i:05d}.jpg", quality=92)
        print(f"  frame {i}: {f.name} {img.shape[1]}x{img.shape[0]}")

    from sam2.build_sam import build_sam2_video_predictor
    if not Path(CKPT).exists():
        sys.exit(f"checkpoint not found: {CKPT}")
    predictor = build_sam2_video_predictor(CONFIG, CKPT, device=device)
    state = predictor.init_state(video_path=str(work))

    w, h = sizes[ref.name]
    pt = np.array([[rx * w, ry * h]], dtype=np.float32)
    labels = np.array([1], dtype=np.int32)

    try:
        predictor.add_new_points_or_box(state, frame_idx=0, obj_id=0, points=pt, labels=labels)
    except TypeError:
        predictor.add_new_points(state, frame_idx=0, obj_id=0, points=pt, labels=labels)

    results = {}
    def run(reverse):
        for frame_idx, _obj_ids, logits in predictor.propagate_in_video(state, reverse=reverse):
            m = (logits[0, 0] > 0.0).cpu().numpy() if hasattr(logits, "cpu") else (logits[0, 0] > 0)
            c, area = centroid(m)
            results[frame_idx] = (c, area, m.shape)

    run(False)          # forward from ref
    run(True)           # backward from ref

    lines, report = [], []
    for i, f in enumerate(all_files):
        c, area, shape = results.get(i, (None, 0, None))
        if c is None:
            print(f"  !! {f.name}: empty mask, skipped")
            report.append({"file": f.name, "ok": False, "reason": "empty mask"})
            continue
        hh, ww = shape
        nx, ny = c[0] / ww, c[1] / hh
        ratio = area / float(ww * hh)
        print(f"  {f.name}: ({nx:.4f}, {ny:.4f})  area={ratio*100:.2f}%")
        report.append({"file": f.name, "ok": True, "x": round(nx, 6), "y": round(ny, 6), "area_pct": round(ratio * 100, 3)})
        if f != ref:
            lines.append(f"{f.name} {nx:.6f} {ny:.6f}")
        if args.overlay_dir:
            from PIL import ImageDraw
            od = Path(args.overlay_dir); od.mkdir(parents=True, exist_ok=True)
            im = Image.open(work / f"{i:05d}.jpg").convert("RGB")
            d = ImageDraw.Draw(im)
            r = max(im.size) * 0.02
            d.ellipse([c[0] - r, c[1] - r, c[0] + r, c[1] + r], outline=(255, 0, 0), width=6)
            d.text((10, 10), f"{f.name} ({nx:.3f},{ny:.3f})", fill=(255, 255, 0))
            im.save(od / f"{i:03d}_{f.stem}.png")

    Path(args.out).write_text("\n".join(lines) + "\n", encoding="utf-8")
    Path(args.out).with_suffix(".report.json").write_text(json.dumps(report, ensure_ascii=False, indent=1), encoding="utf-8")
    print(f"\nwrote {args.out} ({len(lines)} lines)")
    shutil.rmtree(work, ignore_errors=True)


if __name__ == "__main__":
    main()
