"""Track one object across the frames exported by the Lightroom plug-in, then
write hints.txt for it.

Why frame-by-frame instead of SAM 2's video predictor: on these exported frames the
video predictor returned the whole wall (89%) for a point prompt and a stray blob
for a box prompt, while SAM2ImagePredictor on the same image and prompts was
correct (0.28%). So each frame is segmented with the previous frame's box+centroid
as its prompt.

Usage:
  python track_frames.py                       # reads refpoint.txt
  python track_frames.py --ref a.dng --point 0.4375,0.4809 --box x1,y1,x2,y2
"""
import argparse, json, os, sys
from pathlib import Path

import cv2
import numpy as np
import torch
from PIL import Image, ImageDraw

CKPT = Path(__file__).with_name("ckpt") / "sam2.1_hiera_base_plus.pt"
CONFIG = "configs/sam2.1/sam2.1_hiera_b+.yaml"
TEMP = Path(os.environ.get("TEMP", r"C:\Windows\Temp"))
FRAMES = TEMP / "lrmask_frames"
STATUS = TEMP / "lrmask_track_status.txt"
# hints.txt lives in the sibling plug-in folder. Resolve the real path so this also
# works when the script is started through the C:\lrmask junction.
DEFAULT_OUT = str(Path(__file__).resolve().parent.parent / "lr-mask-pilot.lrplugin" / "hints.txt")


def read_manifest(frames: Path):
    items = []
    for line in (frames / "manifest.txt").read_text(encoding="utf-8").splitlines():
        parts = line.split("\t")
        if parts and parts[0] == "SKIP":
            continue
        if len(parts) == 2:
            items.append((frames / parts[0], parts[1]))
    return items


