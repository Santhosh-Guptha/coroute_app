# usage: python sheet.py out.png img1 img2 ...  -> contact sheet, 4 thumbnails (270 px wide) per row, labelled
import sys
from PIL import Image, ImageDraw
out, files = sys.argv[1], sys.argv[2:]
W, cols = 270, 4
thumbs = []
for f in files:
    im = Image.open(f).convert('RGB')
    thumbs.append((f, im.resize((W, int(im.height * W / im.width)))))
H = max(t.height for _, t in thumbs) + 22
rows = (len(thumbs) + cols - 1) // cols
sheet = Image.new('RGB', (cols * (W + 6), rows * H), 'white')
d = ImageDraw.Draw(sheet)
for i, (f, t) in enumerate(thumbs):
    x, y = (i % cols) * (W + 6), (i // cols) * H
    sheet.paste(t, (x, y + 20))
    d.text((x + 2, y + 4), f.replace(chr(92), '/').split('/')[-1][:40], fill='black')
sheet.save(out)
