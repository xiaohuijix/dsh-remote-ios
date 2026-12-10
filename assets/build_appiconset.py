"""生成 iOS AppIcon.appiconset（无 alpha，白底）。"""
from PIL import Image, ImageDraw
import json
import os

SRC = r'F:\dsh\assets\icon-1024.png'
OUT_DIR = r'F:\dsh\DSHRemote\Assets.xcassets\AppIcon.appiconset'
os.makedirs(OUT_DIR, exist_ok=True)

base = Image.open(SRC).convert('RGBA')

# iOS 图标不允许 alpha：铺白底后转 RGB
flat = Image.new('RGBA', base.size, (255, 255, 255, 255))
flat.alpha_composite(base)
base = flat.convert('RGB')

specs = [
    ('iphone', '20x20', '2x', 40),
    ('iphone', '20x20', '3x', 60),
    ('iphone', '29x29', '2x', 58),
    ('iphone', '29x29', '3x', 87),
    ('iphone', '40x40', '2x', 80),
    ('iphone', '40x40', '3x', 120),
    ('iphone', '60x60', '2x', 120),
    ('iphone', '60x60', '3x', 180),
    ('ios-marketing', '1024x1024', '1x', 1024),
]

images = []
for idiom, size, scale, px in specs:
    name = f'icon-{size}@{scale}.png' if idiom != 'ios-marketing' else 'icon-1024.png'
    resized = base.resize((px, px), Image.LANCZOS)
    resized.save(os.path.join(OUT_DIR, name), 'PNG')
    images.append({'idiom': idiom, 'size': size, 'scale': scale, 'filename': name})
    print('  生成', name, px, 'x', px)

contents = {'images': images, 'info': {'author': 'xcode', 'version': 1}}
with open(os.path.join(OUT_DIR, 'Contents.json'), 'w', encoding='utf-8') as f:
    json.dump(contents, f, indent=2, ensure_ascii=False)

# Assets.xcassets 根 Contents.json
root_contents = {'info': {'author': 'xcode', 'version': 1}}
with open(r'F:\dsh\DSHRemote\Assets.xcassets\Contents.json', 'w', encoding='utf-8') as f:
    json.dump(root_contents, f, indent=2, ensure_ascii=False)

print('图标集完成:', OUT_DIR)
