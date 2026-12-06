import 'package:photo_manager/photo_manager.dart';

/// 媒体类型筛选
enum MediaFilter { all, photo, video, screenshot, selfie }

extension MediaFilterLabel on MediaFilter {
  String get label => switch (this) {
        MediaFilter.all => '全部',
        MediaFilter.photo => '照片',
        MediaFilter.video => '视频',
        MediaFilter.screenshot => '截图',
        MediaFilter.selfie => '自拍',
      };
}

/// 排序方式
enum SortMode { newest, oldest, random }

extension SortModeLabel on SortMode {
  String get label => switch (this) {
        SortMode.newest => '最新优先',
        SortMode.oldest => '最早优先',
        SortMode.random => '随机顺序',
      };
}

/// 一条媒体（照片/视频）的领域模型
///
/// 刻意不直接暴露 AssetEntity，页面只依赖这个模型，
/// 将来换数据源（比如换成自己的索引库）不需要改 UI。
class MediaItem {
  const MediaItem({
    required this.id,
    required this.asset,
    required this.createdAt,
    required this.isVideo,
    required this.width,
    required this.height,
    required this.durationMs,
    required this.title,
  });

  final String id;
  final AssetEntity asset;
  final DateTime createdAt;
  final bool isVideo;
  final int width;
  final int height;
  final int durationMs;
  final String? title;

  double get aspectRatio => height == 0 ? 1 : width / height;
  bool get isTall => aspectRatio < 0.9;
  bool get isWide => aspectRatio > 1.1;

  /// 月分组键，如 "2024-05"
  String get monthKey =>
      '${createdAt.year}-${createdAt.month.toString().padLeft(2, '0')}';

  String get monthLabel => '${createdAt.year} 年 ${createdAt.month} 月';

  factory MediaItem.fromAsset(AssetEntity a) => MediaItem(
        id: a.id,
        asset: a,
        createdAt: a.createDateTime,
        isVideo: a.type == AssetType.video,
        width: a.width,
        height: a.height,
        durationMs: a.duration * 1000,
        title: a.title,
      );

  /// 按 id 反查（待删箱里只存了 id）
  static Future<MediaItem?> byId(String id) async {
    final a = await AssetEntity.fromId(id);
    return a == null ? null : MediaItem.fromAsset(a);
  }

  @override
  bool operator ==(Object other) => other is MediaItem && other.id == id;

  @override
  int get hashCode => id.hashCode;
}

/// 一个相簿
class AlbumItem {
  const AlbumItem({
    required this.id,
    required this.name,
    required this.count,
    required this.cover,
    required this.lastModified,
  });

  final String id;
  final String name;
  final int count;
  final MediaItem? cover;
  final DateTime? lastModified;

  /// 把系统相簿名本地化（photo_manager 在部分 ROM 上返回英文）
  String get displayName {
    const map = <String, String>{
      'Recent': '最近项目',
      'All': '所有照片',
      'Camera': '相机胶卷',
      'Screenshots': '截图',
      'Screen Recordings': '屏幕录制',
      'Video': '视频',
      'Videos': '视频',
      'Download': '下载',
      'Downloads': '下载',
      'WeiXin': '微信',
      'WeChat': '微信',
      'Pictures': '图片',
      'DCIM': '相机胶卷',
      'Movies': '影片',
    };
    return map[name] ?? name;
  }
}
