"""用 numpy 迭代膨胀标记外部背景，抠出鲸鱼。"""
from PIL import Image
import numpy as np

SRC = r'F:\dsh\assets\dsh-icon.png'
OUT = r'F:\dsh\assets\whale.png'

im = Image.open(SRC).convert('RGBA')
w, h = im.size

flat = Image.new('RGBA', im.size, (255, 255, 255, 255))
flat.alpha_composite(im)

gray = np.array(flat.convert('L'))
bright = gray > 200

# 种子：四条边界上的亮像素
outside = np.zeros_like(bright, dtype=bool)
outside[0, :] = bright[0, :]
outside[-1, :] = bright[-1, :]
outside[:, 0] |= bright[:, 0]
outside[:, -1] |= bright[:, -1]

for step in range(4000):
    grown = outside.copy()
    grown[1:, :] |= outside[:-1, :]
    grown[:-1, :] |= outside[1:, :]
    grown[:, 1:] |= outside[:, :-1]
    grown[:, :-1] |= outside[:, 1:]
    grown &= bright
    if np.array_equal(grown, outside):
        break
    outside = grown
    if step % 500 == 0:
        print('  迭代', step, '外部像素 %.1f%%' % (outside.mean() * 100))

print('迭代结束，外部背景占比 %.1f%%' % (outside.mean() * 100))

alpha = np.array(im.getchannel('A')).copy()
alpha[outside] = 0

result = im.copy()
result.putalpha(Image.fromarray(alpha, 'L'))

bbox = result.getbbox()
whale = result.crop(bbox)
print('鲸鱼尺寸', whale.size)

alpha_arr = np.array(whale.getchannel('A'))
print('不透明占比 %.1f%%' % ((alpha_arr > 32).mean() * 100))

whale.save(OUT)
print('已保存', OUT)

# 深色底预览
preview = Image.new('RGBA', whale.size, (15, 23, 42, 255))
preview.alpha_composite(whale)
preview.convert('RGB').save(r'F:\dsh\assets\whale-preview.png')
print('预览已保存')
