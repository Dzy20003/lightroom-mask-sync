from PIL import Image, ImageDraw
import os
f = os.path.join(os.environ["TEMP"], "lrmask_frames", "0000_测试DSC_0395.jpg")
im = Image.open(f).convert("RGB")
w, h = im.size
print("frame", w, h)
px, py_ = 0.4375 * w, 0.480938 * h
print("seed px", round(px), round(py_))
box = (int(px - 200), int(py_ - 200), int(px + 200), int(py_ + 200))
crop = im.crop(box).resize((400, 400), Image.LANCZOS)
d = ImageDraw.Draw(crop)
d.line([200 - 12, 200, 200 + 12, 200], fill=(255, 0, 0), width=3)
d.line([200, 200 - 12, 200, 200 + 12], fill=(255, 0, 0), width=3)
out = os.path.join(os.path.dirname(__file__), "review", "seed_crop.png")
crop.save(out)
print("saved", out)
