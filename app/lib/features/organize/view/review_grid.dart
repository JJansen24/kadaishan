import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/app_haptics.dart';
import '../../../core/device_profile.dart';
import '../../../core/theme/app_theme.dart';
import '../../../data/models/media_item.dart';
import '../../../data/services/cleanup_plan.dart';
import '../../../data/repositories/review_catalog.dart';
import '../../../data/repositories/review_protection.dart';
import '../../../data/repositories/trash_bin.dart';
import '../../../widgets/app_ui.dart';
import '../../../widgets/media_thumb.dart';
import '../../viewer/media_viewer_page.dart';
import '../organize_controller.dart';

/// 网格只标记待删，物理删除仍由原待删箱统一确认。
class ReviewGrid extends StatefulWidget {
  const ReviewGrid({
    super.key,
    required this.controller,
    required this.title,
    required this.entries,
    required this.onCards,
    this.matches,
    this.plan,
    this.hints,
    this.reason,
    this.resumeKey,
    this.preferences,
    this.largest = false,
  });
  final OrganizeController controller;
  final String title;
  final List<CatalogEntry> entries;
  final MatchResult? matches;
  final CleanupPlan? plan;
  final Map<String, String>? hints;
  final String? reason;
  final bool largest;
  final String? resumeKey;
  final SharedPreferences? preferences;
  final Future<void> Function(List<CatalogEntry>) onCards;
  @override
  State<ReviewGrid> createState() => _ReviewGridState();
}

class _ReviewGridState extends State<ReviewGrid> {
  final _scroll = ScrollController(keepScrollOffset: false);
  bool _restored = false;
  static const _positionKey = 'efficient_grid_position';
  int _initialIndex = 0;
  final _selected = <String>{};
  final _hidden = <String>{};
  late final _rows = List.of(widget.entries);
  late bool _largest = widget.largest;
  bool _busy = false;
  int _bytes = 0;
  int _goalPending = 0;
  int _goalMarked = 0;
  int _keptBytes = 0;
  Timer? _auto;
  int? _last;
  bool _paint = true;
  OrganizeController get ctrl => widget.controller;
  bool get _copies => widget.matches?.group.isNotEmpty == true;
  bool _locked(String id) =>
      widget.matches?.keep.contains(id) == true || _hidden.contains(id);

  @override
  void initState() {
    super.initState();
    final saved = widget.preferences?.getStringList(_positionKey);
    if (saved != null && saved.length == 3 && saved.first == widget.resumeKey) {
      _largest = saved[1] == 'size';
      _sort();
      _initialIndex = _rows.indexWhere((e) => e.id == saved.last);
    } else {
      _sort();
    }
  }

  // 按媒体 ID 定位，新增照片或已整理项移除时不会偏离原来的位置。
  void _remember(int columns, double pitch) {
    final key = widget.resumeKey;
    if (key == null || _rows.isEmpty || !_scroll.hasClients) return;
    final first = ((_scroll.offset / pitch).floor() * columns).clamp(
      0,
      _rows.length - 1,
    );
    widget.preferences?.setStringList(_positionKey, [
      key,
      _largest ? 'size' : 'date',
      _rows[first].id,
    ]);
  }

  @override
  void dispose() {
    _auto?.cancel();
    _scroll.dispose();
    super.dispose();
  }

  void _sort() {
    if (_copies || widget.plan != null) return;
    _rows.sort(
      (a, b) => _largest
          ? b.bytes.compareTo(a.bytes)
          : b.item.createdAt.compareTo(a.item.createdAt),
    );
  }

  void _set(CatalogEntry e, bool on) {
    if (_locked(e.id)) return;
    if (on ? _selected.add(e.id) : _selected.remove(e.id)) {
      _bytes += on ? e.bytes : -e.bytes;
    }
  }

  void _drag(Offset pos, Size box, int columns) {
    if (_busy || !_scroll.hasClients || _rows.isEmpty) return;
    final pitch = (box.width + 4) / columns;
    final col = (pos.dx / pitch).floor().clamp(0, columns - 1);
    final row = ((pos.dy + _scroll.offset) / pitch).floor();
    final index = (row * columns + col).clamp(0, _rows.length - 1);
    if (_last == null) _paint = !_selected.contains(_rows[index].id);
    if (index == _last) return;
    final start = _last ?? index;
    setState(() {
      final step = start <= index ? 1 : -1;
      for (int i = start; i != index + step; i += step) {
        _set(_rows[i], _paint);
      }
      _last = index;
    });
  }

