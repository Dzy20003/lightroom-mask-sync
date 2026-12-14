# -*- coding: utf-8 -*-
"""Component-level dump of Lightroom mask corrections for one baseName."""
import os, re, shutil, sqlite3, sys, tempfile
from pathlib import Path

BASE = sys.argv[1] if len(sys.argv) > 1 else "_DSC0491"
CATALOG = r"C:\Users\28013\Pictures\Lightroom\Lightroom Catalog.lrcat"

tmp = Path(tempfile.mkdtemp(prefix="lrmask_comp_"))
for sfx in ["", "-wal", "-shm"]:
    s = CATALOG + sfx
    if os.path.exists(s):
        shutil.copy2(s, tmp / ("cat.lrcat" + sfx))
con = sqlite3.connect(f"file:{(tmp/'cat.lrcat').as_posix()}?mode=ro", uri=True)
row = con.execute("""SELECT s.text FROM Adobe_imageDevelopSettings s
  JOIN Adobe_images i ON i.id_local = s.image JOIN AgLibraryFile f ON f.id_local = i.rootFile
  WHERE f.baseName = ? AND s.text LIKE '%MaskGroupBasedCorrections%' LIMIT 1""", (BASE,)).fetchone()
con.close(); shutil.rmtree(tmp, ignore_errors=True)

if not row:
    print("NO MASK DATA for", BASE); raise SystemExit(1)
t = row[0]


def match_brace(s, i):
    """i indexes '{'; return index of matching '}'."""
    depth = 0
    n = len(s)
    while i < n:
        c = s[i]
        if c == '"':
            i += 1
            while i < n and s[i] != '"':
                if s[i] == '\\':
                    i += 1
                i += 1
        elif c == '{':
            depth += 1
        elif c == '}':
            depth -= 1
            if depth == 0:
                return i
        i += 1
    return -1


def sub_blocks(block):
    """Immediate child {...} blocks of a block body, outer braces stripped."""
    block = block.strip()
    if block.startswith("{") and match_brace(block, 0) == len(block) - 1:
        block = block[1:-1]
    out = []
    i = 0
    n = len(block)
    while i < n:
        if block[i] == '"':
            i += 1
            while i < n and block[i] != '"':
                if block[i] == '\\':
                    i += 1
                i += 1
            i += 1
            continue
        if block[i] == '{':
            j = match_brace(block, i)
            if j < 0:
                break
            out.append(block[i:j + 1])
            i = j + 1
            continue
        i += 1
    return out


root = t.find("MaskGroupBasedCorrections")
if root < 0:
    print("no MaskGroupBasedCorrections"); raise SystemExit(1)
open_ = t.find("{", root)
end = match_brace(t, open_)
body = t[open_:end + 1]
corrections = sub_blocks(body)
print(f"{BASE}: {len(corrections)} correction(s)")
for ci, cor in enumerate(corrections, 1):
    name = re.search(r'CorrectionName = "([^"]*)"', cor)
    cid = re.search(r'CorrectionID = "([^"]*)"', cor)
    mid = re.search(r'MaskGroupID = "([^"]*)"', cor)
    print(f"\n_correction {ci}: name={name.group(1) if name else '?'} id={cid.group(1) if cid else '?'} group={mid.group(1) if mid else '?'}")
    masks_i = cor.find("CorrectionMasks")
    if masks_i < 0:
        print("   (no CorrectionMasks)"); continue
    mo = cor.find("{", masks_i)
    me = match_brace(cor, mo)
    print(f"   masks block: {mo}..{me} len={me - mo + 1} head={cor[mo:mo+80]!r}")
    comps = sub_blocks(cor[mo:me + 1])
    print(f"   components: {len(comps)}")
    for k, c in enumerate(comps, 1):
        what = re.search(r'What = "([^"]*)"', c)
        blend = re.search(r'MaskBlendMode = (\d+)', c)
        st = re.search(r'MaskSubType = (\d+)', c)
        inv = re.search(r'MaskInverted = (true|false)', c)
        ref = re.search(r'ReferencePoint = "([\d.eE+-]+) ([\d.eE+-]+)"', c)
        org = re.search(r'Origin = "([\d.eE+-]+) ([\d.eE+-]+)"', c)
        dabs = re.findall(r'd = "([\d.eE+-]+) ([\d.eE+-]+)"', c)
        rad = re.findall(r'r = ([\d.eE+-]+)', c)
        digest = re.search(r'MaskDigest = "([^"]*)"', c)
        print(f"   [{k}] what={what.group(1) if what else '?'} subtype={st.group(1) if st else '-'} "
              f"blend={blend.group(1) if blend else '-'} inverted={inv.group(1) if inv else '-'}")
        if ref: print(f"       ReferencePoint=({ref.group(1)}, {ref.group(2)})")
        if org: print(f"       Origin=({org.group(1)}, {org.group(2)})")
        if dabs:
            print(f"       dabs={len(dabs)} first=({dabs[0][0]}, {dabs[0][1]}) last=({dabs[-1][0]}, {dabs[-1][1]}) r={rad[:3]}")
        if digest: print(f"       digest=...{digest.group(1)[-12:]}")
