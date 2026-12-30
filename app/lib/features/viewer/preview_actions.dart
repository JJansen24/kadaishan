import 'dart:ui';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../widgets/action_feedback.dart';

import '../../core/app_haptics.dart';
import '../../core/device_profile.dart';
import '../../core/theme/app_theme.dart';
import '../../data/models/media_item.dart';
import '../../data/repositories/footprint_repository.dart';
import '../../data/repositories/media_repository.dart';
import '../../data/repositories/progress_store.dart';
import '../../data/repositories/trash_bin.dart';
import '../../widgets/app_ui.dart';
import '../../widgets/drag_dismiss.dart';
import '../../widgets/media_thumb.dart';
import '../../widgets/press_feedback.dart';
import '../footprint/widgets/journey_map.dart';

class PreviewLibrary extends InheritedWidget {
  const PreviewLibrary({
    super.key,
    required super.child,
    required this.trash,
    required this.changed,
  });
  final TrashBin trash;
  final VoidCallback changed;
  @override
  bool updateShouldNotify(PreviewLibrary oldWidget) => oldWidget.trash != trash;
}

class MediaInfo extends StatefulWidget {
  const MediaInfo(this.item, {super.key, this.beforeOpen});
  final VoidCallback? beforeOpen;
  final MediaItem item;
  @override
  State<MediaInfo> createState() => _MediaInfoState();
}

class _MediaInfoState extends State<MediaInfo> {
  // 邻页视频封面切换到播放器时复用已读大小，缓存随媒体对象回收。
  static final _sizes = Expando<int>();
  int? _size;
  MediaItem get item => widget.item;
  @override
  void initState() {
    super.initState();
    _readSize();
  }

