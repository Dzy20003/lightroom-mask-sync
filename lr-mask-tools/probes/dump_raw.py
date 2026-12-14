# -*- coding: utf-8 -*-
import os, shutil, sqlite3, sys, tempfile
from pathlib import Path
BASE = sys.argv[1] if len(sys.argv) > 1 else "_DSC0491"
CATALOG = r"C:\Users\28013\Pictures\Lightroom\Lightroom Catalog.lrcat"
tmp = Path(tempfile.mkdtemp(prefix="lrmask_raw_"))
for sfx in ["", "-wal", "-shm"]:
    s = CATALOG + sfx
    if os.path.exists(s):
        shutil.copy2(s, tmp / ("cat.lrcat" + sfx))
con = sqlite3.connect(f"file:{(tmp/'cat.lrcat').as_posix()}?mode=ro", uri=True)
rows = con.execute("""SELECT s.id_local, s.image, length(s.text) FROM Adobe_imageDevelopSettings s
  JOIN Adobe_images i ON i.id_local = s.image JOIN AgLibraryFile f ON f.id_local = i.rootFile
  WHERE f.baseName = ? ORDER BY s.id_local""", (BASE,)).fetchall()
print("develop rows for", BASE, ":", rows)
texts = []
for rid, img, ln in rows:
    t = con.execute("SELECT text FROM Adobe_imageDevelopSettings WHERE id_local=?", (rid,)).fetchone()[0]
    texts.append((rid, t))
con.close(); shutil.rmtree(tmp, ignore_errors=True)
for rid, t in texts:
    has = "MaskGroupBasedCorrections" in t
    print(f"\n=== row {rid} len={len(t)} hasMasks={has} ===")
    if not has: continue
    i = t.find("MaskGroupBasedCorrections")
    print(t[i:i + 9000])
