"""Track one or more subjects across the frames exported by the Lightroom plug-in.

The plug-in writes refpoint.txt as:

    <reference file name>
    <x> <y> <bbox>        # subject 1 (order of the object masks in the Masking panel)
    <x> <y> <bbox>        # subject 2
    ...

hints.txt is then written as one line per subject per photo:

    <filename>#1 <x> <y>
    <filename>#2 <x> <y>

Usage:
  python track_frames.py                # everything from refpoint.txt
  python track_frames.py --ref a.dng --point 0.4,0.5 --point 0.6,0.6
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
# hints.txt lives in the sibling plug-in folder; resolve() follows the C:\lrmask junction
DEFAULT_OUT = str(Path(__file__).resolve().parent.parent / "lr-mask-pilot.lrplugin" / "hints.txt")
WORK = 1600
COLORS = [(255, 0, 0), (0, 200, 255), (255, 0, 255), (0, 255, 0)]


def read_manifest(frames: Path):
    items = []
    # utf-8-sig: tolerate a BOM if the file was edited by another tool
    for line in (frames / "manifest.txt").read_text(encoding="utf-8-sig").splitlines():
        parts = line.split("\t")
        if parts and parts[0] == "SKIP":
            continue
        if len(parts) == 2:
            items.append((frames / parts[0], parts[1]))
    return items


def read_reference(frames: Path):
    """(file name, [{pt:(x,y), box:(x1,y1,x2,y2)|None}, ...])"""
    lines = (frames / "refpoint.txt").read_text(encoding="utf-8-sig").splitlines()
    name = lines[0].strip()
    objects = []
    for raw in lines[1:]:
        raw = raw.strip()
        if not raw:
            continue
        parts = raw.split()
        try:
            x, y = float(parts[0]), float(parts[1])
        except (IndexError, ValueError):
            continue
        box = None
        if len(parts) >= 3 and parts[2].count(",") == 3:
            try:
                b = [float(v) for v in parts[2].split(",")]
                if all(0.0 <= v <= 1.0 for v in b) and b[0] < b[2] and b[1] < b[3]:
                    # A brush-stroke bbox can be a tiny 0.03% patch: as a SAM box
                    # prompt that traps the mask inside the stroke. Ignore boxes
                    # that are too small to describe the whole subject.
                    if (b[2] - b[0]) * (b[3] - b[1]) >= 0.005:
                        box = b
            except ValueError:
                box = None
        objects.append({"pt": (x, y), "box": box})
    return name, objects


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


def load(path):
    im = Image.open(path).convert("RGB")
    if max(im.size) > WORK:
        k = WORK / max(im.size)
        im = im.resize((max(1, round(im.size[0] * k)), max(1, round(im.size[1] * k))), Image.LANCZOS)
    return im


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--ref", default=None)
    ap.add_argument("--point", action="append", default=None, help="x,y (repeat for more subjects)")
    ap.add_argument("--box", action="append", default=None, help="x1,y1,x2,y2 (repeat, optional)")
    ap.add_argument("--frames", default=str(FRAMES))
    ap.add_argument("--out", default=DEFAULT_OUT)
    ap.add_argument("--overlay-dir", default=str(Path(__file__).parent / "review"))
    ap.add_argument("--min-area-ratio", type=float, default=0.35)
    args = ap.parse_args()

    frames = Path(args.frames)
    items = read_manifest(frames)
    if not items:
        sys.exit(f"no frames in {frames}; run 1 Export JPG frames first")

    ref_name, objects = read_reference(frames)
    if args.ref:
        ref_name = args.ref
    if args.point:
        objects = []
        for i, p in enumerate(args.point):
            x, y = [float(v) for v in p.split(",")]
            box = None
            if args.box and i < len(args.box):
                box = [float(v) for v in args.box[i].split(",")]
            objects.append({"pt": (x, y), "box": box})
    if not objects:
        sys.exit("reference frame has no object mask (refpoint.txt has no subject lines)")

    ref_idx = next((i for i, (_p, n) in enumerate(items) if Path(n).stem == Path(ref_name).stem), None)
    if ref_idx is None:
        sys.exit(f"reference {ref_name} not among exported frames")

    device = "cuda" if torch.cuda.is_available() else "cpu"
    print(f"device={device} frames={len(items)} subjects={len(objects)} ref_idx={ref_idx}")

    from sam2.build_sam import build_sam2, build_sam2_video_predictor
    from sam2.sam2_image_predictor import SAM2ImagePredictor

    pred = SAM2ImagePredictor(build_sam2(CONFIG, str(CKPT), device=device))

    def pick_object(masks, scores):
        """A point hint gives SAM three candidates: part / whole / background.
        Drop the ones whose bbox fills nearly the whole frame (background) and
        take the largest of the rest."""
        cands = []
        for m in masks:
            ys, xs = np.nonzero(m)
            if len(xs) == 0:
                continue
            bw = (xs.max() - xs.min() + 1) / float(m.shape[1])
            bh = (ys.max() - ys.min() + 1) / float(m.shape[0])
            if bw >= 0.9 and bh >= 0.9:
                continue
            cands.append((int(m.sum()), m))
        if not cands:
            return masks[0]
        cands.sort(key=lambda t: -t[0])
        return cands[0][1]

    def segment(path, pt_norm, box_norm):
        im = load(path)
        ww, hh = im.size
        pred.set_image(np.array(im))
        kw = {"multimask_output": True}
        if pt_norm is not None:
            pts = np.asarray(pt_norm, dtype=np.float32).reshape(-1, 2)
            kw["point_coords"] = pts * np.array([ww, hh], dtype=np.float32)
            kw["point_labels"] = np.ones(len(pts), dtype=np.int32)
        if box_norm is not None:
            b = np.asarray(box_norm, dtype=np.float32)
            kw["box"] = np.array([b[0] * ww, b[1] * hh, b[2] * ww, b[3] * hh], dtype=np.float32)
        masks, scores, _ = pred.predict(**kw)
        return pick_object(masks, scores).astype(bool)

    # (frame index, subject k) -> boolean mask at frame resolution
    mask_store = {}

    # ---- reference frame: one mask per subject ----
    ref_met, ref_masks = [], []
    for k, obj in enumerate(objects):
        mk = segment(items[ref_idx][0], np.array([obj["pt"]], np.float32), obj["box"])
        met = metrics(mk)
        if not met:
            sys.exit(f"reference frame produced an empty mask for subject {k + 1}")
        mask_store[(ref_idx, k)] = mk
        ref_masks.append(mk)
        ref_met.append(met)

    # ---- try the video predictor once for all subjects ----
    per_frame = {ref_idx: {k: ref_met[k] for k in range(len(objects))}}
    try:
        import shutil, tempfile
        scratch = Path(tempfile.mkdtemp(prefix="lrmask_seq_"))
        for i, (p, _n) in enumerate(items):
            load(p).save(scratch / f"{i:05d}.jpg", quality=95)
        ww, hh = load(items[ref_idx][0]).size
        vp = build_sam2_video_predictor(CONFIG, str(CKPT), device=device)
        st = vp.init_state(video_path=str(scratch))
        for k in range(len(objects)):
            # Seed the video with the whole-object mask picked above; a bare
            # point made the tracker lock onto a small part of the subject.
            vp.add_new_mask(st, frame_idx=ref_idx, obj_id=k, mask=ref_masks[k])
        got = 0
        for reverse in (False, True):
            for fi, ids, logits in vp.propagate_in_video(st, reverse=reverse):
                for i, oid in enumerate(ids):
                    mk = (logits[i, 0] > 0.0).cpu().numpy()
                    met = metrics(mk)
                    if not met:
                        continue
                    ref_area = ref_met[oid]["area"]
                    if met["area"] <= ref_area * 8:
                        per_frame.setdefault(fi, {})[oid] = met
                        mask_store[(fi, oid)] = mk
                        got += 1
        print(f"video predictor: {got} subject-frames masked")
        shutil.rmtree(scratch, ignore_errors=True)
    except Exception as exc:  # noqa: BLE001
        print(f"video predictor skipped: {type(exc).__name__}: {exc}")

    # ---- fill gaps per subject with the image predictor ----
    def sized_box(ref, cx, cy, k=1.6):
        bw = max((ref["bbox"][2] - ref["bbox"][0]) * k, 0.01)
        bh = max((ref["bbox"][3] - ref["bbox"][1]) * k, 0.01)
        return [max(0.0, cx - bw / 2), max(0.0, cy - bh / 2), min(1.0, cx + bw / 2), min(1.0, cy + bh / 2)]

    for k, obj in enumerate(objects):
        missing = [i for i in range(len(items)) if k not in per_frame.get(i, {})]
        if not missing:
            continue
        for i in missing:
            anchors = sorted((j for j in per_frame if k in per_frame[j]), key=lambda j: abs(j - i))
            filled = False
            for j in anchors:
                met = per_frame[j][k]
                cx, cy = met["centroid"]
                cand_m = segment(items[i][0], np.array([[cx, cy]], np.float32), sized_box(ref_met[k], cx, cy))
                cand = metrics(cand_m)
                if cand and cand["area"] <= ref_met[k]["area"] * 8:
                    per_frame.setdefault(i, {})[k] = cand
                    mask_store[(i, k)] = cand_m
                    filled = True
                    break
            if not filled:
                cand_m = segment(items[i][0], np.array([obj["pt"]], np.float32), obj["box"])
                cand = metrics(cand_m)
                if cand and cand["area"] <= ref_met[k]["area"] * 8:
                    per_frame.setdefault(i, {})[k] = cand
                    mask_store[(i, k)] = cand_m

    # ---- dump masks for brush-mask mode ----
    mask_dir = frames / "masks"
    if mask_dir.exists():
        for old in mask_dir.glob("*.png"):
            old.unlink()
    mask_dir.mkdir(parents=True, exist_ok=True)
    saved_masks = 0
    for (i, k), mk in sorted(mask_store.items()):
        stem = Path(items[i][1]).stem
        img = Image.fromarray((mk.astype(np.uint8) * 255))
        img.save(mask_dir / f"{stem}__k{k + 1}.png")
        saved_masks += 1
    print(f"wrote {saved_masks} masks to {mask_dir}")

    # ---- report ----
    od = Path(args.overlay_dir)
    od.mkdir(parents=True, exist_ok=True)
    for f in od.glob("*.png"):
        f.unlink()

    lines, report, flagged, blanks = [], [], [], []
    for i, (p, name) in enumerate(items):
        im = Image.open(p).convert("L")
        im = im.resize((256, max(1, round(256 * im.size[1] / im.size[0]))))
        if float(np.asarray(im, dtype=np.float32).std()) < 2.0:
            blanks.append(name)
            print(f"  !! {name}: BLANK frame (all-white export)")
            report.append({"file": name, "ok": False, "reason": "blank frame"})
            flagged.append(name)
            continue
        row = {"file": name, "subjects": {}}
        for k in range(len(objects)):
            met = per_frame.get(i, {}).get(k)
            if not met:
                row["subjects"][k] = None
                flagged.append(f"{name}#{k + 1}")
                continue
            ratio = met["area"] / max(ref_met[k]["area"], 1e-9)
            conf = "ok"
            if ratio < args.min_area_ratio:
                conf = f"small({ratio:.2f}x)"
            elif met["border"]:
                conf = "touches border"
            cx, cy = met["centroid"]
            print(f"  {name}#{k + 1}: ({cx:.4f},{cy:.4f}) area={met['area']*100:.2f}% ratio={ratio:.2f}x {conf}")
            lines.append(f"{name}#{k + 1} {cx:.6f} {cy:.6f}")
            row["subjects"][k] = {"x": round(cx, 6), "y": round(cy, 6),
                                  "area_pct": round(met["area"] * 100, 3), "confidence": conf}
            if conf != "ok":
                flagged.append(f"{name}#{k + 1}")
        report.append(row)

        im = Image.open(p).convert("RGB")
        d = ImageDraw.Draw(im)
        r0 = max(im.size) * 0.02
        for k in range(len(objects)):
            met = per_frame.get(i, {}).get(k)
            if not met:
                continue
            cx, cy = met["centroid"]
            col = COLORS[k % len(COLORS)]
            d.ellipse([cx * im.size[0] - r0, cy * im.size[1] - r0,
                       cx * im.size[0] + r0, cy * im.size[1] + r0], outline=col, width=6)
            d.text((12, 12 + 18 * k), f"#{k + 1} ({cx:.3f},{cy:.3f})", fill=col)
        im.save(od / f"{i:03d}_{Path(name).stem}.png")

    Path(args.out).write_text("\n".join(lines) + "\n", encoding="utf-8")
    (Path(args.out).parent / "hints.report.json").write_text(
        json.dumps(report, ensure_ascii=False, indent=1), encoding="utf-8")
    print(f"\nwrote {args.out} ({len(lines)} hint lines for {len(objects)} subject(s))")

    # brush-mask data for the plug-in (optional feature; never fatal)
    paint_out = Path(args.out).with_name("paint.txt")
    try:
        from masks_to_dabs import convert_dir, write_paint
        subjects_by_photo = convert_dir(mask_dir)
        if subjects_by_photo:
            write_paint(subjects_by_photo, paint_out)
            print(f"wrote {paint_out} ({sum(len(v) for v in subjects_by_photo.values())} subject entries)")
        else:
            if paint_out.exists():
                paint_out.unlink()
            print("no masks -> paint.txt removed (object mode will be used)")
    except Exception as exc:  # noqa: BLE001
        print(f"paint conversion failed: {type(exc).__name__}: {exc}")
        if paint_out.exists():
            paint_out.unlink()
    STATUS.write_text(
        "OK {} frames x {} subject(s) -> {} hint lines\nblank frames: {}\nlow confidence: {}\n".format(
            len(items), len(objects), len(lines), ", ".join(blanks) or "none",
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
