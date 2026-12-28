import 'dart:async';
import 'dart:ui' show ImageFilter;

import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/device_profile.dart';
import '../../../core/theme/app_theme.dart';
import '../../../data/models/media_item.dart';
import '../../../data/repositories/progress_store.dart';
import '../../../data/services/thumb_cache.dart';
import '../../../widgets/app_toast.dart';
import '../../../widgets/media_thumb.dart';
import '../../organize/widgets/swipe_card_stack.dart';
import '../../../data/repositories/trash_bin.dart';
import '../../trash/view/trash_bin_page.dart';
import '../../viewer/media_viewer_page.dart';
import '../../viewer/preview_actions.dart';

/// 临时整理队列与首页的游标分离，收藏和待删箱则在全应用共用。
class JourneyReview extends StatefulWidget {
  const JourneyReview({
    super.key,
    required this.items,
    required this.title,
    required this.library,
    required this.deleted,
    required this.onCommit,
    this.onReviewed,
    this.timed = false,
  });
  final List<MediaItem> items;
  final String title;
  final bool timed;
  final Future<void> Function(String)? onReviewed;
  final PreviewLibrary library;
  final Set<String> deleted;
  final Future<int> Function(List<String>)? onCommit;
  @override
  State<JourneyReview> createState() => _JourneyReviewState();
}

class _JourneyReviewState extends State<JourneyReview> {
  final _card = GlobalKey<SwipeCardStackState>();
  final _preload = ThumbPreloader(ahead: DeviceProfile.preloadAhead);
  late final _queue = widget.items
      .where((i) => !widget.library.trash.contains(i.id))
      .toList();
  int _index = 0;
  bool _saving = false;
  bool _rightFavorite = false;
  final _batch = TrashBin.newBatch();
  int _seconds = 180;
  Timer? _timer;
  MediaItem? get _item =>
      _seconds > 0 && _index < _queue.length ? _queue[_index] : null;

