import 'dart:ui';

/// 设备性能档位
///
/// ⚠️ 历史教训：v1 用「低端机就把缩略图降到 480」来做性能优化，
/// 结果 720p 真机上卡片只有 480px 源却被拉伸到 ~700 逻辑像素显示，
/// 糊到看不清。**降分辨率不是性能优化，是把成本从 GPU 转嫁给了用户的眼睛。**
///
/// 现在的原则：
///   1. 清晰度由「显示尺寸 × 设备像素比」决定，任何档位都不低于 1x 显示尺寸
///   2. 性能靠「按需加载 + 尺寸分档缓存 + 限制并发」省，不靠降清晰度
///   3. 低端机只降「预取数量」和「缓存预算」，不降像素
class DeviceProfile {
  DeviceProfile._();

  /// 是否低端机（720p 档，逻辑短边 ≤ 400）
  static late final bool lowEnd = _detectLowEnd();

  /// 设备像素比，用于把逻辑尺寸换算成物理像素
  static double get dpr {
    final views = PlatformDispatcher.instance.views;
    if (views.isEmpty) return 2.0;
    return views.first.devicePixelRatio;
  }

  /// 把「逻辑尺寸」换算成缩略图请求的物理像素边长。
  ///
  /// [cap] 是内存保护上限——再大也不会超过它，
  /// 避免 3x 屏上把一张小缩略图请求成 2000px 的巨图。
  static int px(double logical, {int cap = 1080}) {
    final v = (logical * dpr).round();
    return v.clamp(64, cap);
  }

  /// 卡片主图：撑满屏宽的方形卡片
  static int cardThumb(double screenWidth) => px(screenWidth - 52, cap: 1080);

  /// 后层预览卡：只露出底部一条，用 1/3 尺寸够用
  static int cardThumbBack(double screenWidth) => px((screenWidth - 52) / 3, cap: 400);

  /// 相似分组里的小图（逻辑 80 宽）
  static int thumbSmall = px(80, cap: 320);

  /// 相簿列表封面（逻辑 56）
  static int thumbRow = px(56, cap: 200);

  /// 足迹封面（逻辑 64）
  static int thumbCover = px(64, cap: 240);

  /// 相似图 pHash 采样尺寸，与显示无关，固定即可
  static const pHashSample = 160;

  /// 是否关闭 BackdropFilter（毛玻璃）
  ///
  /// 这是真正吃 GPU 的地方：720p 设备上每帧对整块区域做高斯模糊，
  /// 掉帧最狠。关掉后改用高不透明度实色面，视觉损失很小。
  static bool get lightweightGlass => lowEnd;

  /// 同时进行的缩略图解码数量上限。
  /// 低端机 IO 与解码都慢，开太多只会互相拖累。
  static int get thumbConcurrency => lowEnd ? 2 : 4;

  /// 预取窗口：当前卡之后预取几张
  static int get preloadAhead => lowEnd ? 2 : 3;

  static bool _detectLowEnd() {
    final views = PlatformDispatcher.instance.views;
    if (views.isEmpty) return false;
    final v = views.first;
    final shortest = v.physicalSize.shortestSide / v.devicePixelRatio;
    // 720p 档物理宽度约 360 logical
    return shortest <= 400;
  }
}
