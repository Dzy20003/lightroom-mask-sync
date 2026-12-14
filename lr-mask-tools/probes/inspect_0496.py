import os, re, shutil, sqlite3, tempfile
from pathlib import Path
CATALOG = r"C:\Users\28013\Pictures\Lightroom\Lightroom Catalog.lrcat"
tmp = Path(tempfile.mkdtemp(prefix="lrmask_0496_"))
for sfx in ["", "-wal", "-shm"]:
    s = CATALOG + sfx
    if os.path.exists(s): shutil.copy2(s, tmp / ("cat.lrcat" + sfx))
con = sqlite3.connect(f"file:{(tmp/'cat.lrcat').as_posix()}?mode=ro", uri=True)
rows = con.execute("""SELECT f.baseName, s.text FROM Adobe_imageDevelopSettings s
  JOIN Adobe_images i ON i.id_local = s.image JOIN AgLibraryFile f ON f.id_local = i.rootFile
  WHERE f.baseName LIKE '%DSC049%' AND s.text LIKE '%MaskGroupBasedCorrections%'
  ORDER BY f.baseName""").fetchall()
con.close(); shutil.rmtree(tmp, ignore_errors=True)
print("photos with masks around 049x:")
for name, t in rows:
    obj = len(re.findall(r'MaskSubType = 0', t))
    print(f"  {name}: object components={obj}")
if not any('0496' in r[0] for r in rows):
    print("NOTE: no mask found on _DSC0496")
for name, t in rows:
    if '0496' not in name: continue
    start = t.find("MaskGroupBasedCorrections")
    body = t[start:]
    idx = [m.start() for m in re.finditer(r'CorrectionID = "', body)]
    print(f"\n{name}: {len(idx)} correction(s)")
    for n, s0 in enumerate(idx):
        s1 = idx[n+1] if n+1 < len(idx) else len(body)
        seg = body[s0:s1]
        nm = re.search(r'CorrectionName = "([^"]*)"', seg)
        head = seg[:seg.find("CorrectionName")] if "CorrectionName" in seg else seg
        kinds = re.findall(r'What = "(Mask/[A-Za-z]+)"', head)
        refs = re.findall(r'ReferencePoint = "([\d\.]+) ([\d\.]+)"', head)
        blend = re.findall(r'MaskBlendMode = (\d+)', head)
        print(f"  correction {n} name={nm.group(1) if nm else '?'} components={kinds} blend={blend} refs={refs}")
