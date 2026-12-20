# 翻篇 · 应用图标

**方案四：灵动翻页（Material You）** 以 Stitch 画布截图为唯一源稿。

1. 从设计稿裁切：`python extract_from_mockup.py`（更新 `SRC` 路径后）
2. 生成 Android 资源：`python apply_stitch_icon.py`
3. 启动页图标会额外裁成圆角 squircle（透明边），避免系统启动页出现方形底板。
4. 启动动画使用 `app/assets/icon/` 下的分层 SVG（封面、书页正面/背面、星星），可单独编辑。

源稿文件：`stitch-option4.png`（应由 `extract_from_mockup.py` 产出，勿再用 MCP 临时生成的圆形替代稿）。