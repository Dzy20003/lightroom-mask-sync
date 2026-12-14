import os, re, shutil, sqlite3, sys, tempfile
from pathlib import Path
CATALOG = r"C:\Users\28013\Pictures\Lightroom\Lightroom Catalog.lrcat"
name = sys.argv[1]
tmp = Path(tempfile.mkdtemp(prefix="lrmask_cat_"))
for sfx in ["", "-wal", "-shm"]:
    s = CATALOG + sfx
    if os.path.exists(s): shutil.copy2(s, tmp / ("cat.lrcat" + sfx))
con = sqlite3.connect(f"file:{(tmp/'cat.lrcat').as_posix()}?mode=ro", uri=True)
row = con.execute("""SELECT s.text FROM Adobe_imageDevelopSettings s
  JOIN Adobe_images i ON i.id_local = s.image
  JOIN AgLibraryFile f ON f.id_local = i.rootFile
  WHERE f.baseName = ? AND s.text LIKE '%MaskGroupBasedCorrections%' LIMIT 1""", (name,)).fetchone()
con.close(); shutil.rmtree(tmp, ignore_errors=True)
if not row:
    print("NO_MASK"); sys.exit(1)
for part in re.split(r'(?=CorrectionID = ")', row[0]):
    if 'MaskSubType = 0' in part and 'Mask/Image' in part:
        m = re.search(r'ReferencePoint = "([\d\.]+)\s+([\d\.]+)"', part)
        d = re.findall(r'"(d [\d\.]+ [\d\.]+)"', part)
        if m:
            xs = [float(x.split()[1]) for x in d]; ys = [float(x.split()[2]) for x in d]
            bb = f"{min(xs):.4f},{min(ys):.4f},{max(xs):.4f},{max(ys):.4f}" if xs else ""
            print(f"{m.group(1)} {m.group(2)} {bb} {len(d)}")
            sys.exit(0)
print("NO_OBJECT_MASK")
