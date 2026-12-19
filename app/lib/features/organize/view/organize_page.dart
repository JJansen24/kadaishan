import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../../../core/device_profile.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_theme.dart';
import '../../../data/models/media_item.dart';
import '../../../data/repositories/trash_bin.dart';
import '../../../widgets/glass.dart';
import '../../trash/view/trash_bin_page.dart';
import '../../viewer/media_viewer_page.dart';
import '../../../data/services/thumb_cache.dart';
import '../organize_controller.dart';
import '../widgets/empty_states.dart';
import '../widgets/report_sheet.dart';
import '../widgets/resume_banner.dart';
import '../widgets/round_grid.dart';
import '../widgets/swipe_card_stack.dart';

/// 整理页 —— 卡片滑流（核心）
class OrganizePage extends StatefulWidget {
  const OrganizePage({
    super.key,
    this.albumId,
    this.albumName,
    this.filter = MediaFilter.all,
    this.trash,
    this.trashRevision = 0,
    this.visible = true,
  });

  /// 限定只整理某个相簿；为 null 表示「所有照片」
  final String? albumId;
  final String? albumName;
  final MediaFilter filter;
  final TrashBin? trash;
  final int trashRevision;
  final bool visible;

  @override
  State<OrganizePage> createState() => _OrganizePageState();
}

