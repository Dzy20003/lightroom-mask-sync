"""Turn SAM masks into Lightroom brush strokes (Mask/Paint components).

A brush mask in Lightroom is pure geometry: a list of dabs (normalised x y)
swept by a disc of radius r.  Rendering is deterministic, no AI re-detection.

Input :  <frames>/masks/<stem>__k<N>.png   (white = subject, frame resolution)
Output:  <out>/paint.txt  (sibling of hints.txt)

paint.txt format:

    # comment
    <photo file name>#<k> strokes=<n>
    r <radius>
    d <x> <y>
    d <x> <y>
    r <radius>
    d <x> <y>
    ...

Each "r" line starts a new stroke (one Mask/Paint component in Lightroom);
the following "d" lines belong to it.

Usage:
    python masks_to_dabs.py <frames dir> --out paint.txt
"""
import argparse
import sys
from pathlib import Path

import cv2
import numpy as np

DEFAULT_RADIUS = 0.0035     # fraction of frame WIDTH (Lightroom's Radius unit)
STEP_FACTOR = 0.9           # dab / row spacing in units of the radius
MIN_RADIUS_PX = 1.5


def _disc_strokes(mask, radius_px, step_px):
    """Scanline fill of the region where a disc of radius_px fits inside mask."""
    h, w = mask.shape
    m = (mask > 0).astype(np.uint8)
    if not m.any():
        return [], np.zeros((h, w), bool)
    dist = cv2.distanceTransform(m, cv2.DIST_L2, 5)
    ok = dist >= radius_px * 0.98
    if not ok.any():
        return [], np.zeros((h, w), bool)

    strokes = []
    ys = np.flatnonzero(ok.any(axis=1))
    for y in range(int(ys[0]), int(ys[-1]) + 1, step_px):
        row = ok[y]
        if not row.any():
            continue
        idx = np.flatnonzero(row)
        breaks = np.flatnonzero(np.diff(idx) > 1)
        starts = np.r_[idx[0], idx[breaks + 1]]
        ends = np.r_[idx[breaks], idx[-1]]
        for x0, x1 in zip(starts, ends):
            xs = np.arange(x0, x1 + 1, step_px)
            if xs[-1] != x1:
                xs = np.r_[xs, x1]
            strokes.append({"x": xs.astype(np.float32), "y": np.full(len(xs), y, np.float32)})

    cover = np.zeros((h, w), np.uint8)
    for s in strokes:
        for x, y in zip(s["x"], s["y"]):
            cv2.circle(cover, (int(round(float(x))), int(round(float(y)))),
                       int(round(radius_px)), 255, -1)
    return strokes, cover > 0


def mask_to_strokes(mask, radius_norm=DEFAULT_RADIUS, step_factor=STEP_FACTOR,
                    passes=3, verbose=False):
    """Return list of strokes (normalised) approximating the mask.

    Pass 1 fills with the nominal radius; later passes use smaller radii on the
    still-uncovered pixels (thin protrusions / corners the nominal disc misses).
    """
    mask = (mask > 0)
    if not mask.any():
        return []
    h, w = mask.shape
    out = []
    covered = np.zeros((h, w), bool)
    remaining = mask.copy()
    r_norm = radius_norm
    for p in range(passes):
        # Lightroom's Radius is in WIDTH units and the dab is a circle in pixels
        r_px = max(MIN_RADIUS_PX, r_norm * w)
        step_px = max(2, int(round(r_px * step_factor)))
        if verbose:
            print(f"  pass {p}: r={r_norm:.5f} ({r_px:.1f}px) step={step_px}px "
                  f"uncovered={remaining.mean() * 100:.2f}%")
        strokes, cov = _disc_strokes(remaining, r_px, step_px)
        if not strokes:
            break
        for s in strokes:
            s["r"] = r_norm
        out.extend(strokes)
        covered |= cov
        remaining = mask & ~covered
        if remaining.sum() <= mask.sum() * 0.01:
            break
        r_norm = r_norm * 0.5
    # normalise to the 0..1 coordinate space Lightroom stores
    norm = []
    for s in out:
        xs = (s["x"] / float(w)).tolist()
        ys = (s["y"] / float(h)).tolist()
        norm.append({"r": s["r"], "dabs": list(zip(xs, ys))})
    return norm


