from PIL import Image
import os
from pathlib import Path
fr = Path(os.environ["TEMP"]) / "lrmask_frames"
for p in sorted(fr.glob("*.jpg")):
    im = Image.open(p)
    print(f"{p.name}  {im.size[0]}x{im.size[1]}  {p.stat().st_size//1024}KB")
