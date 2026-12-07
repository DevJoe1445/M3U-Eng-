"""Gera a logo e o icone do app a partir da arte original (fundo transparente)."""
import sys, json, os
from PIL import Image, ImageDraw, ImageFilter
src, out = sys.argv[1], sys.argv[2]
logo = Image.open(src).convert("RGBA")
# corta so a area com pixels bem visiveis
alpha = logo.split()[3].point(lambda a: 255 if a > 40 else 0)
logo = logo.crop(alpha.getbbox())
ls = os.path.join(out, "Logo.imageset")
w = 1200
logo.resize((w, round(logo.height * w / logo.width)), Image.LANCZOS).save(os.path.join(ls, "logo.png"), optimize=True)
json.dump({"images": [{"filename": "logo.png", "idiom": "universal"}], "info": {"author": "xcode", "version": 1}},
          open(os.path.join(ls, "Contents.json"), "w"), indent=2)
# icone 1024 sem transparencia: fundo roxo escuro com brilho
S = 1024
bg = Image.new("RGB", (S, S), (10, 6, 24))
glow = Image.new("L", (S, S), 0)
ImageDraw.Draw(glow).ellipse((90, 160, S - 90, S - 160), fill=255)
glow = glow.filter(ImageFilter.GaussianBlur(160))
bg = Image.composite(Image.new("RGB", (S, S), (88, 28, 180)), bg, glow)
lw = int(S * 0.92)
lg = logo.resize((lw, round(logo.height * lw / logo.width)), Image.LANCZOS)
bg.paste(lg, ((S - lg.width) // 2, (S - lg.height) // 2 + 10), lg)
ic = os.path.join(out, "AppIcon.appiconset")
bg.save(os.path.join(ic, "icon.png"), optimize=True)
json.dump({"images": [{"filename": "icon.png", "idiom": "universal", "platform": "ios", "size": "1024x1024"}],
           "info": {"author": "xcode", "version": 1}}, open(os.path.join(ic, "Contents.json"), "w"), indent=2)
print("ok", logo.size)
