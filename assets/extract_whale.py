"""从 DSH 图标中抠出黑色鲸鱼（去背景，保留内部白色区域）。"""
from PIL import Image, ImageDraw
import os

SRC = r'F:\dsh\assets\dsh-icon.png'
OUT = r'F:\dsh\assets\whale.png'

src = Image.open(SRC).convert('RGBA')
w, h = src.size
print('源图:', w, 'x', h)

work = src.copy()
# 从四角做洪水填充，把外部浅色背景变透明；鲸鱼内部的白肚子被黑色包围，不会被填到
for corner in [(2, 2), (w - 3, 2), (2, h - 3), (w - 3, h - 3), (w // 2, 2), (w // 2, h - 3)]:
    ImageDraw.floodfill(work, corner, (0, 0, 0, 0), thresh=70)

bbox = work.getbbox()
print('内容边界:', bbox)
whale = work.crop(bbox)
print('鲸鱼尺寸:', whale.size)

# 统计不透明像素比例，确认没抠坏
alpha = whale.getchannel('A')
opaque = sum(1 for p in alpha.getdata() if p > 32)
print('不透明像素:', opaque, '占比 %.1f%%' % (opaque / (whale.size[0] * whale.size[1]) * 100))

whale.save(OUT)
print('已保存', OUT)
