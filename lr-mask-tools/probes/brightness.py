from PIL import Image, ImageStat
import os
from pathlib import Path
fr = Path(os.environ["TEMP"]) / "lrmask_frames"
for p in sorted(fr.glob("*.jpg")):
    im = Image.open(p).convert("L")
    im = im.resize((400, int(400*im.size[1]/im.size[0])))
    st = ImageStat.Stat(im)
    print(f"{p.name}  mean={st.mean[0]:6.1f}  std={st.stddev[0]:5.1f}  size={Image.open(p).size}")