def read_manifest_names(frames):
    out = {}
    mf = frames / "manifest.txt"
    if not mf.exists():
        return out
    for line in mf.read_text(encoding="utf-8-sig").splitlines():
        parts = line.split("\t")
        if len(parts) == 2 and parts[0] != "SKIP":
            exported_leaf, original_name = parts
            out[Path(original_name).stem] = original_name
            out[Path(exported_leaf).stem] = original_name
    return out


def render_coverage(strokes, shape, long_edge=None):
    h, w = shape
    if long_edge is None:
        long_edge = max(w, h)
    canvas = np.zeros((h, w), np.uint8)
    for s in strokes:
        r = max(1, int(round(s["r"] * long_edge)))
        for (x, y) in s["dabs"]:
            cv2.circle(canvas, (int(round(x * w)), int(round(y * h))), r, 255, -1)
    return canvas > 0


def convert_mask_file(path, radius_norm=DEFAULT_RADIUS, verbose=False):
    mask = cv2.imread(str(path), cv2.IMREAD_GRAYSCALE)
    if mask is None:
        return []
    mask = (mask > 127).astype(np.uint8) * 255
    return mask_to_strokes(mask, radius_norm=radius_norm, verbose=verbose)


def convert_dir(frames_or_masks, radius_norm=DEFAULT_RADIUS, verbose=False):
    """-> { "<photo file name>": { k: [strokes] } }"""
    frames = Path(frames_or_masks)
    mask_dir = frames if frames.name == "masks" else frames / "masks"
    if not mask_dir.is_dir():
        return {}
    names = read_manifest_names(frames if frames.name != "masks" else frames.parent)
    out = {}
    for f in sorted(mask_dir.glob("*__k*.png")):
        stem, _, ks = f.stem.rpartition("__k")
        if not stem or not ks.isdigit():
            continue
        k = int(ks)
        name = names.get(stem, stem)
        strokes = convert_mask_file(f, radius_norm=radius_norm, verbose=verbose)
        if strokes:
            out.setdefault(name, {})[k] = strokes
    return out


def write_paint(subjects_by_photo, out_path):
    lines = ["# paint strokes produced by masks_to_dabs.py",
             "# <photo>#<k> strokes=<n>, then per stroke: r <radius>, d <x> <y> ..."]
    total = 0
    for name in sorted(subjects_by_photo):
        for k in sorted(subjects_by_photo[name]):
            strokes = subjects_by_photo[name][k]
            lines.append(f"{name}#{k} strokes={len(strokes)}")
            for s in strokes:
                lines.append(f"r {s['r']:.6f}")
                for (x, y) in s["dabs"]:
                    lines.append(f"d {x:.6f} {y:.6f}")
                total += 1
    Path(out_path).write_text("\n".join(lines) + "\n", encoding="utf-8")
    return total


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("frames_or_masks")
    ap.add_argument("--out", default=None)
    ap.add_argument("--radius", type=float, default=DEFAULT_RADIUS)
    ap.add_argument("--verbose", action="store_true")
    args = ap.parse_args()
    frames = Path(args.frames_or_masks)
    data = convert_dir(frames, radius_norm=args.radius, verbose=args.verbose)
    if not data:
        sys.exit(f"no masks under {frames}")
    out = Path(args.out) if args.out else (frames / "paint.txt")
    n = write_paint(data, out)
    print(f"wrote {out}: {sum(len(v) for v in data.values())} subject entries, {n} strokes")


if __name__ == "__main__":
    main()
