# -*- coding: utf-8 -*-
import os, re, shutil, sqlite3, sys, tempfile
from pathlib import Path
BASE = sys.argv[1] if len(sys.argv) > 1 else "_DSC0491"
CATALOG = r"C:\Users\28013\Pictures\Lightroom\Lightroom Catalog.lrcat"
tmp = Path(tempfile.mkdtemp(prefix="lrmask_mk_"))
for sfx in ["", "-wal", "-shm"]:
    s = CATALOG + sfx
    if os.path.exists(s):
        shutil.copy2(s, tmp / ("cat.lrcat" + sfx))
con = sqlite3.connect(f"file:{(tmp/'cat.lrcat').as_posix()}?mode=ro", uri=True)
rows = con.execute("""SELECT s.id_local, s.text FROM Adobe_imageDevelopSettings s
  JOIN Adobe_images i ON i.id_local = s.image JOIN AgLibraryFile f ON f.id_local = i.rootFile
  WHERE f.baseName = ? ORDER BY s.id_local""", (BASE,)).fetchall()
con.close(); shutil.rmtree(tmp, ignore_errors=True)
for rid, t in rows:
    if "MaskGroupBasedCorrections" not in t: continue
    print(f"row {rid} len={len(t)}")
    for pat in ["MaskGroupBasedCorrections", "CorrectionMasks", "CorrectionID", "CorrectionName",
                "Mask/Image", "Mask/Paint", "ReferencePoint", "MaskSubType", "MaskBlendMode",
                "MaskDigest", "MaskSyncID", "MaskActive", "FullMaskSize", "What ="]:
        pos = [m.start() for m in re.finditer(re.escape(pat), t)]
        print(f"  {pat:28s} x{len(pos):3d}  {pos[:12]}")
    print("\n--- tail 3500 chars ---")
    print(t[-3500:])
