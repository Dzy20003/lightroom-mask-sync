# -*- coding: utf-8 -*-
import os, re, shutil, sqlite3, tempfile
from pathlib import Path
CATALOG = r"C:\Users\28013\Pictures\Lightroom\Lightroom Catalog.lrcat"
tmp = Path(tempfile.mkdtemp(prefix="lrmask_c4_"))
for sfx in ["", "-wal", "-shm"]:
    s = CATALOG + sfx
    if os.path.exists(s): shutil.copy2(s, tmp / ("cat.lrcat" + sfx))
con = sqlite3.connect(f"file:{(tmp/'cat.lrcat').as_posix()}?mode=ro", uri=True)
for base in ["DSC_0040", "DSC_0038"]:
    t = con.execute("""SELECT s.text FROM Adobe_imageDevelopSettings s
      JOIN Adobe_images i ON i.id_local=s.image JOIN AgLibraryFile f ON f.id_local=i.rootFile
      WHERE f.baseName=? AND s.text LIKE '%MaskGroupBasedCorrections%' ORDER BY length(s.text) DESC LIMIT 1""", (base,)).fetchone()
    txt = t[0] if t else ""
    print("===", base, "len", len(txt))
    for k in ["CorrectionReferenceX", "CorrectionReferenceY", "Mask/Aggregate", "BrushTable", "Mask/Paint", "What = "]:
        print("   ", k, "->", txt.count(k))
    m = re.search(r'CorrectionReferenceX = ([^\n,]+)', txt)
    n = re.search(r'CorrectionReferenceY = ([^\n,]+)', txt)
    print("    refX", m.group(1) if m else None, "refY", n.group(1) if n else None)
    i = txt.find("CorrectionMasks"); print("    head:", repr(txt[i:i+220]))
con.close(); shutil.rmtree(tmp, ignore_errors=True)