  @override
  void didUpdateWidget(MediaInfo oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.item, item)) _readSize();
  }

  Future<void> _readSize() async {
    final source = item;
    _size = _sizes[source];
    if ((source.sizeBytes ?? 0) > 0 || _size != null) return;
    final sizes = await MediaRepository().fileSizes([source.id]);
    final bytes = sizes[source.id];
    if (bytes == null || bytes <= 0) return;
    _sizes[source] = bytes;
    if (mounted && identical(item, source)) setState(() => _size = bytes);
  }

  static String age(DateTime date) {
    final now = DateTime.now();
    final months =
        (now.year - date.year) * 12 +
        now.month -
        date.month -
        (now.day < date.day ? 1 : 0);
    if (months >= 12) return '${months ~/ 12}年前';
    if (months > 0) return '$months个月前';
    final days = DateTime.utc(
      now.year,
      now.month,
      now.day,
    ).difference(DateTime.utc(date.year, date.month, date.day)).inDays;
    return days > 0 ? '$days天前' : '今天';
  }

  void _openDetails(BuildContext context) {
    widget.beforeOpen?.call();
    showAppSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      barrierColor: context.isDark ? context.c.scrim : Colors.black26,
      builder: (_) => _MediaDetailsSheet(
        item: item,
        initialBytes: _size ?? item.sizeBytes,
        ageLabel: age(item.createdAt),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final d = item.createdAt;
    final bytes = _size ?? item.sizeBytes ?? 0;
    const labelStyle = TextStyle(
      color: Colors.white,
      fontSize: 12.5,
      fontWeight: FontWeight.w600,
      fontFeatures: AppText.tnum,
    );
    return PressFeedback(
      scale: .96,
      child: Material(
        color: Colors.black45,
        shape: const StadiumBorder(side: BorderSide(color: Colors.white12)),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => _openDetails(context),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 6, 7, 6),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(age(d), style: labelStyle),
                const SizedBox(width: 6),
                // 文件大小晚于首帧返回时，只更新数字，不移动日期和箭头。
                SizedBox(
                  width: MediaQuery.textScalerOf(context).scale(12.5) * 4.8,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      bytes > 0 ? formatBytes(bytes) : '—',
                      style: labelStyle,
                    ),
                  ),
                ),
                const SizedBox(width: 3),
                const AppChevron(
                  direction: AppChevronDirection.right,
                  color: Colors.white70,
                  size: 13,
                  strokeWidth: 2.0,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _MediaDetailsSheet extends StatefulWidget {
  const _MediaDetailsSheet({
    required this.item,
    required this.initialBytes,
    required this.ageLabel,
  });

  final MediaItem item;
  final int? initialBytes;
  final String ageLabel;

  @override
  State<_MediaDetailsSheet> createState() => _MediaDetailsSheetState();
}

class _MediaDetailsSheetState extends State<_MediaDetailsSheet> {
  static const _channel = MethodChannel('cn.fanpian/round');

  String? _title;
  String? _mime;
  String? _camera;
  String? _location;
  (double, double)? _point;
  final _cameraSettings = <(String, String)>[];
  final _photoKey = GlobalKey();

  void _readCameraSettings(Map<String, dynamic> raw) {
    String decimal(double x) =>
        x.toStringAsFixed(1).replaceFirst(RegExp(r'\.0$'), '');
    double? positive(String key) {
      final value = (raw[key] as num?)?.toDouble();
      return value != null && value.isFinite && value > 0 ? value : null;
    }

    if (positive('FocalLength') case final mm?) {
      _cameraSettings.add(('焦距', '${decimal(mm)} mm'));
    }
    if (positive('FNumber') case final f?) {
      _cameraSettings.add(('光圈', 'ƒ/${decimal(f)}'));
    }
    if (positive('ExposureTime') case final sec?) {
      _cameraSettings.add((
        '快门',
        sec <= .5 ? '1/${(1 / sec).round()} s' : '${decimal(sec)} s',
      ));
    }
    if (positive('ISOSpeedRatings') case final iso?) {
      _cameraSettings.add(('感光度', 'ISO ${iso.round()}'));
    }
  }

  int? _bytes, _durationMs, _width, _height;
  bool _loadingLocation = true;

  @override
  void initState() {
    super.initState();
    _title = widget.item.title;
    _bytes = widget.initialBytes;
    _loadDetails();
  }

  Future<void> _loadDetails() async {
    try {
      final raw = await _channel.invokeMapMethod<String, dynamic>('details', {
        'id': widget.item.id,
        'video': widget.item.isVideo,
      });
      if (!mounted) return;
      if (raw != null) {
        final lat = (raw['lat'] as num?)?.toDouble();
        final lng = (raw['lng'] as num?)?.toDouble();
        if (lat != null &&
            lng != null &&
            lat.abs() <= 90 &&
            lng.abs() <= 180 &&
            (lat != 0 || lng != 0)) {
          _point = (lat, lng);
        }
        setState(() {
          final t = raw['title'] as String?;
          if (t != null && t.isNotEmpty) _title = t;
          final b = (raw['bytes'] as num?)?.toInt();
          if (b != null && b > 0) _bytes = b;
          _mime = raw['mime'] as String?;
          _durationMs = (raw['duration'] as num?)?.toInt();
          _width = (raw['width'] as num?)?.toInt();
          _height = (raw['height'] as num?)?.toInt();
          _camera = raw['camera'] as String?;
          _readCameraSettings(raw);
          _loadingLocation = _point != null;
        });
        if (_point case final point?) {
          String? name;
          try {
            name = await FootprintRepository.describeLocation(
              point.$1,
              point.$2,
            );
          } catch (_) {
            /* 地名库不可用时仍可查看坐标。 */
          }
          if (mounted) {
            setState(() {
              _location = name ?? '拍摄地点';
              _loadingLocation = false;
            });
          }
        }
        return;
      }
    } on PlatformException {
      // 平台通道不可用时（如测试环境）保留已有基础信息。
    } on MissingPluginException {
      // 忽略
    }
    if (mounted) setState(() => _loadingLocation = false);
  }

  static String _formatDateTime(DateTime d) {
    const weekdays = ['周一', '周二', '周三', '周四', '周五', '周六', '周日'];
    final hh = d.hour.toString().padLeft(2, '0');
    final mm = d.minute.toString().padLeft(2, '0');
    return '${d.year}年 ${d.month}月${d.day}日 ${weekdays[d.weekday - 1]} $hh:$mm';
  }

  String _formatType() {
    final name = _title ?? widget.item.title ?? '';
    final dot = name.lastIndexOf('.');
    if (dot > 0 && dot < name.length - 1) {
      final ext = name.substring(dot + 1).trim().toUpperCase();
      if (ext == 'JPEG') return 'JPG';
      return ext;
    }
    final mime = _mime ?? '';
    if (mime.contains('/')) {
      final sub = mime.split('/').last.toUpperCase();
      if (sub == 'JPEG') return 'JPG';
      if (sub == 'QUICKTIME') return 'MOV';
      return sub;
    }
    return widget.item.isVideo ? 'VIDEO' : 'IMAGE';
  }

  String _videoQuality() {
    final w = _width ?? widget.item.width;
    final h = _height ?? widget.item.height;
    final short = w < h ? w : h;
    final long = w > h ? w : h;
    if (short <= 0) return '未知';
    if (long >= 7680 && short >= 4320) return '8K';
    if (long >= 3840 && short >= 2160) return '4K';
    return '${short}p';
  }

  String _resolutionLabel() {
    final w = _width ?? widget.item.width;
    final h = _height ?? widget.item.height;
    if (w <= 0 || h <= 0) return '未知';
    if (widget.item.isVideo) return '$w × $h';
    final mp = (w * h) / 1000000.0;
    final mpText = mp >= 1 ? '${mp.round()} MP' : '${mp.toStringAsFixed(1)} MP';
    return '$w × $h · $mpText';
  }

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final isDark = context.isDark;
    final item = widget.item;
    final bytes = _bytes ?? item.sizeBytes ?? 0;
    final fileName = (_title?.isNotEmpty == true)
        ? _title!
        : (item.isVideo ? '视频' : '照片');

    final ms = _durationMs ?? item.durationMs;
    final duration = ms > 0 ? mediaDuration(ms) : '未知';
    final rows = <(String, String)>[
      if (item.isVideo) ('时长', duration),
      ('分辨率', _resolutionLabel()),
      if (bytes > 0) ('文件大小', formatBytes(bytes)),

      ('格式', _formatType()),
      if (_camera != null && _camera!.isNotEmpty) ('设备', _camera!),
      ..._cameraSettings,
      ('文件名', fileName),
    ];

    final sheetSurface = isDark
        ? c.sheet
        : Colors.white.withValues(alpha: DeviceProfile.lowEnd ? 0.96 : 0.82);
    final cardSurface = isDark
        ? c.popover
        : Colors.black.withValues(alpha: 0.045);
    final dividerColor = isDark
        ? Colors.white.withValues(alpha: 0.08)
        : Colors.black.withValues(alpha: 0.07);

    Widget panel = Container(
      decoration: BoxDecoration(
        color: sheetSurface,
        borderRadius: BorderRadius.circular(30),
        border: Border.all(
          color: isDark ? c.rim : Colors.white.withValues(alpha: 0.65),
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.22),
            blurRadius: 28,
            offset: const Offset(0, 12),
          ),
        ],
      ),
      padding: const EdgeInsets.fromLTRB(20, 10, 20, 22),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Center(
            child: Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: c.ink3.withValues(alpha: 0.35),
                borderRadius: BorderRadius.circular(99),
              ),
            ),
          ),
          const SizedBox(height: 16),
          Text.rich(
            TextSpan(
              children: [
                TextSpan(
                  text: widget.ageLabel,
                  style: TextStyle(
                    color: isDark ? c.accent : c.accentDeep,
                    fontWeight: FontWeight.w800,
                    fontSize: 17,
                  ),
                ),
                TextSpan(
                  text: ' · ',
                  style: TextStyle(
                    color: c.ink3,
                    fontWeight: FontWeight.w700,
                    fontSize: 17,
                  ),
                ),
                TextSpan(
                  text: _formatDateTime(item.createdAt),
                  style: AppText.num(
                    TextStyle(
                      color: c.ink,
                      fontWeight: FontWeight.w700,
                      fontSize: 16.5,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 6),
          if (_point case final point?)
            Material(
              color: cardSurface,
              borderRadius: BorderRadius.circular(16),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: () {
                  final box =
                      _photoKey.currentContext?.findRenderObject()
                          as RenderBox?;
                  if (box == null || !box.hasSize) return;
                  openPhotoLocation(
                    context,
                    item,
                    point,
                    _location ?? '拍摄地点',
                    _formatDateTime(item.createdAt),
                    box.localToGlobal(Offset.zero) & box.size,
                  );
                },
                child: Padding(
                  padding: const EdgeInsets.all(10),
                  child: Row(
                    children: [
                      ClipRRect(
                        key: _photoKey,
                        borderRadius: BorderRadius.circular(11),
                        child: SizedBox.square(
                          dimension: 84,
                          child: MediaThumb(
                            item: item,
                            size: 200,
                            showVideoBadge: false,
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              _location ?? '拍摄地点',
                              style: TextStyle(
                                color: c.ink,
                                fontSize: 15,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            Text('查看地图和附近的照片', style: AppText.sub(c)),
                          ],
                        ),
                      ),
                      Icon(Icons.chevron_right_rounded, color: c.ink3),
                    ],
                  ),
                ),
              ),
            )
          else
            Text(
              _loadingLocation ? '正在读取位置信息…' : '无位置信息',
              style: AppText.sub(c),
            ),
          const SizedBox(height: 16),
          if (item.isVideo) ...[
            Row(
              children: [
                for (final fact in [
                  ('时长', duration),
                  ('分辨率', _videoQuality()),
                  ('格式', _formatType()),
                ]) ...[
                  if (fact.$1 != '时长') const SizedBox(width: 8),
                  Expanded(
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        vertical: 10,
                        horizontal: 6,
                      ),
                      decoration: BoxDecoration(
                        color: cardSurface,
                        borderRadius: BorderRadius.circular(15),
                      ),
                      child: Column(
                        children: [
                          FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              fact.$2,
                              style: TextStyle(
                                fontSize: 17,
                                color: c.ink,
                                fontWeight: FontWeight.w800,
                                fontFeatures: AppText.tnum,
                              ),
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            fact.$1,
                            style: TextStyle(fontSize: 12, color: c.ink2),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 14),
          ],
          Container(
            decoration: BoxDecoration(
              color: cardSurface,
              borderRadius: BorderRadius.circular(18),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (var i = 0; i < rows.length; i++) ...[
                  if (i > 0)
                    Divider(
                      height: 1,
                      thickness: 0.7,
                      indent: 16,
                      endIndent: 16,
                      color: dividerColor,
                    ),
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 13,
                    ),
                    child: Row(
                      children: [
                        Text(
                          rows[i].$1,
                          style: TextStyle(
                            fontSize: 14,
                            color: c.ink2,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                        const SizedBox(width: 16),
                        Expanded(
                          child: Text(
                            rows[i].$2,
                            textAlign: TextAlign.right,
                            style: AppText.num(
                              TextStyle(
                                fontSize: 14,
                                color: c.ink,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );

    if (!isDark && !DeviceProfile.lowEnd) {
      panel = ClipRRect(
        borderRadius: BorderRadius.circular(30),
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 22, sigmaY: 22),
          child: panel,
        ),
      );
    }

    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
        child: SingleChildScrollView(child: panel),
      ),
    );
  }
}

class PreviewActions extends StatefulWidget {
  const PreviewActions({
    super.key,
    required this.item,
    this.onDelete,
    this.onKeep,
    this.beforeShare,
    this.onTrashChanged,
    this.trashBatch,
    this.trashSource = '大图预览',
    this.trashReason,
  });
  final MediaItem item;
  final VoidCallback? onDelete, onKeep, beforeShare;
  final String? trashBatch, trashReason;
  final String trashSource;
  final void Function(MediaItem, bool restored, PreviewLibrary)? onTrashChanged;
  @override
  State<PreviewActions> createState() => _PreviewActionsState();
}

class _PreviewActionsState extends State<PreviewActions> {
  Set<String>? _favIds;
  bool _favorite = false, _busy = false;
  @override
  void initState() {
    super.initState();
    _syncFavorite();
  }

  @override
  void didUpdateWidget(PreviewActions oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.item.id != widget.item.id) {
      final cached = _favIds;
      if (cached != null) {
        _favorite = cached.contains(widget.item.id);
      } else {
        _syncFavorite();
      }
    }
  }

  Future<void> _syncFavorite() async {
    final ids = await FavoriteStore.load();
    if (!mounted) return;
    _favIds = Set<String>.of(ids);
    final fav = _favIds!.contains(widget.item.id);
    if (fav != _favorite) setState(() => _favorite = fav);
  }

  Future<void> _run(Future<void> Function() task) async {
    if (_busy) return;
    _busy = true;
    try {
      await task();
    } catch (_) {
      if (mounted) {
        showAppToast(context, '操作未完成，请检查相册权限', tone: AppToastTone.error);
      }
    } finally {
      _busy = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    final library = context.getInheritedWidgetOfExactType<PreviewLibrary>();
    final restore = library?.trash.contains(item.id) ?? false;
    Widget action(
      String label,
      IconData icon,
      VoidCallback tap, {
      Color color = Colors.white,
    }) => PressFeedback(
      scale: .9,
      child: IconButton(
        tooltip: label,
        onPressed: tap,
        icon: ActionPulse(
          key: ValueKey(item.id),
          value: icon,
          amount: .26,
          child: Icon(icon, color: color, size: 25),
        ),
      ),
    );
    return Material(
      color: const Color(0xe62b2b2e),
      shape: const StadiumBorder(side: BorderSide(color: Colors.white12)),
      child: Padding(
        padding: const EdgeInsets.all(5),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (widget.onDelete != null || library != null)
              action(
                restore ? '移出待删箱' : '移入待删箱',
                restore
                    ? Icons.restore_from_trash_outlined
                    : Icons.delete_outline_rounded,
                () => _run(() async {
                  if (widget.onDelete != null) {
                    Navigator.pop(context);
                    widget.onDelete!();
                    return;
                  }
                  final bin = library!.trash;
                  final batch = widget.trashBatch;
                  final source = widget.trashSource;
                  final reason = widget.trashReason;
                  if (!bin.isLoaded) await bin.load();
                  if (restore) {
                    await bin.restore(item.id);
                  } else {
                    await bin.add(
                      item.id,
                      sizeBytes: item.sizeBytes ?? 0,
                      title: item.title,
                      batch: batch,
                      source: source,
                      reason: reason,
                    );
                  }
                  library.changed();
                  if (context.mounted &&
                      ModalRoute.isCurrentOf(context) == true) {
                    AppHaptics.confirm(context);
                    final changed = widget.onTrashChanged;
                    if (changed == null) {
                      Navigator.pop(context);
                    } else {
                      changed(item, restore, library);
                    }
                  }
                }),
              ),
            action(
              _favorite ? '取消收藏' : '收藏',
              _favorite
                  ? Icons.favorite_rounded
                  : Icons.favorite_border_rounded,
              () => _run(() async {
                final id = item.id;
                if (_favorite) {
                  await FavoriteStore.remove([id]);
                  _favIds?.remove(id);
                } else {
                  await FavoriteStore.addAll([id]);
                  _favIds?.add(id);
                }
                if (context.mounted && widget.item.id == id) {
                  AppHaptics.confirm(context);
                  setState(() => _favorite = !_favorite);
                }
              }),
              color: _favorite ? context.c.favorite : Colors.white,
            ),
            action(
              '分享',
              Icons.ios_share_rounded,
              () => _run(() async {
                widget.beforeShare?.call();
                await const MethodChannel('cn.fanpian/actions')
                    .invokeMethod<void>('share', {
                      'id': item.id,
                      'video': item.isVideo,
                    });
              }),
            ),
            if (widget.onKeep != null)
              action('保留', Icons.check_rounded, () {
                Navigator.pop(context);
                widget.onKeep!();
              }),
            action(
              '关闭',
              Icons.close_rounded,
              () => Navigator.maybePop(context),
            ),
          ],
        ),
      ),
    );
  }
}
