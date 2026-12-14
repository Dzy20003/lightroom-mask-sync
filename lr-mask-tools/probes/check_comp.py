import os, re, shutil, sqlite3, tempfile
from pathlib import Path
CATALOG = r"C:\Users\28013\Pictures\Lightroom\Lightroom Catalog.lrcat"
tmp = Path(tempfile.mkdtemp(prefix="lrmask_comp_"))
for sfx in ["", "-wal", "-shm"]:
    s = CATALOG + sfx
    if os.path.exists(s): shutil.copy2(s, tmp / ("cat.lrcat" + sfx))
con = sqlite3.connect(f"file:{(tmp/'cat.lrcat').as_posix()}?mode=ro", uri=True)
for n in ["测试DSC_0398", "测试DSC_0407"]:
    row = con.execute("""SELECT s.text FROM Adobe_imageDevelopSettings s
      JOIN Adobe_images i ON i.id_local = s.image JOIN AgLibraryFile f ON f.id_local = i.rootFile
      WHERE f.baseName = ? AND s.text LIKE '%MaskGroupBasedCorrections%' LIMIT 1""", (n,)).fetchone()
    print("="*8, n)
    if not row: print("  none"); continue
    for ci, part in enumerate(re.split(r'(?=CorrectionID = ")', row[0])):
        if 'CorrectionID' not in part: continue
        name = re.search(r'CorrectionName = "([^"]*)"', part)
        for m in re.finditer(r'\{ FullMaskSize[^{}]*?What = "([^"]+)" \}', part):
            print(f"  corr{ci} '{name.group(1) if name else '?'}' component What={m.group(1)}")
        for m in re.finditer(r'What = "(Mask/[A-Za-z]+)"', part):
            pass
    for m in re.finditer(r'What = "(Mask/[A-Za-z]+)"', row[0]):
        print("   what:", m.group(1))
con.close(); shutil.rmtree(tmp, ignore_errors=True)
