import 'package:photo_manager/photo_manager.dart';

String mediaDuration(int milliseconds) {
  final duration = Duration(milliseconds: milliseconds);
  String digits(int n) => n.toString().padLeft(2, '0');
  final hours = duration.inHours;
  final minutes = duration.inMinutes.remainder(60);
  return '${hours > 0 ? "$hours:${digits(minutes)}" : "$minutes"}:${digits(duration.inSeconds.remainder(60))}';
}

String formatBytes(int bytes) {
  if (bytes >= 1 << 30) return '${(bytes / (1 << 30)).toStringAsFixed(2)} GB';
  if (bytes >= 1 << 20) return '${(bytes / (1 << 20)).toStringAsFixed(1)} MB';
  return '${(bytes / 1024).ceil()} KB';
}

/// 媒体类型筛选
enum MediaFilter {
  all,
  photo,
  video,
  screenshot,
  selfie,
  motion,
  recording,
  gif,
}

extension MediaFilterLabel on MediaFilter {
  String get label => switch (this) {
    MediaFilter.all => '全部',
    MediaFilter.photo => '照片',
    MediaFilter.video => '视频',
    MediaFilter.screenshot => '截图',
    MediaFilter.selfie => '自拍',
    MediaFilter.motion => '实况',
    MediaFilter.recording => '录屏',
    MediaFilter.gif => '动图',
  };
}

/// 排序方式
enum SortMode { newest, oldest, random, largest }

extension SortModeLabel on SortMode {
  String get label => switch (this) {
    SortMode.newest => '最新优先',
    SortMode.oldest => '最早优先',
    SortMode.random => '随机顺序',
    SortMode.largest => '大文件优先',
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
    this.sizeBytes,
  });

  final String id;
  final AssetEntity asset;
  final DateTime createdAt;
  final bool isVideo;
  final int width;
  final int height;
  final int durationMs;
  final String? title;
  final int? sizeBytes;

  bool get isGif =>
      !isVideo &&
      (asset.mimeType?.toLowerCase() == 'image/gif' ||
          (title ?? asset.title ?? '').toLowerCase().endsWith('.gif'));

  double get aspectRatio => height == 0 ? 1 : width / height;

  /// 按 EXIF / 视频旋转角纠偏后的真实展示宽高比。
  /// 竖拍视频在 MediaStore 中原始宽高常为横屏 + orientation=90/270，
  /// 全屏预览必须使用此属性，避免加载前后在横竖比例间猛然跳变。
  double get orientatedAspectRatio {
    final ow = asset.orientatedWidth;
    final oh = asset.orientatedHeight;
    if (ow > 0 && oh > 0) return ow / oh;
    return aspectRatio;
  }

  bool get isTall => orientatedAspectRatio < 0.9;
  bool get isWide => orientatedAspectRatio > 1.1;

  /// 月分组键，如 "2024-05"
  String get monthKey =>
      '${createdAt.year}-${createdAt.month.toString().padLeft(2, '0')}';

  String get monthLabel => '${createdAt.year} 年 ${createdAt.month} 月';

  factory MediaItem.fromAsset(AssetEntity a, {int? sizeBytes}) => MediaItem(
    id: a.id,
    asset: a,
    createdAt: a.createDateTime,
    isVideo: a.type == AssetType.video,
    width: a.width,
    height: a.height,
    durationMs: a.duration * 1000,
    title: a.title,
    sizeBytes: sizeBytes,
  );

  factory MediaItem.fromStore(Map<Object?, Object?> row) {
    final video = row['video'] == true;
    final created = row['created'] as int;
    final duration = row['duration'] as int;
    final asset = AssetEntity(
      id: row['id'] as String,
      typeInt: video ? AssetType.video.index : AssetType.image.index,
      width: row['width'] as int,
      height: row['height'] as int,
      duration: duration ~/ 1000,
      orientation: row['orientation'] as int,
      createDateSecond: created ~/ 1000,
      modifiedDateSecond: row['modified'] as int,
      title: row['title'] as String?,
      mimeType: row['mime'] as String?,
    );
    return MediaItem(
      id: asset.id,
      asset: asset,
      isVideo: video,
      width: asset.orientatedWidth,
      height: asset.orientatedHeight,
      durationMs: duration,
      createdAt: DateTime.fromMillisecondsSinceEpoch(created),
      title: asset.title,
      sizeBytes: row['bytes'] as int,
    );
  }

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
  final String? path;
  const AlbumItem({
    this.path,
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
    if (id.startsWith('new:')) return name;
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
