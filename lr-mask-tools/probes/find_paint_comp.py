# -*- coding: utf-8 -*-
import os, re, shutil, sqlite3, sys, tempfile
from pathlib import Path
CATALOG = r"C:\Users\28013\Pictures\Lightroom\Lightroom Catalog.lrcat"
tmp = Path(tempfile.mkdtemp(prefix="lrmask_fp_"))
for sfx in ["", "-wal", "-shm"]:
    s = CATALOG + sfx
    if os.path.exists(s):
        shutil.copy2(s, tmp / ("cat.lrcat" + sfx))
con = sqlite3.connect(f"file:{(tmp/'cat.lrcat').as_posix()}?mode=ro", uri=True)
rows = con.execute("""SELECT f.baseName, s.text FROM Adobe_imageDevelopSettings s
  JOIN Adobe_images i ON i.id_local = s.image JOIN AgLibraryFile f ON f.id_local = i.rootFile
  WHERE s.text LIKE '%MaskGroupBasedCorrections%'""").fetchall()
con.close(); shutil.rmtree(tmp, ignore_errors=True)
print("photos with masks:", len(rows))

def match_brace(s, i):
    depth = 0; n = len(s)
    while i < n:
        c = s[i]
        if c == '"':
            i += 1
            while i < n and s[i] != '"':
                if s[i] == '\\': i += 1
                i += 1
        elif c == '{': depth += 1
        elif c == '}':
            depth -= 1
            if depth == 0: return i
        i += 1
    return -1

def children(block):
    block = block.strip()
    if block.startswith("{") and match_brace(block, 0) == len(block) - 1:
        block = block[1:-1]
    out, i, n = [], 0, len(block)
    while i < n:
        if block[i] == '"':
            i += 1
            while i < n and block[i] != '"':
                if block[i] == '\\': i += 1
                i += 1
            i += 1; continue
        if block[i] == '{':
            j = match_brace(block, i)
            out.append(block[i:j+1]); i = j + 1; continue
        i += 1
    return out

found = 0
for base, t in rows:
    i = t.find("MaskGroupBasedCorrections")
    o = t.find("{", i); e = match_brace(t, o)
    body = t[o:e+1]
    for cor in children(body):
        ci = cor.find("CorrectionMasks")
        if ci < 0: continue
        mo = cor.find("{", ci); me = match_brace(cor, mo)
        comps = children(cor[mo:me+1])
        for c in comps:
            # component-level What is at depth just inside component: check the component's own tail
            # crude: find What at the component's top level by scanning outside nested braces
            top = re.sub(r'\{(?:[^{}]|\{(?:[^{}]|\{(?:[^{}]|\{[^{}]*\})*\})*\})*\}', '{}', c, flags=re.S)
            m = re.search(r'What = "([^"]*)"', c)
            # print component skeleton keys (strip dabs content)
            if 'What = "Mask/Paint"' in c and c.count('What = ') == 1:
                found += 1
                if found <= 2:
                    short = re.sub(r'Dabs = \{[^{}]*\}', 'Dabs = { ... }', c, flags=re.S)
                    print("\n=====", base, "pure paint component len", len(c))
                    print(short[:1800])
                break
        if found >= 2: break
    if found >= 2: break
print("\nfound pure paint components:", found)
