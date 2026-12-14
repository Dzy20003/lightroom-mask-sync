import os, re, shutil, sqlite3, tempfile
from pathlib import Path
CATALOG = r"C:\Users\28013\Pictures\Lightroom\Lightroom Catalog.lrcat"
names = ["测试DSC_0395","测试DSC_0396","测试DSC_0398","测试DSC_0402","测试DSC_0404","测试DSC_0407","测试DSC_0408","测试DSC_0409","测试DSC_0415"]
tmp = Path(tempfile.mkdtemp(prefix="lrmask_ck_"))
for sfx in ["", "-wal", "-shm"]:
    s = CATALOG + sfx
    if os.path.exists(s): shutil.copy2(s, tmp / ("cat.lrcat" + sfx))
con = sqlite3.connect(f"file:{(tmp/'cat.lrcat').as_posix()}?mode=ro", uri=True)
for n in names:
    row = con.execute("""SELECT s.text FROM Adobe_imageDevelopSettings s
      JOIN Adobe_images i ON i.id_local = s.image
      JOIN AgLibraryFile f ON f.id_local = i.rootFile
      WHERE f.baseName = ? AND s.text LIKE '%MaskGroupBasedCorrections%' LIMIT 1""", (n,)).fetchone()
    if not row:
        print(f"{n}: NO MASK GROUP"); continue
    found = False
    for part in re.split(r'(?=CorrectionID = ")', row[0]):
        if 'MaskSubType = 0' in part and 'Mask/Image' in part:
            m = re.search(r'ReferencePoint = "([\d\.]+)\s+([\d\.]+)"', part)
            d = re.search(r'MaskDigest = "([A-F0-9]+)"', part)
            og = re.search(r'Origin = "([^"]+)"', part)
            print(f"{n}: ref={m.group(1) if m else None},{m.group(2) if m else None}  origin={og.group(1) if og else 'absent'}  digest={'yes' if d else 'no'}")
            found = True
    if not found: print(f"{n}: no object mask")
con.close(); shutil.rmtree(tmp, ignore_errors=True)
