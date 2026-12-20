import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/models/media_item.dart';
import '../../data/repositories/media_repository.dart';
import '../../data/repositories/progress_store.dart';
import '../../data/repositories/trash_bin.dart';
import '../../core/theme/app_theme.dart';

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
  const MediaInfo(this.item, {super.key});
  final MediaItem item;
  @override
  State<MediaInfo> createState() => _MediaInfoState();
}

class _MediaInfoState extends State<MediaInfo> {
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
    if (oldWidget.item.id != item.id) _readSize();
  }

  Future<void> _readSize() async {
    _size = null;
    if (item.sizeBytes != null) return;
    final id = item.id;
    final sizes = await MediaRepository().fileSizes([id]);
    if (mounted && item.id == id && sizes[id] != null) {
      setState(() => _size = sizes[id]);
    }
  }

  static String age(DateTime date) {
    final now = DateTime.now();
    final months =
        (now.year - date.year) * 12 +
        now.month -
        date.month -
        (now.day < date.day ? 1 : 0);
    if (months >= 12) return '${months ~/ 12} 年前';
    if (months > 0) return '$months 个月前';
    final days = DateTime.utc(
      now.year,
      now.month,
      now.day,
    ).difference(DateTime.utc(date.year, date.month, date.day)).inDays;
    return days > 0 ? '$days 天前' : '今天';
  }

  @override
  Widget build(BuildContext context) {
    final d = item.createdAt;
    final bytes = item.sizeBytes ?? _size ?? 0;
    return Material(
      color: Colors.black45,
      borderRadius: BorderRadius.circular(28),
      child: InkWell(
        borderRadius: BorderRadius.circular(28),
        onTap: () => showModalBottomSheet<void>(
          context: context,
          showDragHandle: true,
          builder: (ctx) => SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(22, 0, 22, 26),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    item.title ?? (item.isVideo ? '视频' : '照片'),
                    style: AppText.h1Small(ctx.c).copyWith(fontSize: 19),
                  ),
                  const SizedBox(height: 14),
                  Text('$d'.split('.').first),
                  const SizedBox(height: 8),
                  Text(
                    [
                      '${item.width} × ${item.height}',
                      if (bytes > 0) formatBytes(bytes),
                      if (item.isVideo) mediaDuration(item.durationMs),
                    ].join('  ·  '),
                  ),
                  const SizedBox(width: double.infinity),
                ],
              ),
            ),
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(11, 7, 7, 7),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                [age(d), if (bytes > 0) formatBytes(bytes)].join('  '),
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const Icon(
                Icons.chevron_right_rounded,
                color: Colors.white,
                size: 17,
              ),
            ],
          ),
        ),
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
  });
  final MediaItem item;
  final VoidCallback? onDelete, onKeep, beforeShare;
  @override
  State<PreviewActions> createState() => _PreviewActionsState();
}

class _PreviewActionsState extends State<PreviewActions> {
  bool _favorite = false, _busy = false;
  @override
  void initState() {
    super.initState();
    FavoriteStore.load().then((ids) {
      if (mounted) setState(() => _favorite = ids.contains(widget.item.id));
    });
  }

  Future<void> _run(Future<void> Function() task) async {
    if (_busy) return;
    _busy = true;
    try {
      await task();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('操作未完成，请检查相册权限')));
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
    }) => IconButton(
      tooltip: label,
      onPressed: tap,
      icon: Icon(icon, color: color, size: 25),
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
                  if (!bin.isLoaded) await bin.load();
                  if (restore) {
                    await bin.restore(item.id);
                  } else {
                    await bin.add(
                      item.id,
                      sizeBytes: item.sizeBytes ?? 0,
                      title: item.title,
                    );
                  }
                  library.changed();
                  if (context.mounted &&
                      ModalRoute.isCurrentOf(context) == true) {
                    Navigator.pop(context);
                  }
                }),
              ),
            action(
              _favorite ? '取消收藏' : '收藏',
              _favorite
                  ? Icons.favorite_rounded
                  : Icons.favorite_border_rounded,
              () => _run(() async {
                if (_favorite) {
                  await FavoriteStore.remove([item.id]);
                } else {
                  await FavoriteStore.addAll([item.id]);
                }
                if (mounted) setState(() => _favorite = !_favorite);
              }),
              color: _favorite ? Colors.redAccent : Colors.white,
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
