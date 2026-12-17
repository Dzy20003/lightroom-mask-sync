# -*- coding: utf-8 -*-
import os, re, shutil, sqlite3, tempfile, sys
from pathlib import Path
CATALOG = r"C:\Users\28013\Pictures\Lightroom\Lightroom Catalog.lrcat"
names = sys.argv[1:] or ["DSC_0038"]
tmp = Path(tempfile.mkdtemp(prefix="lrmask_as_"))
for sfx in ["", "-wal", "-shm"]:
    s = CATALOG + sfx
    if os.path.exists(s):
        shutil.copy2(s, tmp / ("cat.lrcat" + sfx))
con = sqlite3.connect(f"file:{(tmp/'cat.lrcat').as_posix()}?mode=ro", uri=True)
for base in names:
    t = con.execute("""SELECT s.text FROM Adobe_imageDevelopSettings s
      JOIN Adobe_images i ON i.id_local = s.image JOIN AgLibraryFile f ON f.id_local = i.rootFile
      WHERE f.baseName = ? AND s.text LIKE '%MaskGroupBasedCorrections%' ORDER BY length(s.text) DESC LIMIT 1""", (base,)).fetchone()
    if not t: print(base, "no mask"); continue
    t = t[0]
    dabs = re.findall(r'"d ([\d\.]+) ([\d\.]+)"', t)
    xs = [float(a) for a, _ in dabs]; ys = [float(b) for _, b in dabs]
    radii = re.findall(r'Radius = ([\d\.]+)', t)
    names_ = re.findall(r'MaskName = "([^"]*)"', t)
    print(f"{base}: nDabs={len(dabs)} x[{min(xs):.3f},{max(xs):.3f}] y[{min(ys):.3f},{max(ys):.3f}] cx={sum(xs)/len(xs):.4f} cy={sum(ys)/len(ys):.4f} radii={radii[:4]} names={names_}")
    print("   first dab:", dabs[0] if dabs else None, " last:", dabs[-1] if dabs else None)
con.close(); shutil.rmtree(tmp, ignore_errors=True)
