import os, re, shutil, sqlite3, tempfile
from pathlib import Path
CATALOG = r"C:\Users\28013\Pictures\Lightroom\Lightroom Catalog.lrcat"
tmp = Path(tempfile.mkdtemp(prefix="lrmask_m3_"))
for sfx in ["", "-wal", "-shm"]:
    s = CATALOG + sfx
    if os.path.exists(s): shutil.copy2(s, tmp / ("cat.lrcat" + sfx))
con = sqlite3.connect(f"file:{(tmp/'cat.lrcat').as_posix()}?mode=ro", uri=True)
rows = con.execute("""SELECT s.text FROM Adobe_imageDevelopSettings s
  JOIN Adobe_images i ON i.id_local = s.image
  JOIN AgLibraryFile f ON f.id_local = i.rootFile
  WHERE f.baseName = '_DSC0491' AND s.text LIKE '%MaskGroupBasedCorrections%'""").fetchall()
con.close(); shutil.rmtree(tmp, ignore_errors=True)
print("rows with masks:", len(rows))
t = rows[0][0]
print("len", len(t))
# count object components and show each
objs = []
for m in re.finditer(r'ReferencePoint = "([\d\.]+)\s+([\d\.]+)"', t):
    objs.append(m.groups())
print("ReferencePoints found:", objs)
print("MaskSubType values:", re.findall(r'MaskSubType = (\d+)', t))
print("What kinds:", re.findall(r'What = "(Mask/[A-Za-z]+)"', t))
seg = t[t.find("MaskGroupBasedCorrections"):][:1800]
seg = re.sub(r'("d [\d\. ]+",\s*){3,}', '<dabs> ', seg)
print(seg)
