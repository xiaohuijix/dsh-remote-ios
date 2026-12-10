"""合成 IPA 图标：笔记本电脑 + 屏幕中央的 DSH 鲸鱼。"""
from PIL import Image, ImageDraw, ImageFilter

SIZE = 1024
WHALE = r'F:\dsh\assets\whale.png'
OUT = r'F:\dsh\assets\icon-1024.png'

canvas = Image.new('RGBA', (SIZE, SIZE), (255, 255, 255, 255))
draw = ImageDraw.Draw(canvas)

INK = (31, 41, 55, 255)        # 笔记本机身
SCREEN = (248, 250, 252, 255)  # 屏幕
HILIGHT = (226, 232, 240, 255)

# ---- 屏幕外框 ----
screen_box = (210, 236, 814, 664)
draw.rounded_rectangle(screen_box, radius=30, fill=INK)
inner_box = (236, 262, 788, 638)
draw.rounded_rectangle(inner_box, radius=16, fill=SCREEN)

# 屏幕顶部摄像头
draw.ellipse((497, 246, 527, 258), fill=(90, 100, 115, 255))

# ---- 底座 ----
base_top_y = 664
draw.polygon(
    [(196, base_top_y), (828, base_top_y), (870, 726), (154, 726)],
    fill=INK,
)
# 底座前沿高光
draw.rounded_rectangle((182, 708, 842, 722), radius=7, fill=HILIGHT)

# ---- 鲸鱼贴到屏幕中央 ----
whale = Image.open(WHALE).convert('RGBA')
target_h = 300
ratio = whale.size[0] / whale.size[1]
target_w = int(target_h * ratio)
whale = whale.resize((target_w, target_h), Image.LANCZOS)

cx = (inner_box[0] + inner_box[2]) // 2
cy = (inner_box[1] + inner_box[3]) // 2
canvas.alpha_composite(whale, (cx - target_w // 2, cy - target_h // 2))

canvas.save(OUT)
print('已生成', OUT, canvas.size)

# 预览（模拟 iOS 圆角）
mask = Image.new('L', (SIZE, SIZE), 0)
ImageDraw.Draw(mask).rounded_rectangle((0, 0, SIZE, SIZE), radius=230, fill=255)
preview = Image.new('RGBA', (SIZE, SIZE), (0, 0, 0, 0))
preview.paste(canvas, (0, 0), mask)
preview.convert('RGB').save(r'F:\dsh\assets\icon-preview.png')
print('预览已生成')
