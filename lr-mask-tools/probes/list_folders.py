# -*- coding: utf-8 -*-
import os, shutil, sqlite3, tempfile
from pathlib import Path
CATALOG = r"C:\Users\28013\Pictures\Lightroom\Lightroom Catalog.lrcat"
tmp = Path(tempfile.mkdtemp(prefix="lrmask_lf_"))
for sfx in ["", "-wal", "-shm"]:
    s = CATALOG + sfx
    if os.path.exists(s):
        shutil.copy2(s, tmp / ("cat.lrcat" + sfx))
con = sqlite3.connect(f"file:{(tmp/'cat.lrcat').as_posix()}?mode=ro", uri=True)
rows = con.execute("""
SELECT rf.absolutePath || af.pathFromRoot AS dir, COUNT(*) AS n, MAX(i.id_local) AS latest
FROM Adobe_images i
JOIN AgLibraryFile f ON f.id_local = i.rootFile
JOIN AgLibraryFolder af ON af.id_local = f.folder
JOIN AgLibraryRootFolder rf ON rf.id_local = af.rootFolder
GROUP BY dir ORDER BY latest DESC LIMIT 15""").fetchall()
con.close(); shutil.rmtree(tmp, ignore_errors=True)
for d, n, latest in rows:
    print(f"{latest:8d} n={n:3d} {d}")
