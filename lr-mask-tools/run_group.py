"""End-to-end: read the reference photo's object-mask hint from the catalog,
track the object across a burst with SAM 2.1, write hints.txt for the plugin.

Usage:
  python run_group.py --ref "D:\...\测试_DSC6654.dng" --targets "D:\...\测试_DSC6653.dng" "D:\...\测试_DSC6655.dng"
  python run_group.py --ref A.dng --dir "D:\...\A" --exclude A.dng
"""
import argparse, os, re, shutil, sqlite3, subprocess, sys, tempfile
from pathlib import Path

CATALOG = r"C:\Users\28013\Pictures\Lightroom\Lightroom Catalog.lrcat"
PLUGIN_HINTS = r"C:\Users\28013\Documents\deepseek-harness\项目\lr-mask-pilot.lrplugin\hints.txt"


def ref_point(catalog: str, base_name: str):
    """First object-mask ReferencePoint (x, y) for this photo, or None."""
    tmp = Path(tempfile.mkdtemp(prefix="lrmask_cat_"))
    for sfx in ["", "-wal", "-shm"]:
        src = catalog + sfx
        if os.path.exists(src):
            shutil.copy2(src, tmp / ("cat.lrcat" + sfx))
    con = sqlite3.connect(f"file:{(tmp / 'cat.lrcat').as_posix()}?mode=ro", uri=True)
    try:
        row = con.execute(
            """SELECT s.text FROM Adobe_imageDevelopSettings s
               JOIN Adobe_images i ON i.id_local = s.image
               JOIN AgLibraryFile f ON f.id_local = i.rootFile
               WHERE f.baseName = ? AND s.text LIKE '%MaskGroupBasedCorrections%'
               LIMIT 1""", (base_name,)).fetchone()
    finally:
        con.close()
        shutil.rmtree(tmp, ignore_errors=True)
    if not row:
        return None
    for part in re.split(r'(?=CorrectionID = ")', row[0]):
        if 'MaskSubType = 0' in part and 'Mask/Image' in part:
            m = re.search(r'ReferencePoint = "([\d\.]+)\s+([\d\.]+)"', part)
            if m:
                return float(m.group(1)), float(m.group(2))
    return None


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--ref", required=True)
    ap.add_argument("--targets", nargs="*", default=[])
    ap.add_argument("--dir")
    ap.add_argument("--exclude", default=None)
    ap.add_argument("--point", default=None, help="override x,y (skips the catalog lookup)")
    ap.add_argument("--catalog", default=CATALOG)
    ap.add_argument("--out", default=PLUGIN_HINTS)
    args = ap.parse_args()

    ref = Path(args.ref).expanduser().resolve()
    targets = [Path(t).expanduser().resolve() for t in args.targets]
    if args.dir:
        d = Path(args.dir).expanduser().resolve()
        ext = {".dng", ".jpg", ".jpeg", ".tif", ".tiff", ".cr2", ".nef", ".arw"}
        for p in sorted(d.iterdir()):
            if p.suffix.lower() in ext and p.resolve() != ref and (args.exclude is None or p.name != args.exclude):
                targets.append(p)
    if not targets:
        sys.exit("no target frames")

    if args.point:
        x, y = [float(v) for v in args.point.split(",")]
        print(f"ref point from CLI: {x:.6f} {y:.6f}")
    else:
        got = ref_point(args.catalog, ref.stem)
        if not got:
            sys.exit(f"no object mask found for {ref.stem} in the catalog")
        x, y = got
        print(f"ref point from catalog: {x:.6f} {y:.6f}")

    here = Path(__file__).with_name("track.py")
    cmd = [sys.executable, str(here), "--ref", str(ref), "--point", f"{x},{y}",
           "--targets", *[str(t) for t in targets], "--out", args.out,
           "--overlay-dir", str(Path(args.out).parent / "review")]
    print(" ".join(cmd))
    raise SystemExit(subprocess.call(cmd))


if __name__ == "__main__":
    main()
