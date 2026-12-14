# -*- coding: utf-8 -*-
import os, shutil, sqlite3, sys, tempfile
from pathlib import Path
BASE = sys.argv[1]
OUT = Path(sys.argv[2])
CATALOG = r"C:\Users\28013\Pictures\Lightroom\Lightroom Catalog.lrcat"
tmp = Path(tempfile.mkdtemp(prefix="lrmask_ex_"))
for sfx in ["", "-wal", "-shm"]:
    s = CATALOG + sfx
    if os.path.exists(s):
        shutil.copy2(s, tmp / ("cat.lrcat" + sfx))
con = sqlite3.connect(f"file:{(tmp/'cat.lrcat').as_posix()}?mode=ro", uri=True)
t = con.execute("""SELECT s.text FROM Adobe_imageDevelopSettings s
  JOIN Adobe_images i ON i.id_local = s.image JOIN AgLibraryFile f ON f.id_local = i.rootFile
  WHERE f.baseName = ? AND s.text LIKE '%MaskGroupBasedCorrections%' ORDER BY length(s.text) DESC LIMIT 1""", (BASE,)).fetchone()[0]
con.close(); shutil.rmtree(tmp, ignore_errors=True)
i = t.find("MaskGroupBasedCorrections")
OUT.write_text(t[i:], encoding="utf-8")
print("wrote", OUT, len(t) - i, "chars")
