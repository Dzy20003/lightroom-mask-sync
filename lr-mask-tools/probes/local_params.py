# -*- coding: utf-8 -*-
import os, re, shutil, sqlite3, tempfile, sys
from pathlib import Path
CATALOG = r"C:\Users\28013\Pictures\Lightroom\Lightroom Catalog.lrcat"
tmp = Path(tempfile.mkdtemp(prefix="lrmask_lp_"))
for sfx in ["", "-wal", "-shm"]:
    s = CATALOG + sfx
    if os.path.exists(s): shutil.copy2(s, tmp / ("cat.lrcat" + sfx))
con = sqlite3.connect(f"file:{(tmp/'cat.lrcat').as_posix()}?mode=ro", uri=True)
for base in ["DSC_0040", "DSC_0043", "DSC_0037"]:
    t = con.execute("""SELECT s.text FROM Adobe_imageDevelopSettings s
      JOIN Adobe_images i ON i.id_local=s.image JOIN AgLibraryFile f ON f.id_local=i.rootFile
      WHERE f.baseName=? AND s.text LIKE '%MaskGroupBasedCorrections%' ORDER BY length(s.text) DESC LIMIT 1""", (base,)).fetchone()
    if not t: print(base, "no settings"); continue
    txt = t[0]
    # correction-level local fields
    fields = dict(re.findall(r'^(Local[A-Za-z0-9]+) = ([^\n,]+)', txt, flags=re.M))
    print(base, "corr=", txt.count("CorrectionID"), "aggregate=", txt.count("Mask/Aggregate"),
          "paint=", txt.count('What = "Mask/Paint"'), "image=", txt.count('What = "Mask/Image"'))
    print("   LocalExposure2012=%s LocalShadows2012=%s LocalHighlights2012=%s LocalTexture=%s" % (
        fields.get("LocalExposure2012"), fields.get("LocalShadows2012"), fields.get("LocalHighlights2012"), fields.get("LocalTexture")))
con.close(); shutil.rmtree(tmp, ignore_errors=True)
