# -*- coding: utf-8 -*-
import os, shutil, sqlite3, sys, tempfile
from pathlib import Path
BASE = sys.argv[1]
CATALOG = r"C:\Users\28013\Pictures\Lightroom\Lightroom Catalog.lrcat"
tmp = Path(tempfile.mkdtemp(prefix="lrmask_dbg_"))
for sfx in ["", "-wal", "-shm"]:
    s = CATALOG + sfx
    if os.path.exists(s):
        shutil.copy2(s, tmp / ("cat.lrcat" + sfx))
con = sqlite3.connect(f"file:{(tmp/'cat.lrcat').as_posix()}?mode=ro", uri=True)
t = con.execute("""SELECT s.text FROM Adobe_imageDevelopSettings s
  JOIN Adobe_images i ON i.id_local = s.image JOIN AgLibraryFile f ON f.id_local = i.rootFile
  WHERE f.baseName = ? AND s.text LIKE '%MaskGroupBasedCorrections%' ORDER BY length(s.text) DESC LIMIT 1""", (BASE,)).fetchone()[0]
con.close(); shutil.rmtree(tmp, ignore_errors=True)

i = t.find("CorrectionMasks")
o = t.find("{", i)
depth = 0
pos = o
instr = False
closes = []
n = len(t)
while pos < n:
    c = t[pos]
    if c == '"':
        pos += 1
        while pos < n and t[pos] != '"':
            if t[pos] == '\\':
                pos += 1
            pos += 1
        pos += 1
        continue
    if c == '{':
        depth += 1
    elif c == '}':
        depth -= 1
        if depth == 1:
            closes.append(pos)
        if depth == 0:
            print("outer close at", pos, "region len", pos - o + 1)
            break
    pos += 1
print("depth-1 closes (component ends):", closes[:10])
print("\n---- context around first close ----")
print(t[closes[0] - 400:closes[0] + 200])
print("\n---- total braces ----")
print("open:", t[o:pos+1].count("{"), "close:", t[o:pos+1].count("}"))
print("quotes:", t[o:pos+1].count('"'))
