import os, shutil, sqlite3, tempfile
from pathlib import Path
CATALOG = r"C:\Users\28013\Pictures\Lightroom\Lightroom Catalog.lrcat"
names = ["测试DSC_0395","测试DSC_0396","测试DSC_0398","测试DSC_0402","测试DSC_0404","测试DSC_0407","测试DSC_0408","测试DSC_0409","测试DSC_0415"]
tmp = Path(tempfile.mkdtemp(prefix="lrmask_st_"))
for sfx in ["", "-wal", "-shm"]:
    s = CATALOG + sfx
    if os.path.exists(s): shutil.copy2(s, tmp / ("cat.lrcat" + sfx))
con = sqlite3.connect(f"file:{(tmp/'cat.lrcat').as_posix()}?mode=ro", uri=True)
q = """SELECT f.baseName, s.hasMasks, s.hasAIMasks, s.aiUpdateRequiredStatus, s.maskTypeStatus, s.hasBigData, length(s.text)
FROM Adobe_imageDevelopSettings s
JOIN Adobe_images i ON i.id_local = s.image
JOIN AgLibraryFile f ON f.id_local = i.rootFile
WHERE f.baseName LIKE '测试DSC_04%' OR f.baseName LIKE '测试DSC_039%'"""
print(f"{'name':<16}{'hasMasks':<10}{'hasAIMasks':<12}{'aiUpdateReq':<18}{'maskTypeStatus':<18}{'bigData':<9}{'len'}")
for r in con.execute(q):
    print(f"{r[0]:<16}{r[1]!s:<10}{r[2]!s:<12}{r[3]!s:<18}{r[4]!s:<18}{r[5]!s:<9}{r[6]}")
con.close(); shutil.rmtree(tmp, ignore_errors=True)