  void _move(Offset pos, Size box, int columns) {
    _auto?.cancel();
    _drag(pos, box, columns);
    final step = pos.dy < 32
        ? -11.0
        : pos.dy > box.height - 32
        ? 11.0
        : 0.0;
    if (step == 0) return;
    _auto = Timer.periodic(const Duration(milliseconds: 20), (t) {
      if (!mounted || !_scroll.hasClients || _last == null) {
        t.cancel();
        return;
      }
      final next = (_scroll.offset + step).clamp(
        0.0,
        _scroll.position.maxScrollExtent,
      );
      if (next == _scroll.offset) {
        t.cancel();
        return;
      }
      _scroll.jumpTo(next);
      _drag(pos, box, columns);
    });
  }

  void _stop() {
    _auto?.cancel();
    _last = null;
  }

  void _notice(String text) =>
      showAppToast(context, text, tone: AppToastTone.warning);

  Future<void> _preview(int index) async {
    await PreviewRoute.show(
      context,
      (_) => MediaPager(
        items: [for (final e in _rows) e.item],
        initial: index,
        heroPrefix: 'review',
        trashSource: widget.title,
        trashReasons: widget.plan?.reasons,
      ),
    );
    if (!mounted) return;
    // 预览中可以改变收藏或待删状态，返回时重新核对。
    try {
      final protected = await ReviewProtection.load();
      if (!mounted) return;
      setState(() {
        for (final e in _rows) {
          if (!ctrl.trash.contains(e.id) && !protected.contains(e.id)) continue;
          _set(e, false);
          _hidden.add(e.id);
        }
        _rows.removeWhere((e) {
          if (!ctrl.trash.contains(e.id)) {
            if (widget.plan == null || !_hidden.contains(e.id)) return false;
            _keptBytes += e.bytes;
            return true;
          }
          _goalMarked++;
          _goalPending += e.bytes;
          return true;
        });
        if (_copies) {
          final left = <int>{};
          for (final e in _rows) {
            final group = widget.matches!.group[e.id]!;
            if (left.add(group)) {
              _set(e, false);
              widget.matches!.keep.add(e.id);
            }
          }
        }
      });
    } catch (_) {
      if (mounted) Navigator.pop(context);
    }
  }

