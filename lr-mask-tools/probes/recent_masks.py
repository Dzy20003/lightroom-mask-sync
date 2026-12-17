# -*- coding: utf-8 -*-
import os, shutil, sqlite3, tempfile, datetime
from pathlib import Path
CATALOG = r"C:\Users\28013\Pictures\Lightroom\Lightroom Catalog.lrcat"
tmp = Path(tempfile.mkdtemp(prefix="lrmask_rm_"))
for sfx in ["", "-wal", "-shm"]:
    s = CATALOG + sfx
    if os.path.exists(s):
        shutil.copy2(s, tmp / ("cat.lrcat" + sfx))
con = sqlite3.connect(f"file:{(tmp/'cat.lrcat').as_posix()}?mode=ro", uri=True)
rows = con.execute("""SELECT f.baseName, f.extension, l.name, s.text, i.captureTime
  FROM Adobe_imageDevelopSettings s JOIN Adobe_images i ON i.id_local = s.image
  JOIN AgLibraryFile f ON f.id_local = i.rootFile
  LEFT JOIN AgLibraryFolder af ON af.id_local = f.folder
  LEFT JOIN AgLibraryRootFolder l ON l.id_local = af.rootFolder
  WHERE s.text LIKE '%MaskGroupBasedCorrections%' ORDER BY i.id_local DESC LIMIT 15""").fetchall()
con.close(); shutil.rmtree(tmp, ignore_errors=True)
for base, ext, root, text, cap in rows:
    import re
    n_corr = text.count('CorrectionID')
    n_img = text.count('What = "Mask/Image"')
    n_agg = text.count('Mask/Aggregate')
    n_paint_top = text.count('What = "Mask/Paint"')
    print(f"{base}.{ext}  {cap}  corr={n_corr} image={n_img} aggregate={n_agg} paint={n_paint_top}")
print("---frames dir---")
fr = Path(os.environ.get("TEMP")) / "lrmask_frames"
if fr.exists():
    for f in sorted(fr.iterdir()):
        print(f.name, f.stat().st_size, datetime.datetime.fromtimestamp(f.stat().st_mtime).strftime("%m-%d %H:%M"))
