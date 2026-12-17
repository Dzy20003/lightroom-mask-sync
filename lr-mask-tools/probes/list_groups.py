# -*- coding: utf-8 -*-
import os, shutil, sqlite3, tempfile
from pathlib import Path
CATALOG = r"C:\Users\28013\Pictures\Lightroom\Lightroom Catalog.lrcat"
tmp = Path(tempfile.mkdtemp(prefix="lrmask_lg_"))
for sfx in ["", "-wal", "-shm"]:
    s = CATALOG + sfx
    if os.path.exists(s):
        shutil.copy2(s, tmp / ("cat.lrcat" + sfx))
con = sqlite3.connect(f"file:{(tmp/'cat.lrcat').as_posix()}?mode=ro", uri=True)
rows = con.execute("""
SELECT rf.absolutePath || '\\' || af.pathFromRoot, f.baseName, f.extension, i.captureTime,
       (SELECT s.text FROM Adobe_imageDevelopSettings s WHERE s.image = i.id_local ORDER BY s.id_local DESC LIMIT 1)
FROM Adobe_images i
JOIN AgLibraryFile f ON f.id_local = i.rootFile
JOIN AgLibraryFolder af ON af.id_local = f.folder
JOIN AgLibraryRootFolder rf ON rf.id_local = af.rootFolder
WHERE f.baseName LIKE 'DSC_00%' OR f.baseName LIKE 'DSC_78%' OR f.baseName LIKE 'DSC_04%'
ORDER BY i.captureTime DESC LIMIT 40""").fetchall()
con.close(); shutil.rmtree(tmp, ignore_errors=True)
for path, base, ext, cap, text in rows:
    text = text or ""
    img = text.count('What = "Mask/Image"'); agg = text.count('Mask/Aggregate')
    print(f"{base}.{ext} | {cap} | masks img={img} agg={agg} | {path}")