  @override
  void initState() {
    super.initState();
    if (widget.timed) {
      _timer = Timer.periodic(const Duration(seconds: 1), (timer) {
        if (_index >= _queue.length) {
          timer.cancel();
          return;
        }
        if (WidgetsBinding.instance.lifecycleState !=
                AppLifecycleState.resumed ||
            ModalRoute.isCurrentOf(context) != true ||
            _saving) {
          return;
        }
        setState(() => _seconds--);
        if (_seconds == 0) timer.cancel();
      });
    }
    SharedPreferences.getInstance().then((prefs) {
      if (mounted && prefs.getBool('right_favorite') == true) {
        setState(() => _rightFavorite = true);
      }
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _warm();
  }

  void _warm() => _preload.warmAround(
    _queue,
    _index,
    size: DeviceProfile.cardThumb(context.sw),
  );
  @override
  void dispose() {
    _timer?.cancel();
    _preload.dispose();
    super.dispose();
  }

  Future<void> _decide(SwipeDecision decision) async {
    final item = _item;
    if (_saving || item == null) return;
    setState(() => _saving = true);
    try {
      if (decision == SwipeDecision.delete) {
        await widget.library.trash.add(
          item.id,
          sizeBytes: item.sizeBytes ?? 0,
          title: item.title,
          batch: _batch,
          source: widget.timed
              ? '整理 3 分钟'
              : widget.onReviewed == null
              ? '足迹整理'
              : '逐张整理',
        );
        widget.library.changed();
      } else if (decision == SwipeDecision.favorite) {
        await FavoriteStore.addAll([item.id]);
      }
      if (!mounted) return;
      await widget.onReviewed?.call(item.id);
      if (!mounted) return;
      _index++;
      _warm();
    } catch (_) {
      if (mounted) {
        showAppToast(context, '这次操作没能保存，再试一次吧', tone: AppToastTone.error);
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _openBin() async {
    final commit = widget.onCommit;
    if (commit == null || _saving || _card.currentState?.busy == true) return;
    final bin = widget.library.trash;
    final before = bin.revision;
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => TrashBinPage(
          trash: bin,
          onCommit: (ids) async {
            final result = await commit(ids);
            if (result > 0) {
              widget.deleted.addAll(ids.where((id) => !bin.contains(id)));
            }
            return result;
          },
        ),
      ),
    );
    if (before != bin.revision) {
      widget.library.changed();
      if (mounted) setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final current = _item;
    final count = widget.library.trash.count;
    final compact = context.sh < 490;
    final marked = widget.timed && current == null
        ? _queue
              .take(_index)
              .where((e) => widget.library.trash.contains(e.id))
              .length
        : 0;
    return Scaffold(
      backgroundColor: c.paper,
      body: Stack(
        fit: StackFit.expand,
        children: [
          if (current != null && !DeviceProfile.lowEnd)
            IgnorePointer(
              child: ExcludeSemantics(
                child: ClipRect(
                  child: ImageFiltered(
                    imageFilter: ImageFilter.blur(sigmaX: 32, sigmaY: 32),
                    child: MediaThumb(
                      item: current,
                      size: 96,
                      showVideoBadge: false,
                    ),
                  ),
                ),
              ),
            ),
          ColoredBox(
            color: c.paper.withValues(alpha: context.isDark ? .86 : .74),
          ),
          SafeArea(
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(
                    vertical: 8,
                    horizontal: 14,
                  ),
                  child: Row(
                    children: [
                      IconButton.filledTonal(
                        style: IconButton.styleFrom(
                          backgroundColor: c.glass,
                          foregroundColor: c.ink,
                        ),
                        tooltip: widget.onReviewed == null ? '返回足迹详情' : '返回整理',
                        onPressed: () => Navigator.pop(context),
                        icon: const Icon(Icons.close_rounded),
                      ),
                      Expanded(
                        child: Column(
                          children: [
                            Text(
                              widget.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: c.ink,
                                fontSize: 18,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            Text(
                              widget.timed
                                  ? '还剩 ${_seconds ~/ 60}:${(_seconds % 60).toString().padLeft(2, "0")} · 已整理 $_index 项'
                                  : '还剩 ${_queue.length - _index} 条回忆',
                              style: AppText.sub(c),
                            ),
                          ],
                        ),
                      ),
                      if (widget.onCommit != null)
                        Badge(
                          isLabelVisible: count > 0,
                          label: Text('$count'),
                          child: IconButton.filledTonal(
                            style: IconButton.styleFrom(
                              backgroundColor: c.glass,
                              foregroundColor: c.ink,
                            ),
                            tooltip: '查看待删箱',
                            onPressed: _openBin,
                            icon: const Icon(Icons.delete_outline_rounded),
                          ),
                        )
                      else
                        const SizedBox(width: 48),
                    ],
                  ),
                ),
                if (widget.timed)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
                    child: LinearProgressIndicator(
                      value: current == null ? 1 : 1 - _seconds / 180,
                      minHeight: 4,
                      color: c.accentDeep,
                      backgroundColor: c.ink.withValues(alpha: .08),
                      borderRadius: BorderRadius.circular(4),
                    ),
                  ),
                Expanded(
                  child: current == null
                      ? Center(
                          child: SingleChildScrollView(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.done_all_rounded,
                                  color: c.accentDeep,
                                  size: 48,
                                ),
                                const SizedBox(height: 12),
                                Text(
                                  _queue.isEmpty
                                      ? '这些回忆都在待删箱里'
                                      : widget.timed
                                      ? '这次整理了 $_index 项'
                                      : (widget.onReviewed == null
                                            ? '这一站，整理好了'
                                            : '这批整理好了'),
                                  style: TextStyle(
                                    fontSize: 22,
                                    color: c.ink,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                                const SizedBox(height: 8),
                                Text(
                                  widget.timed
                                      ? '$marked 项移入待删箱，原文件未删除。'
                                      : widget.onReviewed == null
                                      ? '回到足迹，可以继续看其他地方。'
                                      : '待删项目可在首页待删箱里查看。',
                                  style: AppText.sub(c),
                                ),
                                const SizedBox(height: 16),
                                FilledButton(
                                  onPressed: () => Navigator.pop(context),
                                  child: Text(
                                    widget.onReviewed == null ? '回到足迹' : '返回整理',
                                  ),
                                ),
                              ],
                            ),
                          ),
                        )
                      : Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          child: IgnorePointer(
                            ignoring: _saving,
                            child: SwipeCardStack(
                              key: _card,
                              current: current,
                              index: _index,
                              total: _queue.length,
                              next1: _queue.elementAtOrNull(_index + 1),
                              next2: _queue.elementAtOrNull(_index + 2),
                              rightFavorite: _rightFavorite,
                              onDecision: _decide,
                              onTapCard: () => openMediaViewer(
                                context,
                                current,
                                heroTag: current.id,
                                onDelete: () => _card.currentState?.trigger(
                                  SwipeDecision.delete,
                                ),
                                onKeep: () => _card.currentState?.trigger(
                                  SwipeDecision.keep,
                                ),
                              ),
                            ),
                          ),
                        ),
                ),
                if (current != null)
                  Padding(
                    padding: EdgeInsets.symmetric(vertical: compact ? 4 : 20),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        for (final (decision, icon, color, label) in [
                          (
                            SwipeDecision.delete,
                            Icons.delete_outline_rounded,
                            c.danger,
                            '待删',
                          ),
                          (
                            SwipeDecision.favorite,
                            Icons.favorite_rounded,
                            c.favorite,
                            '收藏',
                          ),
                          (SwipeDecision.keep, Icons.redo_rounded, c.ink, '跳过'),
                        ])
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 12),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                IconButton.filled(
                                  tooltip: label,
                                  onPressed: _saving
                                      ? null
                                      : () => _card.currentState?.trigger(
                                          decision,
                                        ),
                                  style: IconButton.styleFrom(
                                    minimumSize: Size.square(compact ? 42 : 54),
                                    foregroundColor:
                                        decision == SwipeDecision.keep
                                        ? c.ink
                                        : Colors.white,
                                    backgroundColor:
                                        decision == SwipeDecision.keep
                                        ? c.glass
                                        : color,
                                  ),
                                  icon: Icon(icon, size: 25),
                                ),
                                if (!compact)
                                  Padding(
                                    padding: const EdgeInsets.only(top: 5),
                                    child: Text(label, style: AppText.sub(c)),
                                  ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
