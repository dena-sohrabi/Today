#!/usr/bin/env python3
"""Render Starlight's photographic flower on a sunshine glass Dock tile.
Run: uv run --with pillow --with numpy scripts/icon.py
"""
from pathlib import Path
import numpy as np
from PIL import Image, ImageDraw, ImageFilter, ImageEnhance

root = Path(__file__).resolve().parents[1]
assets = root / 'assets'
source = Image.open(assets / 'orchid-flower-original.png').convert('RGB')
a = np.asarray(source).astype(float)
# The supplied image has a white backdrop; retain pale interior petal detail.
near_white = Image.fromarray(np.uint8(np.min(a, axis=2) > 236) * 255)
ImageDraw.floodfill(near_white, (0, 0), 128, thresh=0)
background = np.asarray(near_white) == 128
alpha = np.where(background, 0.0, np.clip((255 - np.min(a, axis=2)) / 55, 0, 1))
# Remove white contamination from antialiased cutout edges.
clean_rgb = np.clip((a - 255 * (1-alpha[...,None])) / np.maximum(alpha[...,None], .001), 0, 255)
cut = Image.fromarray(np.dstack([clean_rgb.astype('uint8'), np.uint8(alpha * 255)]), 'RGBA')
cut = cut.crop(cut.getbbox())
cut.save(assets / 'orchid-flower-cutout.png')

S = 1024
y, x = np.mgrid[0:S, 0:S] / (S - 1)
# Warm sunshine at the base, milky lemon at the upper glass surface.
t = np.clip(y * .85 + x * .15, 0, 1)[..., None]
top = np.array([255, 248, 183.])
bottom = np.array([247, 192, 47.])
rgb = top * (1 - t) + bottom * t
bloom = np.exp(-((x - .2)**2 + (y - .17)**2) / .055)[..., None]
rgb = np.clip(rgb + bloom * 21, 0, 255)
mask = Image.new('L', (S, S))
ImageDraw.Draw(mask).rounded_rectangle((70, 70, 954, 954), radius=200, fill=255)
tile = Image.fromarray(np.uint8(rgb)).convert('RGBA')
tile.putalpha(mask)
canvas = Image.new('RGBA', (S, S))
shadow = Image.new('RGBA', (S, S), (122, 83, 13, 0))
sm = Image.new('L', (S, S))
sm.paste(mask, (0, 12))
shadow.putalpha(sm.filter(ImageFilter.GaussianBlur(16)).point(lambda v: int(v*.20)))
canvas.alpha_composite(shadow)
canvas.alpha_composite(tile)
# Large curved reflection, restrained enough not to obscure the flower.
sheen = Image.new('RGBA', (S,S))
sy, sx = np.mgrid[0:S,0:S]
reflection = np.clip(1 - ((sy - 55 + .14 * sx) / 525), 0, 1) ** 2 * 95
reflection *= np.asarray(mask) / 255
sheen.putalpha(Image.fromarray(np.uint8(reflection)))
sheen.paste((255,255,255), (0,0,S,S), sheen.getchannel('A'))
# Directly construct white RGBA with the intended alpha.
sheen = Image.new('RGBA',(S,S),(255,255,255,0))
sheen.putalpha(Image.fromarray(np.uint8(reflection)))
canvas.alpha_composite(sheen)
# Fine refractive rims, brightest at the upper edge.
rim = Image.new('RGBA',(S,S))
d = ImageDraw.Draw(rim)
d.rounded_rectangle((73,73,951,951),radius=197,outline=(255,255,238,165),width=4)
d.rounded_rectangle((80,80,944,944),radius=190,outline=(255,251,198,70),width=2)
canvas.alpha_composite(rim)

cut = cut.resize((700, round(cut.height * 700 / cut.width)), Image.Resampling.LANCZOS)
px, py = (S-cut.width)//2, (S-cut.height)//2 + 5
flower_shadow = Image.new('L',(S,S))
flower_shadow.paste(cut.getchannel('A'), (px+1,py+22))
shadow = Image.new('RGBA',(S,S),(129,75,24,0))
shadow.putalpha(flower_shadow.filter(ImageFilter.GaussianBlur(19)).point(lambda v:int(v*.25)))
canvas.alpha_composite(shadow)
canvas.alpha_composite(cut,(px,py))
canvas.save(assets / 'Starlight-icon-preview.png')
out = assets / 'Starlight.iconset'
out.mkdir(exist_ok=True)
for size in [16,32,128,256,512]:
    for scale in [1,2]:
        suffix = '@2x' if scale==2 else ''
        canvas.resize((size*scale,size*scale),Image.Resampling.LANCZOS).save(out/f'icon_{size}x{size}{suffix}.png')
print(assets / 'Starlight-icon-preview.png')
