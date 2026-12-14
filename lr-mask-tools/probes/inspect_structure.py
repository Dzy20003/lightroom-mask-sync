import os, re, shutil, sqlite3, tempfile
from pathlib import Path
CATALOG = r"C:\Users\28013\Pictures\Lightroom\Lightroom Catalog.lrcat"
tmp = Path(tempfile.mkdtemp(prefix="lrmask_struct_"))
for sfx in ["", "-wal", "-shm"]:
    s = CATALOG + sfx
    if os.path.exists(s): shutil.copy2(s, tmp / ("cat.lrcat" + sfx))
con = sqlite3.connect(f"file:{(tmp/'cat.lrcat').as_posix()}?mode=ro", uri=True)
row = con.execute("""SELECT s.text FROM Adobe_imageDevelopSettings s
  JOIN Adobe_images i ON i.id_local = s.image JOIN AgLibraryFile f ON f.id_local = i.rootFile
  WHERE f.baseName = '_DSC0491' AND s.text LIKE '%MaskGroupBasedCorrections%' LIMIT 1""").fetchone()
con.close(); shutil.rmtree(tmp, ignore_errors=True)
t = row[0]
start = t.find("MaskGroupBasedCorrections")
body = t[start:]
# split into corrections by CorrectionID, keeping only the CorrectionMasks region
idx = [m.start() for m in re.finditer(r'CorrectionID = "', body)]
print("corrections:", len(idx))
for n, s0 in enumerate(idx):
    s1 = idx[n+1] if n+1 < len(idx) else len(body)
    seg = body[s0:s1]
    name = re.search(r'CorrectionName = "([^"]*)"', seg)
    masks_region = seg[:seg.find("CorrectionName")] if "CorrectionName" in seg else seg
    kinds = re.findall(r'What = "(Mask/[A-Za-z]+)"', masks_region)
    refs = re.findall(r'ReferencePoint = "([\d\.]+) ([\d\.]+)"', masks_region)
    blend = re.findall(r'MaskBlendMode = (\d+)', masks_region)
    print(f"  correction {n}: name={name.group(1) if name else '?'}")
    print(f"    components={kinds}")
    print(f"    blendModes={blend}  refPoints={refs}")