class _OrganizePageState extends State<OrganizePage>
    with WidgetsBindingObserver {
  late final OrganizeController _c;
  final _preloader = ThumbPreloader(ahead: DeviceProfile.preloadAhead);
  final _stackKey = GlobalKey<SwipeCardStackState>();

  /// 缓存的屏幕宽度。
  /// ⚠️ 不能在 _onChanged 里调 MediaQuery.sizeOf：
  /// controller.init() 在 initState 中就会 notify，此时还没轮到 build，
  /// 访问 InheritedWidget 会抛 "dependOnInheritedWidgetOfExactType was
  /// called before initState() completed"。
  double _screenW = 360;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _c = OrganizeController(
      albumId: widget.albumId,
      albumName: widget.albumName,
      filter: widget.filter,
      trash: widget.trash,
    );
    _c.addListener(_onChanged);
    _c.init();
  }

  @override
  void didUpdateWidget(OrganizePage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.visible && oldWidget.visible) {
      _stackKey.currentState?.cancelMotion();
      _c.flush();
      _preloader.dispose();
    }
    if (widget.trashRevision != oldWidget.trashRevision) _c.reconcileTrash();
    if (widget.visible && !oldWidget.visible) _onChanged();
  }

  @override
  void didHaveMemoryPressure() {
    thumbCache.clear();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) {
      _c.flush();
    } else if (_c.stage == OrganizeStage.needPermission) {
      _c.refreshPermission();
    }
  }

  void _onChanged() {
    if (!mounted) return;
    setState(() {});
    // 游标变化时预热窗口内的缩略图；尺寸必须与前台卡片一致，
    // 否则预热出来的图在缓存里是另一档，等于白做。
    if (!widget.visible || _c.stage != OrganizeStage.swiping || !_c.hasMore) {
      _preloader.dispose();
      return;
    }
    _preloader.warmAround(
      _c.queueSnapshot,
      _c.seen,
      size: DeviceProfile.cardThumb(_screenW),
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _preloader.dispose();
    _c.removeListener(_onChanged);
    _c.dispose();
    super.dispose();
  }

  Future<void> _decide(SwipeDecision d) async {
    HapticFeedback.lightImpact();
    switch (d) {
      case SwipeDecision.delete:
        await _c.markDelete();
      case SwipeDecision.keep:
        await _c.keep();
      case SwipeDecision.favorite:
        await _c.favorite();
    }
  }

  @override
  Widget build(BuildContext context) {
    // 在这里安全地取屏幕宽度（build 期间访问 InheritedWidget 是合法的）
    _screenW = MediaQuery.sizeOf(context).width;
    return switch (_c.stage) {
      OrganizeStage.needPermission => PermissionStateView(
        access: _c.access,
        onRequest: () => _c.retryPermission(),
        onOpenSettings: () => _c.repo.permission.openSettings(),
        onSelectMore: () => _c.repo.permission.presentLimited(),
      ),
      OrganizeStage.loading => const LoadingStateView(),
      OrganizeStage.empty => _buildSwiping(context),
      OrganizeStage.error => ErrorStateView(
        message: _c.sort == SortMode.largest
            ? '无法按文件大小读取，请重试以恢复最新优先'
            : _c.error ?? '未知错误',
        onRetry: () => _c.sort == SortMode.largest
            ? _c.configure(
                _c.roundLimit,
                SortMode.newest,
                _c.rightFavorite,
                _c.days,
              )
            : _c.init(),
      ),
      OrganizeStage.finished => ReportView(
        total: _c.total,
        deleted: _c.deletedThisRound,
        favorites: _c.favThisRound,
        approxMb: _c.markedMb,
        duration: _c.roundDuration,
        onUndo: _c.undo,
        onNextRound: () => _c.nextRound(),
        onViewTrash: () => _openTrash(),
      ),
      OrganizeStage.swiping => _buildSwiping(context),
    };
  }

  Future<void> _openTrash() async {
    if (_stackKey.currentState?.busy == true) return;
    await _c.flush();
    if (!mounted) return;
    final before = _c.trash.count;
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => TrashBinPage(
          trash: _c.trash,
          onCommit: (ids) => _c.commitDelete(ids),
        ),
      ),
    );
    if (!mounted) return;
    // 回来后刷新队列（已删的会从相册消失）
    if (before != _c.trash.count) await _c.nextRound();
  }

  Future<void> _options() async {
    if (_stackKey.currentState?.busy == true) return;
    var limit = _c.roundLimit;
    var sort = _c.sort;
    var right = _c.rightFavorite;
    var period = _c.days;
    final apply = await showModalBottomSheet<bool>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      backgroundColor: context.c.paper,
      useSafeArea: true,
      builder: (context) => StatefulBuilder(
        builder: (context, update) {
          final c = context.c;
          return SafeArea(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(22, 0, 22, 22),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text('整理方式', style: AppText.h1Small(c)),
                  const SizedBox(height: 22),
                  Text('拍摄时间', style: AppText.sub(c)),
                  Wrap(
                    spacing: 8,
                    children: [
                      for (final entry in OrganizeController.periods.entries)
                        ChoiceChip(
                          label: Text(entry.value),
                          selected: period == entry.key,
                          showCheckmark: false,
                          onSelected: (_) => update(() => period = entry.key),
                        ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  Text('每轮数量', style: AppText.sub(c)),
                  Wrap(
                    spacing: 10,
                    children: [
                      for (final n in [16, 50, 300])
                        ChoiceChip(
                          label: Text('$n 项'),
                          selected: limit == n,
                          showCheckmark: false,
                          onSelected: (_) => update(() => limit = n),
                        ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  Text('排列顺序', style: AppText.sub(c)),
                  Wrap(
                    spacing: 10,
                    children: [
                      for (final s in SortMode.values)
                        ChoiceChip(
                          label: Text(s.label),
                          selected: sort == s,
                          showCheckmark: false,
                          onSelected: (_) => update(() => sort = s),
                        ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  SwitchListTile.adaptive(
                    contentPadding: EdgeInsets.zero,
                    value: right,
                    title: const Text('右滑收藏'),
                    subtitle: Text(
                      right ? '左滑待删 · 上滑保留' : '左滑待删 · 右滑保留 · 上滑收藏',
                    ),
                    onChanged: (v) => update(() => right = v),
                  ),
                  const SizedBox(height: 18),
                  SizedBox(
                    width: double.infinity,
                    height: 52,
                    child: FilledButton(
                      onPressed: () => Navigator.pop(context, true),
                      child: Text(
                        limit == _c.roundLimit &&
                                sort == _c.sort &&
                                period == _c.days
                            ? '完成'
                            : '按新设置开始下一轮',
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
    if (mounted && apply == true) {
      await _c.configure(limit, sort, right, period);
    }
  }

  Future<void> _openGrid() async {
    if (_stackKey.currentState?.busy != false || !_c.hasMore) return;
    final items = _c.queueSnapshot.skip(_c.seen).toList(growable: false);
    final result = await Navigator.of(context).push<RoundSelection>(
      MaterialPageRoute(builder: (_) => RoundGrid(items: items)),
    );
    if (!mounted || result == null || result.ids.isEmpty) return;
    HapticFeedback.lightImpact();
    await _c.decideBatch(result.ids, mark: result.mark);
  }

  Widget _buildSwiping(BuildContext context) {
    final c = context.c;
    final resume = _c.resumable;
    final item = _c.currentItem;
    final right = _c.rightFavorite;
    void act(SwipeDecision decision) =>
        _stackKey.currentState?.trigger(decision);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: AppSpace.pageH),
      child: LayoutBuilder(
        builder: (context, bounds) {
          final compact = bounds.maxHeight < 560 || bounds.maxWidth < 300;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SizedBox(height: 12),
              Row(
                children: [
                  if (bounds.maxWidth >= 265) ...[
                    const _BrandMark(),
                    const SizedBox(width: 10),
                  ],
                  Expanded(
                    child: Text(
                      widget.albumId == null ? '翻篇' : widget.albumName ?? '整理',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppText.h1Small(c)
                          .copyWith(fontSize: 24, fontWeight: FontWeight.w900),
                    ),
                  ),
                  if (item != null)
                    TextButton.icon(
                      onPressed: _openGrid,
                      icon: const Icon(Icons.checklist_rounded, size: 21),
                      label: const Text('批量'),
                      style: TextButton.styleFrom(
                        foregroundColor: c.ink,
                        backgroundColor: c.glass,
                        padding: const EdgeInsets.symmetric(horizontal: 13),
                        minimumSize: const Size(0, 42),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        side: BorderSide(color: c.glassLine),
                      ),
                    ),
                  const SizedBox(width: 10),
                  Badge(
                    isLabelVisible: _c.trash.count > 0,
                    label: Text('${_c.trash.count}'),
                    backgroundColor: c.danger,
                    child: GlassIconButton(
                      tooltip: '待删箱',
                      icon: Icons.delete_outline_rounded,
                      onTap: _openTrash,
                    ),
                  ),
                  const SizedBox(width: 52),
                ],
              ),
              SizedBox(height: compact ? 3 : 10),
              Row(
                children: [
                  for (final f in [
                    MediaFilter.all,
                    MediaFilter.photo,
                    MediaFilter.video,
                  ])
                    _FilterTab(
                      filter: f,
                      active: _c.filter == f,
                      onTap: () {
                        if (_stackKey.currentState?.busy != true) {
                          _c.changeFilter(f);
                        }
                      },
                    ),
                  Expanded(
                    child: Align(
                      alignment: Alignment.centerRight,
                      child: InkWell(
                        borderRadius: BorderRadius.circular(12),
                        onTap: _options,
                        child: SizedBox(
                          height: 44,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Flexible(
                                child: Text(
                                  [
                                    if (_c.days > 0)
                                      OrganizeController.periods[_c.days]!,
                                    _c.sort.label,
                                  ].join(' · '),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w600,
                                    color: c.ink2,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 5),
                              Icon(Icons.tune_rounded, size: 18, color: c.ink2),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              SizedBox(height: compact ? 4 : 12),
              if (resume != null) ...[
                ResumeBanner(
                  progress: resume,
                  onResume: _c.resume,
                  onDismiss: _c.discardResume,
                ),
                const SizedBox(height: 8),
              ],
              if (item == null)
                Expanded(
                  child: Center(
                    child: SingleChildScrollView(
                      child: EmptyStateView(onRefresh: _c.reviewAgain),
                    ),
                  ),
                )
              else ...[
                Expanded(
                  child: SwipeCardStack(
                    key: _stackKey,
                    current: item,
                    next1: _c.nextItem1,
                    next2: _c.nextItem2,
                    index: _c.seen,
                    total: _c.total,
                    onDecision: _decide,
                    rightFavorite: right,
                    onTapCard: () => openMediaViewer(
                      context,
                      item,
                      heroTag: item.id,
                      onDelete: () => act(SwipeDecision.delete),
                      onKeep: () => act(SwipeDecision.keep),
                    ),
                  ),
                ),
                SizedBox(height: compact ? 8 : 20),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: [
                    _ActionButton(
                      icon: Icons.undo_rounded,
                      label: '撤销',
                      color: c.ink,
                      compact: compact,
                      onTap: _c.seen == 0
                          ? null
                          : () {
                              if (_stackKey.currentState?.busy == false) {
                                _c.undo();
                              }
                            },
                    ),
                    _ActionButton(
                      icon: Icons.close_rounded,
                      label: '左滑待删',
                      color: c.danger,
                      compact: compact,
                      large: true,
                      onTap: () => act(SwipeDecision.delete),
                    ),
                    _ActionButton(
                      icon: Icons.favorite_rounded,
                      label: right ? '右滑收藏' : '上滑收藏',
                      color: const Color(0xFFF49A32),
                      compact: compact,
                      onTap: () => act(SwipeDecision.favorite),
                    ),
                    _ActionButton(
                      icon: Icons.check_rounded,
                      label: right ? '上滑保留' : '右滑保留',
                      color: c.accentText,
                      fill: c.accent,
                      compact: compact,
                      large: true,
                      onTap: () => act(SwipeDecision.keep),
                    ),
                  ],
                ),
                SizedBox(height: compact ? 8 : 19),
              ],
            ],
          );
        },
      ),
    );
  }
}

class _BrandMark extends StatelessWidget {
  const _BrandMark();
  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return SizedBox(
      width: 33,
      height: 34,
      child: Stack(
        alignment: Alignment.center,
        children: [
          Positioned(
            left: 1,
            bottom: 2,
            child: Transform.rotate(
              angle: -.23,
              child: Container(
                width: 24,
                height: 29,
                decoration: BoxDecoration(
                  color: context.isDark ? c.ink2 : c.ink,
                  borderRadius: BorderRadius.circular(7),
                ),
              ),
            ),
          ),
          Positioned(
            right: 0,
            top: 1,
            child: Transform.rotate(
              angle: .14,
              child: Container(
                width: 26,
                height: 29,
                decoration: BoxDecoration(
                  color: c.accent,
                  borderRadius: BorderRadius.circular(7),
                ),
                child: Stack(
                  children: [
                    Positioned(
                      bottom: 1,
                      left: 2,
                      child: Icon(
                        Icons.landscape_rounded,
                        size: 22,
                        color: c.accentText,
                      ),
                    ),
                    const Positioned(
                      top: 5,
                      right: 5,
                      child: Icon(Icons.circle, size: 6, color: Colors.white),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _FilterTab extends StatelessWidget {
  const _FilterTab({
    required this.filter,
    required this.active,
    required this.onTap,
  });
  final MediaFilter filter;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return Semantics(
      selected: active,
      button: true,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        child: SizedBox(
          height: 44,
          width: 56,
          child: Stack(
            alignment: Alignment.centerLeft,
            children: [
              Text(
                filter.label,
                style: TextStyle(
                  fontSize: 17,
                  fontWeight: active ? FontWeight.w800 : FontWeight.w500,
                  color: active ? c.ink : c.ink3,
                ),
              ),
              if (active)
                Positioned(
                  bottom: 1,
                  left: 6,
                  child: Container(
                    width: 22,
                    height: 4,
                    decoration: BoxDecoration(
                      color: c.accent,
                      borderRadius: BorderRadius.circular(4),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ActionButton extends StatelessWidget {
  const _ActionButton({
    required this.icon,
    required this.label,
    required this.color,
    required this.onTap,
    required this.compact,
    this.large = false,
    this.fill,
  });
  final IconData icon;
  final String label;
  final Color color;
  final VoidCallback? onTap;
  final bool compact;
  final bool large;
  final Color? fill;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final size = large ? (compact ? 55.0 : 68.0) : (compact ? 44.0 : 52.0);
    return Semantics(
      button: true,
      enabled: onTap != null,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(30),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              height: compact ? 55 : 68,
              child: Center(
                child: Container(
                  width: size,
                  height: size,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: fill ?? c.glass,
                    border: Border.all(color: fill ?? c.glassLine),
                    boxShadow: [
                      BoxShadow(
                        blurRadius: 12,
                        offset: const Offset(0, 4),
                        color: (fill ?? c.shadow).withValues(
                          alpha: fill != null ? .22 : .06,
                        ),
                      ),
                    ],
                  ),
                  child: Icon(
                    icon,
                    size: large ? (compact ? 32 : 39) : 24,
                    color: onTap == null ? c.ink.withValues(alpha: .26) : color,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 5),
            Text(
              label,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: onTap == null ? c.ink3 : c.ink2,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
