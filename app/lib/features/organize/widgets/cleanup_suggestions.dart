import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_theme.dart';
import '../../../data/models/media_item.dart';
import '../../../data/services/photo_detail.dart';
import '../../footprint/widgets/journey_review.dart';
import '../../viewer/preview_actions.dart';
import '../organize_controller.dart';

enum CleanupSuggestion {
  oldScreens('旧截图', Icons.screenshot_rounded, MediaFilter.screenshot, '30 天前'),
  largeVideos(
    '大视频',
    Icons.video_library_outlined,
    MediaFilter.video,
    '超过 200 MB',
  ),
  oldRecordings('旧录屏', Icons.videocam_outlined, MediaFilter.recording, '90 天前'),
  softPhotos(
    '可能模糊的照片',
    Icons.blur_on_rounded,
    MediaFilter.photo,
    '点按后在本机检查近期最多 120 张',
  );

  const CleanupSuggestion(this.title, this.icon, this.filter, this.hint);
  final String title, hint;
  final IconData icon;
  final MediaFilter filter;
}

Map<String, Object?> suggestionScope(OrganizeController ctrl, DateTime now) => {
  'album': ctrl.albumId,
  'excluded': {...ctrl.trash.ids, ...ctrl.reviewedSuggestions}.toList(),
  'screenshotBefore': now
      .subtract(const Duration(days: 30))
      .millisecondsSinceEpoch,
  'recordingBefore': now
      .subtract(const Duration(days: 90))
      .millisecondsSinceEpoch,
};

const typesChannel = MethodChannel('cn.fanpian/types');

Future<void> openSuggestions(
  BuildContext context,
  OrganizeController ctrl,
  Map counts,
  Map<String, Object?> scope,
  int limit,
  VoidCallback close,
) async {
  final library = context.getInheritedWidgetOfExactType<PreviewLibrary>();
  if (library == null) return;
  final result = await showModalBottomSheet<(String, List<MediaItem>)>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    shape: context.c.sheetShape(28),
    builder: (_) => _Suggestions(counts: counts, scope: scope, limit: limit),
  );
  if (!context.mounted || result == null) return;
  final nav = Navigator.of(context);
  close();
  await nav.push<void>(
    MaterialPageRoute(
      builder: (_) => JourneyReview(
        title: result.$1,
        items: result.$2,
        library: library,
        deleted: {},
        onCommit: null,
        onReviewed: ctrl.reviewedSuggestions.add,
      ),
    ),
  );
}

class _Suggestions extends StatefulWidget {
  const _Suggestions({
    required this.counts,
    required this.scope,
    required this.limit,
  });
  final Map counts;
  final Map<String, Object?> scope;
  final int limit;
  @override
  State<_Suggestions> createState() => _SuggestionsState();
}

class _SuggestionsState extends State<_Suggestions> {
  CleanupSuggestion? _loading;
  String? _note;
  int _checked = 0;
  bool get _active => mounted && ModalRoute.isCurrentOf(context) == true;

  Future<void> _open(CleanupSuggestion kind) async {
    if (_loading != null) return;
    setState(() {
      _loading = kind;
      _note = null;
      _checked = 0;
    });
    try {
      final soft = kind == CleanupSuggestion.softPhotos;
      final rows = await typesChannel.invokeListMethod<Map<Object?, Object?>>(
        'suggestion',
        {
          ...widget.scope,
          'suggestion': kind.name,
          'filter': kind.filter.name,
          'limit': soft ? 120 : widget.limit,
          'sort': kind == CleanupSuggestion.largeVideos ? 'largest' : 'newest',
          if (kind == CleanupSuggestion.oldScreens)
            'until': widget.scope['screenshotBefore'],
          if (kind == CleanupSuggestion.oldRecordings)
            'until': widget.scope['recordingBefore'],
        },
      );
      if (!_active) return;
      final items = rows?.map(MediaItem.fromStore).toList() ?? [];
      final matches = <MediaItem>[];
      if (soft) {
        // 检查小批量缩略图，退出面板后不再请求下一批。
        var readable = 0;
        for (
          var i = 0;
          i < items.length && matches.length < widget.limit;
          i += 6
        ) {
          final batch = items.skip(i).take(6).toList();
          final scores = await measureDetails(batch);
          if (!_active) return;
          for (final (j, score) in scores.indexed) {
            if (score == null) continue;
            readable++;
            if (score < 36 && matches.length < widget.limit) {
              matches.add(batch[j]);
            }
          }
          setState(() => _checked += batch.length);
        }
        if (readable == 0 && items.isNotEmpty) _note = '这批照片缺少可供判断的细节';
      } else {
        matches.addAll(items);
      }
      if (matches.isEmpty) {
        setState(() {
          _note ??= soft ? '这批照片中没有发现明显模糊项' : '当前没有符合条件的项目';
          _loading = null;
        });
        return;
      }
      if (mounted) Navigator.pop(context, (kind.title, matches));
    } catch (_) {
      if (!_active) return;
      setState(() {
        _loading = null;
        _note = '暂时无法读取，请稍后再试';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(18, 12, 18, 22),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                width: 38,
                height: 4,
                decoration: BoxDecoration(
                  color: c.ink3.withValues(alpha: .5),
                  borderRadius: BorderRadius.circular(4),
                ),
              ),
            ),
            const SizedBox(height: 18),
            Text('建议整理', style: AppText.h1Small(c)),
            const SizedBox(height: 6),
            Text('单次最多 ${widget.limit} 项，逐张决定，保留首页进度。', style: AppText.sub(c)),
            const SizedBox(height: 12),
            for (final kind in CleanupSuggestion.values)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Material(
                  color: c.popover,
                  borderRadius: BorderRadius.circular(18),
                  clipBehavior: Clip.antiAlias,
                  child: ListTile(
                    leading: Icon(kind.icon, color: c.accentDeep),
                    title: Text(
                      kind.title,
                      style: TextStyle(
                        color: c.ink,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    subtitle: Text(
                      _loading == kind && kind == CleanupSuggestion.softPhotos
                          ? '已检查 $_checked 张 · 关闭可停止'
                          : kind.hint,
                      style: AppText.sub(c),
                    ),
                    trailing: _loading == kind
                        ? const SizedBox.square(
                            dimension: 20,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (kind != CleanupSuggestion.softPhotos)
                                Text(
                                  '${widget.counts[kind.name] ?? 0}',
                                  style: TextStyle(
                                    color: c.ink2,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              Icon(Icons.chevron_right_rounded, color: c.ink3),
                            ],
                          ),
                    onTap: _loading == null ? () => _open(kind) : null,
                  ),
                ),
              ),
            if (_note != null)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(_note!, style: TextStyle(color: c.ink2)),
              ),
          ],
        ),
      ),
    );
  }
}
