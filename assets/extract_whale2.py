"""从 DSH 图标抠出鲸鱼：铺白底 → 亮区洪水填充标记外部背景 → 外部置透明。"""
from PIL import Image, ImageDraw
import numpy as np

SRC = r'F:\dsh\assets\dsh-icon.png'
OUT = r'F:\dsh\assets\whale.png'

im = Image.open(SRC).convert('RGBA')
w, h = im.size

# 1) 铺白底，让圆角外的透明区也变成"亮区"，便于统一标记
flat = Image.new('RGBA', im.size, (255, 255, 255, 255))
flat.alpha_composite(im)

# 2) 亮区遮罩（背景 + 鲸鱼白肚子）
gray = np.array(flat.convert('L'))
bright = (gray > 200).astype('uint8') * 255

mask_img = Image.fromarray(bright, 'L')
# 从四角与边中点向外填充，标记所有"与边界连通的亮区" = 外部背景
for seed in [(0, 0), (w - 1, 0), (0, h - 1), (w - 1, h - 1), (w // 2, 0), (w // 2, h - 1)]:
    ImageDraw.floodfill(mask_img, seed, 128)

mask = np.array(mask_img)
outside = (mask == 128)

# 3) 原始 alpha 与外部背景求交
alpha = np.array(im.getchannel('A'))
new_alpha = alpha.copy()
new_alpha[outside] = 0

# 4) 去掉残留的半透明白边：把极不透明的像素之外再清一遍
result = im.copy()
result.putalpha(Image.fromarray(new_alpha, 'L'))

bbox = result.getbbox()
print('内容边界:', bbox)
whale = result.crop(bbox)
print('鲸鱼尺寸:', whale.size)

alpha_arr = np.array(whale.getchannel('A'))
opaque = int((alpha_arr > 32).sum())
total = whale.size[0] * whale.size[1]
print('不透明占比: %.1f%%' % (opaque / total * 100))

whale.save(OUT)
print('已保存', OUT)

# 顺便输出一个白底预览，便于人工核对
preview = Image.new('RGBA', whale.size, (30, 41, 59, 255))
preview.alpha_composite(whale)
preview.convert('RGB').save(r'F:\dsh\assets\whale-preview.png')
print('预览已保存')
