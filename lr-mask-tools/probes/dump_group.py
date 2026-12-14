import os, re, shutil, sqlite3, tempfile
from pathlib import Path
CATALOG = r"C:\Users\28013\Pictures\Lightroom\Lightroom Catalog.lrcat"
tmp = Path(tempfile.mkdtemp(prefix="lrmask_r_"))
for sfx in ["", "-wal", "-shm"]:
    s = CATALOG + sfx
    if os.path.exists(s): shutil.copy2(s, tmp / ("cat.lrcat" + sfx))
con = sqlite3.connect(f"file:{(tmp/'cat.lrcat').as_posix()}?mode=ro", uri=True)
row = con.execute("""SELECT s.text FROM Adobe_imageDevelopSettings s
  JOIN Adobe_images i ON i.id_local = s.image JOIN AgLibraryFile f ON f.id_local = i.rootFile
  WHERE f.baseName = '测试DSC_0398' AND s.text LIKE '%MaskGroupBasedCorrections%' LIMIT 1""").fetchone()
con.close(); shutil.rmtree(tmp, ignore_errors=True)
t = row[0]
i = t.find("MaskGroupBasedCorrections")
seg = t[i:i+3200]
# collapse the giant dab lists so the structure is readable
seg = re.sub(r'("d [\d\. ]+",\s*){3,}', '<many dabs> ', seg)
print(seg)
