import os, re, shutil, sqlite3, tempfile
from pathlib import Path
CATALOG = r"C:\Users\28013\Pictures\Lightroom\Lightroom Catalog.lrcat"
tmp = Path(tempfile.mkdtemp(prefix="lrmask_c2_"))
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
blk = t[i:]
# walk corrections
for ci, corr in enumerate(re.finditer(r'CorrectionID = "([A-F0-9\-]+)"', blk)):
    start = corr.start()
    nxt = blk.find("CorrectionID = ", corr.end())
    seg = blk[start: nxt if nxt > 0 else len(blk)]
    nm = re.search(r'CorrectionName = "([^"]*)"', seg)
    print(f"--- correction {ci}  name={nm.group(1) if nm else '?'}  len={len(seg)}")
    for m in re.finditer(r'CorrectionMasks = \{(.*?)\n   \}', seg, re.S):
        body = m.group(1)
        for mi, comp in enumerate(re.split(r'What = "', body)):
            pass
        for wm in re.finditer(r'What = "(Mask/[A-Za-z]+)"', body):
            print("    component:", wm.group(1))
        if 'Mask/Paint' in body:
            dabs = re.findall(r'"(d [\d\.]+ [\d\.]+)"', body)
            r0 = re.search(r'ReferencePoint = "([^"]*)"', body)
            print(f"      paint dabs={len(dabs)} first={dabs[0] if dabs else '-'} ref={r0.group(1) if r0 else '-'}")
        if 'Mask/Image' in body:
            sub = re.search(r'MaskSubType = (\d+)', body)
            r0 = re.search(r'ReferencePoint = "([^"]*)"', body)
            dabs = re.findall(r'"(d [\d\.]+ [\d\.]+)"', body)
            print(f"      image subtype={sub.group(1) if sub else '-'} ref={r0.group(1) if r0 else '-'} dabs={len(dabs)} first={dabs[0] if dabs else '-'}")
    for wm in re.finditer(r'What = "(Mask/[A-Za-z]+)"', seg):
        pass