  Future<void> _finish(bool mark) async {
    if (_busy || _selected.isEmpty) return;
    setState(() => _busy = true);
    try {
      final protected = await ReviewProtection.load();
      if (!mounted) return;
      final items = _rows
          .where(
            (e) =>
                _selected.contains(e.id) &&
                !protected.contains(e.id) &&
                !ctrl.trash.contains(e.id) &&
                !_locked(e.id),
          )
          .toList();
      if (items.length != _selected.length) {
        _notice('收藏或待删状态已变化，请返回后重新选择');
        return;
      }
      final ok = await showAppConfirmDialog(
        context: context,
        title: mark ? '将 ${items.length} 项移入待删箱？' : '保留 ${items.length} 项？',
        message: mark
            ? '合计 ${formatBytes(_bytes)}。原文件仍保留在手机上，只有在待删箱确认删除后才会释放空间。'
            : '将这些项目记为已整理，之后不再主动推荐。原文件不变。',
        confirmLabel: mark ? '移入待删箱' : '保留所选',
        destructive: mark,
      );
      if (!mounted || ok != true) return;
      if (mark) {
        final now = DateTime.now();
        await ctrl.trash.addAll(
          items.map(
            (e) => PendingDelete(
              id: e.id,
              addedAt: now,
              sizeBytes: e.bytes,
              title: e.item.title,
              source: widget.title,
              reason: widget.plan?.reasons[e.id],
            ),
          ),
        );
        ctrl.reconcileTrash();
      } else {
        await ctrl.keepOutsideRound(items.map((e) => e.id));
      }
      if (!mounted) return;
      if (widget.plan == null) {
        Navigator.pop(context);
      } else {
        setState(() {
          if (mark) {
            _goalPending += _bytes;
            _goalMarked += items.length;
          } else {
            _keptBytes += _bytes;
          }
          _rows.removeWhere((e) => _selected.contains(e.id));
          _selected.clear();
          _bytes = 0;
        });
      }
    } catch (_) {
      if (mounted) _notice('未能保存，请核对待删箱和相册权限');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _goalStatus(CleanupPlan plan) {
    final c = context.c;
    final space = plan.goal == CleanupGoal.space;
    final pending = _goalPending;
    final available = plan.bytes - _keptBytes;
    final projected = pending + _bytes;
    final handled = plan.entries.length - _rows.length;
    final progress = space
        ? projected / CleanupPlan.targetBytes
        : handled / plan.entries.length;
    final remaining = CleanupPlan.targetBytes - projected;
    final done = _rows.isEmpty;
    final headline = space
        ? '本次预计可释放 ${formatBytes(projected)}'
        : '近 30 天新增 · 已整理 $handled / ${plan.entries.length} 项';
    final detail = space
        ? remaining <= 0
              ? '已达到预选目标，确认删除后才会释放空间'
              : available < CleanupPlan.targetBytes
              ? '本次最多可释放 ${formatBytes(available)}，按需选择即可'
              : '距离目标还差 ${formatBytes(remaining)} · 删除后释放'
        : '已移入待删箱 ${formatBytes(pending)} · 按加入相册的时间筛选';
    return Container(
      margin: const EdgeInsets.fromLTRB(14, 4, 14, 2),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: c.accent.withValues(alpha: .10),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  headline,
                  style: TextStyle(
                    color: c.ink,
                    fontWeight: FontWeight.w700,
                    fontSize: 16,
                  ),
                ),
              ),
              if (space &&
                  !done &&
                  remaining > 0 &&
                  available >= CleanupPlan.targetBytes)
                TextButton(
                  style: TextButton.styleFrom(
                    minimumSize: const Size(0, 36),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  onPressed: () => setState(() {
                    for (final entry in _rows) {
                      if (_goalPending + _bytes >= CleanupPlan.targetBytes) {
                        break;
                      }
                      _set(entry, true);
                    }
                  }),
                  child: const Text('选到 1 GB'),
                ),
            ],
          ),
          const SizedBox(height: 9),
          LinearProgressIndicator(
            value: progress.clamp(0.0, 1.0),
            minHeight: 6,
            color: c.accentDeep,
            backgroundColor: c.ink.withValues(alpha: .08),
            borderRadius: BorderRadius.circular(6),
          ),
          const SizedBox(height: 7),
          Text(done ? '本轮整理完成，原文件尚未删除' : detail, style: AppText.sub(c)),
        ],
      ),
    );
  }

  Future<void> _cards() async {
    final batch = _rows
        .where(
          (e) =>
              !_locked(e.id) && (_selected.isEmpty || _selected.contains(e.id)),
        )
        .take(ctrl.roundLimit)
        .toList();
    if (batch.isEmpty) return;
    await widget.onCards(batch);
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final total = _rows.length;
    final skipped = widget.matches?.skipped ?? 0;
    if (widget.plan != null && total == 0) {
      return Scaffold(
        appBar: AppBar(
          title: Text(
            widget.title,
            style: AppText.h1Small(c).copyWith(fontSize: 20),
          ),
        ),
        body: SafeArea(
          child: Column(
            children: [
              _goalStatus(widget.plan!),
              Expanded(
                child: Center(
                  child: SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.done_all_rounded,
                          color: c.positive,
                          size: 46,
                        ),
                        const SizedBox(height: 12),
                        Text(
                          _goalMarked > 0 ? '已移入待删箱 $_goalMarked 项' : '这批整理好了',
                          style: AppText.h1Small(c),
                        ),
                        const SizedBox(height: 18),
                        if (_goalMarked > 0)
                          FilledButton(
                            onPressed: () => Navigator.pop(context, true),
                            child: const Text('查看待删箱'),
                          ),
                        TextButton(
                          onPressed: () => Navigator.pop(context),
                          child: const Text('返回高效整理'),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }
    return PopScope(
      canPop: !_busy,
      child: Scaffold(
        appBar: AppBar(
          title: Text(
            widget.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppText.h1Small(c).copyWith(fontSize: 20),
          ),
          actions: [
            if (widget.plan != null)
              TextButton(
                onPressed: _busy ? null : () => Navigator.pop(context, true),
                child: const Text('待删箱'),
              )
            else if (!_copies)
              TextButton.icon(
                onPressed: _busy
                    ? null
                    : () => setState(() {
                        _largest = !_largest;
                        _sort();
                        if (_scroll.hasClients) _scroll.jumpTo(0);
                      }),
                icon: const Icon(Icons.swap_vert_rounded, size: 18),
                label: Text(_largest ? '大文件优先' : '最新优先'),
              ),
          ],
        ),
        body: SafeArea(
          top: false,
          child: IgnorePointer(
            ignoring: _busy,
            child: Column(
              children: [
                if (widget.plan != null) _goalStatus(widget.plan!),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          _copies
                              ? '${widget.matches!.groups} 组 · 每组保留一份'
                              : '共 $total 项 · 长按滑选',
                          style: AppText.sub(c),
                        ),
                      ),
                      TextButton(
                        onPressed: () => setState(() {
                          if (_selected.isNotEmpty) {
                            _selected.clear();
                            _bytes = 0;
                          } else {
                            for (final e in _rows) {
                              _set(e, true);
                            }
                          }
                        }),
                        child: Text(_selected.isEmpty ? '全选' : '清空'),
                      ),
                      TextButton(
                        onPressed: () => setState(() {
                          for (final e in _rows) {
                            _set(e, !_selected.contains(e.id));
                          }
                        }),
                        child: const Text('反选'),
                      ),
                    ],
                  ),
                ),
                if (widget.reason != null || widget.matches != null)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                    child: Text(
                      widget.reason ??
                          '${_copies
                              ? "同组为读取内容一致的文件，保留项不参与批选"
                              : widget.matches!.partial
                              ? "部分结果 · 下次可继续检查，请点开核对"
                              : "柔焦与夜景可能误判，请点开核对"}${skipped > 0 ? " · 跳过 $skipped 项" : ""}',
                      style: AppText.sub(c),
                    ),
                  ),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    child: LayoutBuilder(
                      builder: (context, box) {
                        final n = (box.maxWidth / 116).round().clamp(3, 7);
                        final px = DeviceProfile.px(box.maxWidth / n, cap: 460);
                        final pitch = (box.maxWidth + 4) / n;
                        if (!_restored) {
                          _restored = true;
                          WidgetsBinding.instance.addPostFrameCallback((_) {
                            if (!mounted || !_scroll.hasClients) return;
                            if (_initialIndex > 0) {
                              _scroll.jumpTo(
                                ((_initialIndex ~/ n) * pitch).clamp(
                                  0.0,
                                  _scroll.position.maxScrollExtent,
                                ),
                              );
                            }
                            _remember(n, pitch);
                          });
                        }
                        return NotificationListener<ScrollEndNotification>(
                          onNotification: (notification) {
                            if (notification.depth == 0) _remember(n, pitch);
                            return false;
                          },
                          child: GestureDetector(
                            onLongPressStart: (d) =>
                                _drag(d.localPosition, box.biggest, n),
                            onLongPressMoveUpdate: (d) =>
                                _move(d.localPosition, box.biggest, n),
                            onLongPressEnd: (_) => _stop(),
                            onLongPressCancel: _stop,
                            child: GridView.builder(
                              controller: _scroll,
                              padding: EdgeInsets.zero,
                              gridDelegate:
                                  SliverGridDelegateWithFixedCrossAxisCount(
                                    crossAxisCount: n,
                                    mainAxisSpacing: 4,
                                    crossAxisSpacing: 4,
                                  ),
                              itemCount: total,
                              itemBuilder: (context, i) {
                                final e = _rows[i], id = e.id;
                                final on = _selected.contains(id),
                                    locked = _locked(id);
                                final group = widget.matches?.group[id];
                                return GestureDetector(
                                  onTap: () => _preview(i),
                                  child: ClipRRect(
                                    borderRadius: BorderRadius.circular(12),
                                    child: Stack(
                                      fit: StackFit.expand,
                                      children: [
                                        MediaThumb(
                                          item: e.item,
                                          size: px,
                                          heroTag: 'review-$id',
                                          showVideoBadge: false,
                                        ),
                                        DecoratedBox(
                                          decoration: BoxDecoration(
                                            gradient: const LinearGradient(
                                              begin: Alignment.topCenter,
                                              end: Alignment.bottomCenter,
                                              colors: [
                                                Colors.transparent,
                                                Color(0xbb000000),
                                              ],
                                              stops: [.48, 1],
                                            ),
                                            border: on
                                                ? Border.all(
                                                    width: 3,
                                                    color: c.accent,
                                                  )
                                                : null,
                                            borderRadius: BorderRadius.circular(
                                              12,
                                            ),
                                          ),
                                        ),
                                        Positioned(
                                          bottom: 6,
                                          left: 7,
                                          right: 6,
                                          child: Text(
                                            '${group == null ? "" : "第 $group 组 · "}${locked ? "保留" : formatBytes(e.bytes)}\n${group == null ? (widget.hints?[id] ?? e.item.monthKey) : e.source}',
                                            maxLines: 2,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                              color: Colors.white,
                                              fontSize: 11,
                                              height: 1.3,
                                              fontWeight: FontWeight.w600,
                                            ),
                                          ),
                                        ),
                                        if (e.item.isVideo)
                                          const Positioned(
                                            left: 6,
                                            top: 9,
                                            child: Icon(
                                              Icons.play_arrow_rounded,
                                              color: Colors.white,
                                            ),
                                          ),
                                        Positioned(
                                          top: 0,
                                          right: 0,
                                          child: Semantics(
                                            button: !locked,
                                            selected: on,
                                            label: locked
                                                ? '已保护'
                                                : '选择第 ${i + 1} 项',
                                            child: GestureDetector(
                                              behavior: HitTestBehavior.opaque,
                                              onTap: locked
                                                  ? null
                                                  : () {
                                                      AppHaptics.select(
                                                        context,
                                                      );
                                                      setState(
                                                        () => _set(e, !on),
                                                      );
                                                    },
                                              child: SizedBox.square(
                                                dimension: 44,
                                                child: Center(
                                                  child: Container(
                                                    width: 24,
                                                    height: 24,
                                                    decoration: BoxDecoration(
                                                      color: on
                                                          ? c.accent
                                                          : Colors.black38,
                                                      shape: BoxShape.circle,
                                                      border: Border.all(
                                                        color: Colors.white,
                                                        width: 1.6,
                                                      ),
                                                    ),
                                                    child: locked
                                                        ? const Icon(
                                                            Icons.lock_outline,
                                                            size: 14,
                                                            color: Colors.white,
                                                          )
                                                        : on
                                                        ? Icon(
                                                            Icons.check_rounded,
                                                            color: c.accentText,
                                                            size: 17,
                                                          )
                                                        : null,
                                                  ),
                                                ),
                                              ),
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                );
                              },
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
                  child: Column(
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              _selected.isEmpty
                                  ? '点图预览，点圆圈选择'
                                  : '已选 ${_selected.length} 项 · ${formatBytes(_bytes)}',
                              style: AppText.sub(c),
                            ),
                          ),
                          if (widget.plan == null)
                            TextButton.icon(
                              onPressed: total == 0 ? null : _cards,
                              icon: const Icon(Icons.style_outlined, size: 18),
                              label: const Text('逐张看'),
                            ),
                        ],
                      ),
                      Row(
                        children: [
                          Expanded(
                            child: OutlinedButton(
                              onPressed: _selected.isEmpty
                                  ? null
                                  : () => _finish(false),
                              child: const Text('保留所选'),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: FilledButton(
                              style: FilledButton.styleFrom(
                                backgroundColor: c.danger,
                                foregroundColor: Colors.white,
                              ),
                              onPressed: _selected.isEmpty
                                  ? null
                                  : () => _finish(true),
                              child: const Text('移入待删箱'),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
