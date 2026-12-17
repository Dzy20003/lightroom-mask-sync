# -*- coding: utf-8 -*-
import os, shutil, sqlite3, tempfile, sys
from pathlib import Path
CATALOG = r"C:\Users\28013\Pictures\Lightroom\Lightroom Catalog.lrcat"
want = sys.argv[1] if len(sys.argv) > 1 else "A"
tmp = Path(tempfile.mkdtemp(prefix="lrmask_fs_"))
for sfx in ["", "-wal", "-shm"]:
    s = CATALOG + sfx
    if os.path.exists(s):
        shutil.copy2(s, tmp / ("cat.lrcat" + sfx))
con = sqlite3.connect(f"file:{(tmp/'cat.lrcat').as_posix()}?mode=ro", uri=True)
rows = con.execute("""
SELECT f.baseName, f.extension, rf.absolutePath || af.pathFromRoot,
  (SELECT s.text FROM Adobe_imageDevelopSettings s WHERE s.image=i.id_local ORDER BY s.id_local DESC LIMIT 1)
FROM Adobe_images i JOIN AgLibraryFile f ON f.id_local=i.rootFile
JOIN AgLibraryFolder af ON af.id_local=f.folder JOIN AgLibraryRootFolder rf ON rf.id_local=af.rootFolder
WHERE (rf.absolutePath || af.pathFromRoot) LIKE ? ORDER BY f.baseName""", ("%" + want + "%",)).fetchall()
con.close(); shutil.rmtree(tmp, ignore_errors=True)
for base, ext, path, text in rows:
    text = text or ""
    img = text.count('What = "Mask/Image"'); agg = text.count('Mask/Aggregate'); paint = text.count('What = "Mask/Paint"')
    ncorr = text.count('CorrectionID') if 'MaskGroupBasedCorrections' in text else 0
    print(f"{base}.{ext:5s} corr={ncorr} img={img} agg={agg} paints={paint} | {path}")
