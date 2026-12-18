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
    if (!widget.visible || !_c.hasMore) return;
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
      OrganizeStage.empty => Column(
        children: [
          Align(
            alignment: Alignment.centerLeft,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 68, 0),
              child: TextButton.icon(
                onPressed: _options,
                icon: const Icon(Icons.tune_rounded),
                label: Text('整理范围 · ${OrganizeController.periods[_c.days]}'),
              ),
            ),
          ),
          if (_c.trash.count > 0)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: TextButton.icon(
                onPressed: _openTrash,
                icon: const Icon(Icons.delete_outline),
                label: Text('待删箱 · ${_c.trash.count}'),
              ),
            ),
          Expanded(child: EmptyStateView(onRefresh: _c.nextRound)),
        ],
      ),
      OrganizeStage.error => ErrorStateView(
        message: _c.error ?? '未知错误',
        onRetry: () => _c.init(),
      ),
      OrganizeStage.finished => ReportView(
        total: _c.total,
        deleted: _c.deletedThisRound,
        favorites: _c.favThisRound,
        approxMb: _c.markedMb,
        duration: _c.roundDuration,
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
                  Text('每轮张数', style: AppText.sub(c)),
                  Wrap(
                    spacing: 10,
                    children: [
                      for (final n in [16, 50, 300])
                        ChoiceChip(
                          label: Text('$n 张'),
                          selected: limit == n,
                          showCheckmark: false,
                          onSelected: (_) => update(() => limit = n),
                        ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  Text('照片顺序', style: AppText.sub(c)),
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

  Widget _buildSwiping(BuildContext context) {
    final c = context.c;
    final resume = _c.resumable;
    final item = _c.currentItem!;
    final right = _c.rightFavorite;
    void act(SwipeDecision decision) =>
        _stackKey.currentState?.trigger(decision);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: AppSpace.pageH),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: InkWell(
                  onTap: _options,
                  borderRadius: BorderRadius.circular(10),
                  child: Row(
                    children: [
                      Flexible(
                        child: Text(
                          widget.albumName ?? item.monthLabel,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppText.h1Small(c).copyWith(fontSize: 24),
                        ),
                      ),
                      const SizedBox(width: 4),
                      Icon(Icons.expand_more_rounded, color: c.ink2),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 6),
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
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: InkWell(
                  onTap: _options,
                  child: Row(
                    children: [
                      Icon(Icons.tune_rounded, size: 16, color: c.ink2),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          [
                            if (_c.days > 0)
                              OrganizeController.periods[_c.days]!,
                            _c.sort.label,
                            '每轮 ${_c.roundLimit} 张',
                          ].join(' · '),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppText.sub(c),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Text(
                '${_c.seen} / ${_c.total}',
                style: AppText.num(
                  TextStyle(
                    color: c.ink,
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 9),
          LinearProgressIndicator(
            value: _c.progress,
            minHeight: 4,
            borderRadius: BorderRadius.circular(4),
            color: c.accentDeep,
            backgroundColor: c.ink.withValues(alpha: .09),
          ),
          const SizedBox(height: 16),
          if (resume != null) ...[
            ResumeBanner(
              progress: resume,
              onResume: _c.resume,
              onDismiss: _c.discardResume,
            ),
            const SizedBox(height: 10),
          ],
          Expanded(
            child: SwipeCardStack(
              key: _stackKey,
              current: item,
              next1: _c.nextItem1,
              next2: _c.nextItem2,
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
          const SizedBox(height: 12),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(Icons.swipe_rounded, color: c.ink3, size: 15),
              const SizedBox(width: 6),
              Text(
                right
                    ? '左滑待删   ·   上滑保留   ·   右滑收藏'
                    : '左滑待删   ·   上滑收藏   ·   右滑保留',
                style: AppText.sub(c).copyWith(fontSize: 12),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              GlassIconButton(
                size: 48,
                iconSize: 22,
                tooltip: '撤销',
                icon: Icons.undo_rounded,
                onTap: _c.seen == 0
                    ? null
                    : () {
                        if (_stackKey.currentState?.busy == false) _c.undo();
                      },
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _ActionButton(
                  decision: SwipeDecision.delete,
                  onTap: act,
                ),
              ),
              const SizedBox(width: 8),
              GlassIconButton(
                size: 48,
                iconSize: 22,
                tooltip: right ? '保留' : '收藏',
                icon: right
                    ? Icons.check_rounded
                    : Icons.favorite_border_rounded,
                onTap: () =>
                    act(right ? SwipeDecision.keep : SwipeDecision.favorite),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _ActionButton(
                  decision: right ? SwipeDecision.favorite : SwipeDecision.keep,
                  onTap: act,
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
        ],
      ),
    );
  }
}

class _ActionButton extends StatelessWidget {
  const _ActionButton({required this.decision, required this.onTap});
  final SwipeDecision decision;
  final ValueChanged<SwipeDecision> onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final delete = decision == SwipeDecision.delete;
    final (icon, label) = switch (decision) {
      SwipeDecision.delete => (Icons.close_rounded, '待删'),
      SwipeDecision.favorite => (Icons.favorite_rounded, '收藏'),
      SwipeDecision.keep => (Icons.check_rounded, '保留'),
    };
    return SizedBox(
      height: 54,
      child: FilledButton(
        style: FilledButton.styleFrom(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          foregroundColor: delete
              ? (context.isDark
                    ? const Color(0xFFFFACAD)
                    : const Color(0xFFAA2C3C))
              : c.accentText,
          backgroundColor: delete
              ? Color.alphaBlend(c.danger.withValues(alpha: .14), c.glass)
              : c.accent,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
          ),
        ),
        onPressed: () => onTap(decision),
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Row(
            children: [
              Icon(icon, size: 22),
              const SizedBox(width: 5),
              Text(
                label,
                style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