def metrics(mask):
    h, w = mask.shape
    if not mask.any():
        return None
    ys, xs = np.nonzero(mask)
    dist = cv2.distanceTransform(mask.astype(np.uint8), cv2.DIST_L2, 5)
    _, _, _, loc = cv2.minMaxLoc(dist)
    return {
        "interior": (loc[0] / w, loc[1] / h),
        "centroid": (float(xs.mean()) / w, float(ys.mean()) / h),
        "bbox": (float(xs.min()) / w, float(ys.min()) / h, float(xs.max()) / w, float(ys.max()) / h),
        "area": len(xs) / float(w * h),
        "border": bool(mask[0].any() or mask[-1].any() or mask[:, 0].any() or mask[:, -1].any()),
    }


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--ref", default=None)
    ap.add_argument("--point", default=None)
    ap.add_argument("--box", default=None, help="x1,y1,x2,y2 normalized, optional")
    ap.add_argument("--frames", default=str(FRAMES))
    ap.add_argument("--out", default=DEFAULT_OUT)
    ap.add_argument("--overlay-dir", default=str(Path(__file__).parent / "review"))
    ap.add_argument("--min-area-ratio", type=float, default=0.35)
    args = ap.parse_args()

    frames = Path(args.frames)
    items = read_manifest(frames)
    if not items:
        sys.exit(f"no frames in {frames}; run 1 Export JPG frames first")

    rp = frames / "refpoint.txt"
    if not args.ref:
        args.ref = rp.read_text(encoding="utf-8").splitlines()[0].strip()
        print(f"ref from refpoint.txt: {args.ref}")
    if not args.point:
        lines = rp.read_text(encoding="utf-8").splitlines()
        args.point = lines[1].strip().replace(" ", ",")
        print(f"point from refpoint.txt: {args.point}")
        if not args.box and len(lines) >= 3 and lines[2].strip().count(",") == 3:
            raw = lines[2].strip()
            try:
                b = [float(v) for v in raw.split(",")]
            except ValueError:
                b = []
            # Guard against a garbled bbox: every value must be a fraction and the
            # rectangle must be non-degenerate, otherwise it is worse than no box.
            if len(b) == 4 and all(0.0 <= v <= 1.0 for v in b) and b[0] < b[2] and b[1] < b[3]:
                args.box = raw
                print(f"box from refpoint.txt: {args.box}")
            else:
                print(f"box from refpoint.txt IGNORED (out of range): {raw}")

    ref_idx = next((i for i, (_p, n) in enumerate(items) if Path(n).stem == Path(args.ref).stem), None)
    if ref_idx is None:
        sys.exit(f"reference {args.ref} not among exported frames")

    px, py_ = [float(v) for v in args.point.split(",")]
    seed_pt_norm = np.array([[px, py_]], dtype=np.float32)
    seed_box_norm = None
    if args.box:
        b = [float(v) for v in args.box.split(",")]
        seed_box_norm = np.array(b, dtype=np.float32)

    device = "cuda" if torch.cuda.is_available() else "cpu"
    print(f"device={device} frames={len(items)} ref_idx={ref_idx}")

    import shutil, tempfile

    WORK = 1600  # uniform working size

    def load(path):
        im = Image.open(path).convert("RGB")
        if max(im.size) > WORK:
            k = WORK / max(im.size)
            im = im.resize((max(1, round(im.size[0] * k)), max(1, round(im.size[1] * k))), Image.LANCZOS)
        return im

    def run_video(pt_norm, box_norm):
        """SAM 2 video predictor over uniformly sized frames. Returns {idx: metrics}."""
        scratch = Path(tempfile.mkdtemp(prefix="lrmask_seq_"))
        try:
            for i, (p, _n) in enumerate(items):
                load(p).save(scratch / f"{i:05d}.jpg", quality=95)
            ww, hh = load(items[ref_idx][0]).size
            from sam2.build_sam import build_sam2_video_predictor
            vp = build_sam2_video_predictor(CONFIG, str(CKPT), device=device)
            st = vp.init_state(video_path=str(scratch))
            pts = np.asarray(pt_norm, dtype=np.float32).reshape(-1, 2) * np.array([ww, hh], dtype=np.float32)
            kw = {"points": pts, "labels": np.ones(len(pts), dtype=np.int32)}
            if box_norm is not None:
                b = np.asarray(box_norm, dtype=np.float32)
                kw["box"] = np.array([b[0] * ww, b[1] * hh, b[2] * ww, b[3] * hh], dtype=np.float32)
            vp.add_new_points_or_box(st, frame_idx=ref_idx, obj_id=0, **kw)
            out = {}
            for reverse in (False, True):
                for fi, _ids, logits in vp.propagate_in_video(st, reverse=reverse):
                    m = (logits[0, 0] > 0.0).cpu().numpy()
                    met = metrics(m)
                    if met:
                        out[fi] = met
            return out
        finally:
            shutil.rmtree(scratch, ignore_errors=True)

    ref_met = None
    video_results = {}
    try:
        video_results = run_video(seed_pt_norm, seed_box_norm)
        print(f"video predictor: {len(video_results)}/{len(items)} frames masked")
    except Exception as exc:  # noqa: BLE001
        print(f"video predictor failed: {type(exc).__name__}: {exc}")

    from sam2.build_sam import build_sam2
    from sam2.sam2_image_predictor import SAM2ImagePredictor
    pred = SAM2ImagePredictor(build_sam2(CONFIG, str(CKPT), device=device))

    def segment(path, pt_norm, box_norm):
        """pt_norm/box_norm are normalized 0..1; returned mask is in working pixels."""
        im = load(path)
        ww, hh = im.size
        if np.asarray(im.convert("L")).std() < 3:
            # Lightroom occasionally exports a blank white frame; segmenting it
            # produces a plausible-looking but meaningless mask.
            print(f"  !! blank frame: {Path(path).name}")
            return np.zeros((hh, ww), dtype=bool)
        pred.set_image(np.array(im))
        kw = {"multimask_output": False}
        if pt_norm is not None:
            pts = np.asarray(pt_norm, dtype=np.float32).reshape(-1, 2)
            kw["point_coords"] = pts * np.array([ww, hh], dtype=np.float32)
            kw["point_labels"] = np.ones(len(pts), dtype=np.int32)
        if box_norm is not None:
            b = np.asarray(box_norm, dtype=np.float32)
            kw["box"] = np.array([b[0] * ww, b[1] * hh, b[2] * ww, b[3] * hh], dtype=np.float32)
        masks, _scores, _ = pred.predict(**kw)
        return masks[0].astype(bool)

    # reference mask: prefer the video predictor's answer for that frame
    ref_met = video_results.get(ref_idx)
    if ref_met is None:
        ref_met = metrics(segment(items[ref_idx][0], seed_pt_norm, seed_box_norm))
    if not ref_met:
        sys.exit("reference frame produced an empty mask")

    per_frame = {}

    # Prefer the video predictor's masks; fall back per frame only where it failed.
    for i, met in (video_results or {}).items():
        if met and met["area"] <= ref_met["area"] * 8:
            per_frame[i] = met

    # Template matching first: the subject can jump far between frames (y moved from
    # 0.35 to 0.58 in this burst), so a local chain cannot follow it, but the bird
    # still looks like itself.
    def template_prompt(i):
        ref_img = load(items[ref_idx][0])
        bw, bh = ref_img.size
        x1, y1, x2, y2 = ref_met["bbox"]
        pad = 0.35
        tb = (max(0, int((x1 - (x2 - x1) * pad) * bw)), max(0, int((y1 - (y2 - y1) * pad) * bh)),
              min(bw, int((x2 + (x2 - x1) * pad) * bw)), min(bh, int((y2 + (y2 - y1) * pad) * bh)))
        tpl = np.array(ref_img.crop(tb).convert("L"))
        img = np.array(load(items[i][0]))
        ih, iw = img.shape[:2]
        if tpl.shape[0] >= ih or tpl.shape[1] >= iw:
            return None
        res = cv2.matchTemplate(cv2.cvtColor(img, cv2.COLOR_RGB2GRAY), tpl, cv2.TM_CCOEFF_NORMED)
        _min, maxval, _minloc, maxloc = cv2.minMaxLoc(res)
        if maxval < 0.45:
            return None, maxval
        tw, th = tpl.shape[1] / iw, tpl.shape[0] / ih
        bx1, by1 = maxloc[0] / iw, maxloc[1] / ih
        box = np.array([bx1, by1, bx1 + tw, by1 + th], dtype=np.float32)
        pt = np.array([[bx1 + tw / 2, by1 + th / 2]], dtype=np.float32)
        return (pt, box, maxval)

    for i in range(len(items)):
        if i in per_frame or i == ref_idx:
            continue
        got = template_prompt(i)
        if not got or got[0] is None:
            print(f"  .. template miss on {items[i][1]}")
            continue
        pt, box, score = got
        m = segment(items[i][0], pt, box)
        cand = metrics(m)
        if cand and cand["area"] <= ref_met["area"] * 8:
            per_frame[i] = cand
            print(f"  .. template+sam {items[i][1]} (ncc={score:.2f}) -> ({cand['centroid'][0]:.3f},{cand['centroid'][1]:.3f})")

    def anchor_for(i):
        cands = [j for j in per_frame if j != i]
        if not cands:
            return None, None
        j = min(cands, key=lambda k: abs(k - i))
        met = per_frame[j]
        cx, cy = met["centroid"]
        bw = max((ref_met["bbox"][2] - ref_met["bbox"][0]) * 1.6, 0.01)
        bh = max((ref_met["bbox"][3] - ref_met["bbox"][1]) * 1.6, 0.01)
        box = np.array([max(0.0, cx - bw / 2), max(0.0, cy - bh / 2),
                        min(1.0, cx + bw / 2), min(1.0, cy + bh / 2)], dtype=np.float32)
        return np.array([[cx, cy]], dtype=np.float32), box

    for _ in range(0):
        missing_idx = [i for i in range(len(items)) if i not in per_frame]
        if not missing_idx:
            break
        progress = False
        for i in missing_idx:
            pt, box = anchor_for(i)
            if pt is None:
                continue
            m = segment(items[i][0], pt, box)
            cand = metrics(m)
            if cand and cand["area"] <= ref_met["area"] * 8:
                per_frame[i] = cand
                print(f"  .. filled {items[i][1]} from frame {min(per_frame, key=lambda k: abs(k - i))}")
                progress = True
        if not progress:
            break
    for i in range(len(items)):
        if i not in per_frame:
            print(f"  .. no mask for {items[i][1]}")

    # The subject does not change size during a burst, so the prompt box keeps the
    # reference frame's size and only slides. Growing the box from the previous
    # mask let one bad frame inflate the next prompt and the chain blew up.
    def sized_box_ref(k=1.6):
        bw = max((ref_met["bbox"][2] - ref_met["bbox"][0]) * k, 0.01)
        bh = max((ref_met["bbox"][3] - ref_met["bbox"][1]) * k, 0.01)
        cx, cy = ref_met["centroid"]
        return np.array([max(0.0, cx - bw / 2), max(0.0, cy - bh / 2),
                         min(1.0, cx + bw / 2), min(1.0, cy + bh / 2)], dtype=np.float32)

    def sized_box(cx, cy, k=1.6):
        bw = max((ref_met["bbox"][2] - ref_met["bbox"][0]) * k, 0.01)
        bh = max((ref_met["bbox"][3] - ref_met["bbox"][1]) * k, 0.01)
        return np.array([max(0.0, cx - bw / 2), max(0.0, cy - bh / 2),
                         min(1.0, cx + bw / 2), min(1.0, cy + bh / 2)], dtype=np.float32)

    def chain(order, pt, box):
        for idx in order:
            m = segment(items[idx][0], pt, box)
            met = metrics(m)
            # A hint only has to land ON the subject, so an oversized mask is fine as
            # long as it is anchored: keep it while the centroid stays plausible.
            bad = (not met) or met["area"] > ref_met["area"] * 8
            if bad:
                m2 = segment(items[idx][0], pt, None)
                met2 = metrics(m2)
                if met2 and met2["area"] <= ref_met["area"] * 8:
                    met, bad = met2, False
            if bad:
                print(f"  .. skipped {items[idx][1]} (mask lost the subject)")
                continue
            per_frame[idx] = met
            cx, cy = met["centroid"]
            pt = np.array([[cx, cy]], dtype=np.float32)
            box = sized_box(cx, cy)

    per_frame[ref_idx] = ref_met

    od = Path(args.overlay_dir)
    od.mkdir(parents=True, exist_ok=True)
    for f in od.glob("*.png"):
        f.unlink()

    lines, report, flagged = [], [], []
    ref_area = max(ref_met["area"], 1e-9)

    def is_blank(path):
        """Lightroom has returned fully white JPEGs for some photos (std 0)."""
        im = Image.open(path).convert("L")
        im = im.resize((256, max(1, round(256 * im.size[1] / im.size[0]))))
        arr = np.asarray(im, dtype=np.float32)
        return float(arr.std()) < 2.0

    blanks = []
    for i, (p, name) in enumerate(items):
        if is_blank(p):
            blanks.append(name)
            print(f"  !! {name}: BLANK frame (all-white export)")
            report.append({"file": name, "ok": False, "reason": "blank frame"})
            flagged.append(name)
            continue
        met = per_frame.get(i)
        if not met:
            report.append({"file": name, "ok": False, "reason": "no mask"})
            flagged.append(name)
            print(f"  !! {name}: no mask")
            continue
        # centroid, not the deepest interior point: an inflated mask (bird + some
        # wall) still centres on the bird, while its "deepest point" can slide away.
        ix, iy = met["centroid"]
        ratio = met["area"] / ref_area
        conf = "ok"
        if ratio < args.min_area_ratio:
            conf = f"small({ratio:.2f}x)"
        elif met["border"]:
            conf = "touches border"
        print(f"  {name}: interior=({ix:.4f},{iy:.4f}) area={met['area']*100:.2f}% ratio={ratio:.2f}x {conf}")
        report.append({"file": name, "ok": True, "x": round(ix, 6), "y": round(iy, 6),
                       "area_pct": round(met["area"] * 100, 3), "area_ratio": round(ratio, 3),
                       "confidence": conf})
        if conf != "ok":
            flagged.append(name)
        lines.append(f"{name} {ix:.6f} {iy:.6f}")

        im = Image.open(p).convert("RGB")
        d = ImageDraw.Draw(im)
        r0 = max(im.size) * 0.02
        d.ellipse([ix * im.size[0] - r0, iy * im.size[1] - r0,
                   ix * im.size[0] + r0, iy * im.size[1] + r0], outline=(255, 0, 0), width=6)
        d.text((12, 12), f"{name} ({ix:.3f},{iy:.3f}) {conf}", fill=(255, 255, 0))
        im.save(od / f"{i:03d}_{Path(name).stem}.png")

    Path(args.out).write_text("\n".join(lines) + "\n", encoding="utf-8")
    (Path(args.out).parent / "hints.report.json").write_text(
        json.dumps(report, ensure_ascii=False, indent=1), encoding="utf-8")
    print(f"\nwrote {args.out} ({len(lines)} lines)")
    STATUS.write_text(
        "OK {} frames -> {} hint lines\nblank frames: {}\nlow confidence: {}\n".format(
            len(items), len(lines), ", ".join(blanks) or "none",
            ", ".join(flagged) or "none"), encoding="utf-8")


if __name__ == "__main__":
    try:
        main()
    except SystemExit as exc:
        STATUS.write_text(f"EXIT {exc.code}\n", encoding="utf-8")
        raise
    except Exception as exc:
        STATUS.write_text(f"ERR {type(exc).__name__}: {exc}\n", encoding="utf-8")
        raise
