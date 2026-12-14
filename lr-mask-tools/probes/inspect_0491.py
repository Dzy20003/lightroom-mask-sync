import os, re, shutil, sqlite3, tempfile
from pathlib import Path
CATALOG = r"C:\Users\28013\Pictures\Lightroom\Lightroom Catalog.lrcat"
tmp = Path(tempfile.mkdtemp(prefix="lrmask_multi_"))
for sfx in ["", "-wal", "-shm"]:
    s = CATALOG + sfx
    if os.path.exists(s): shutil.copy2(s, tmp / ("cat.lrcat" + sfx))
con = sqlite3.connect(f"file:{(tmp/'cat.lrcat').as_posix()}?mode=ro", uri=True)
row = con.execute("""SELECT s.text FROM Adobe_imageDevelopSettings s
  JOIN Adobe_images i ON i.id_local = s.image
  JOIN AgLibraryFile f ON f.id_local = i.rootFile
  WHERE f.baseName = '_DSC0491' LIMIT 1""").fetchone()
con.close(); shutil.rmtree(tmp, ignore_errors=True)
if not row:
    print("no settings for _DSC0491"); raise SystemExit
t = row[0]
print("settings len", len(t))
for ci, corr in enumerate(re.split(r'(?=CorrectionID = ")', t)):
    if 'CorrectionID' not in corr: continue
    name = re.search(r'CorrectionName = "([^"]*)"', corr)
    kinds = re.findall(r'What = "(Mask/[A-Za-z]+)"', corr)
    if not kinds: continue
    print(f"--- correction {ci} name={name.group(1) if name else '?'} kinds={kinds}")
    for mi, comp in enumerate(re.finditer(r'\{ FullMaskSize.*?What = "Mask/[A-Za-z]+" \}', corr, re.S)):
        seg = comp.group(0)
        what = re.search(r'What = "(Mask/[A-Za-z]+)"', seg).group(1)
        sub = re.search(r'MaskSubType = (\d+)', seg)
        rp = re.search(r'ReferencePoint = "([^"]*)"', seg)
        dabs = re.findall(r'"(d [\d\.]+ [\d\.]+)"', seg)
        print(f"    comp{mi}: {what} subtype={sub.group(1) if sub else '-'} ref={rp.group(1) if rp else '-'} dabs={len(dabs)}")
