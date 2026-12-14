# -*- coding: utf-8 -*-
import os, re, shutil, sqlite3, sys, tempfile
from pathlib import Path
BASE = sys.argv[1]
CATALOG = r"C:\Users\28013\Pictures\Lightroom\Lightroom Catalog.lrcat"
tmp = Path(tempfile.mkdtemp(prefix="lrmask_dp_"))
for sfx in ["", "-wal", "-shm"]:
    s = CATALOG + sfx
    if os.path.exists(s):
        shutil.copy2(s, tmp / ("cat.lrcat" + sfx))
con = sqlite3.connect(f"file:{(tmp/'cat.lrcat').as_posix()}?mode=ro", uri=True)
t = con.execute("""SELECT s.text FROM Adobe_imageDevelopSettings s
  JOIN Adobe_images i ON i.id_local = s.image JOIN AgLibraryFile f ON f.id_local = i.rootFile
  WHERE f.baseName = ? AND s.text LIKE '%MaskGroupBasedCorrections%' ORDER BY length(s.text) DESC LIMIT 1""", (BASE,)).fetchone()[0]
con.close(); shutil.rmtree(tmp, ignore_errors=True)

i = t.find("MaskGroupBasedCorrections")
o = t.find("{", i)
depth = 0
pos = o
n = len(t)
stack = []
out = []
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
        stack.append(pos)
    elif c == '}':
        if depth == 0:
            break
        depth -= 1
        stack.pop()
        if depth <= 2:
            out.append(("CLOSE", depth, pos - o, t[max(0, pos - 70):pos][-70:].replace("\n", " ")))
    else:
        if t.startswith("What = ", pos):
            m = re.match(r'What = "([^"]*)"', t[pos:pos + 40])
            out.append(("WHAT", depth, pos - o, m.group(1) if m else "?"))
        if t.startswith("ReferencePoint = ", pos):
            m = re.match(r'ReferencePoint = "([^"]*)"', t[pos:pos + 60])
            out.append(("REFPT", depth, pos - o, m.group(1) if m else "?"))
        if t.startswith("MaskName = ", pos):
            m = re.match(r'MaskName = "([^"]*)"', t[pos:pos + 80])
            out.append(("NAME", depth, pos - o, m.group(1) if m else "?"))
        if t.startswith("MaskSubType = ", pos):
            out.append(("SUBTYPE", depth, pos - o, t[pos + 14:pos + 18].strip()))
    pos += 1
for kind, d, p_, info in out:
    print(f"{kind:8s} depth={d:2d} off={p_:6d}  {info}")
