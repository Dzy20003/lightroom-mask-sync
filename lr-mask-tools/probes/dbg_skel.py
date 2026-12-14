# -*- coding: utf-8 -*-
import os, re, shutil, sqlite3, sys, tempfile
from pathlib import Path
BASE = sys.argv[1]
CATALOG = r"C:\Users\28013\Pictures\Lightroom\Lightroom Catalog.lrcat"
tmp = Path(tempfile.mkdtemp(prefix="lrmask_sk_"))
for sfx in ["", "-wal", "-shm"]:
    s = CATALOG + sfx
    if os.path.exists(s):
        shutil.copy2(s, tmp / ("cat.lrcat" + sfx))
con = sqlite3.connect(f"file:{(tmp/'cat.lrcat').as_posix()}?mode=ro", uri=True)
t = con.execute("""SELECT s.text FROM Adobe_imageDevelopSettings s
  JOIN Adobe_images i ON i.id_local = s.image JOIN AgLibraryFile f ON f.id_local = i.rootFile
  WHERE f.baseName = ? AND s.text LIKE '%MaskGroupBasedCorrections%' ORDER BY length(s.text) DESC LIMIT 1""", (BASE,)).fetchone()[0]
con.close(); shutil.rmtree(tmp, ignore_errors=True)

start = t.find("CorrectionMasks")
end = t.find("CorrectionName", start)
seg = t[start:end + 60]
depth = 0
pos = 0
n = len(seg)
events = []
while pos < n:
    c = seg[pos]
    if c == '"':
        q0 = pos
        pos += 1
        while pos < n and seg[pos] != '"':
            if seg[pos] == '\\':
                pos += 1
            pos += 1
        pos += 1
        continue
    if c == '{':
        depth += 1
        events.append(("open", depth, pos))
    elif c == '}':
        events.append(("close", depth - 1, pos))
        depth -= 1
    pos += 1

print("events:", len(events))
for kind, d, p in events:
    if kind == "open" and d > 3:
        continue
    near = seg[p:p + 60].replace("\n", " ")
    print(f"{kind:5s} d={d} p={p} {near[:60]!r}")
