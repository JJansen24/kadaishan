import 'package:material_ui/material_ui.dart';

import '../../../widgets/action_feedback.dart';

import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/app_haptics.dart';
import '../../../core/device_profile.dart';
import '../../../core/theme/app_motion.dart';
import '../../../core/theme/app_theme.dart';
import '../../../data/models/media_item.dart';
import '../../../data/repositories/progress_store.dart';
import '../../../data/repositories/review_protection.dart';
import '../../../data/repositories/trash_bin.dart';
import '../../../data/services/media_permission_service.dart';
import '../../../data/services/review_rules.dart';
import '../../../data/services/thumb_cache.dart';
import '../../../widgets/app_ui.dart';
import '../../../widgets/drag_dismiss.dart';
import '../../../widgets/glass.dart';
import '../../../widgets/press_feedback.dart';
import '../../trash/view/trash_bin_page.dart';
import '../../viewer/media_viewer_page.dart';
import '../organize_controller.dart';
import '../widgets/empty_states.dart';
import '../widgets/photo_backdrop.dart';
import '../widgets/report_sheet.dart';
import '../widgets/resume_banner.dart';
import '../widgets/round_grid.dart';
import '../widgets/swipe_card_stack.dart';
import '../widgets/type_panel.dart';
import 'efficient_page.dart';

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
  State<OrganizePage> createState() => OrganizePageState();
}

class OrganizePageState extends State<OrganizePage>
    with WidgetsBindingObserver, SingleTickerProviderStateMixin {
  late final OrganizeController _c;
  OrganizeController get controller => _c;
  final _preloader = ThumbPreloader(ahead: DeviceProfile.preloadAhead);
  final _reveal = ValueNotifier<(String?, double)>((null, 0));
  final _binKey = GlobalKey();
  Offset? _binCenter() {
    final box = _binKey.currentContext?.findRenderObject();
    return box is RenderBox && box.hasSize
        ? box.localToGlobal(box.size.center(Offset.zero))
        : null;
  }

  final _stackKey = GlobalKey<SwipeCardStackState>();
  late final AnimationController _menuCtrl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 330),
    reverseDuration: AppMotion.menu,
  );
  late final _menuFade = _menuCtrl.drive(CurveTween(curve: AppMotion.blend));
  late final _menuMotion = _menuCtrl.drive(CurveTween(curve: AppMotion.travel));
  late final _menuScale = Tween<double>(
    begin: .935,
    end: 1,
  ).animate(_menuMotion);
  late final _menuSlide = Tween(
    begin: const Offset(0, -.045),
    end: Offset.zero,
  ).animate(_menuMotion);

  /// 缓存的屏幕宽度。
  /// ⚠️ 不能在 _onChanged 里调 MediaQuery.sizeOf：
  /// controller.init() 在 initState 中就会 notify，此时还没轮到 build，
  /// 访问 InheritedWidget 会抛 "dependOnInheritedWidgetOfExactType was
  /// called before initState() completed"。
  double _screenW = 360;
  int _mix = 0;
  bool _shuffling = false;
  Future<void> _shuffle() async {
    if (_shuffling || _stackKey.currentState?.busy == true) return;
    AppHaptics.select(context);
    _setMenu(false);
    setState(() {
      _shuffling = true;
      _mix++;
    });
    try {
      await _c.shuffleRound();
    } finally {
      if (mounted) setState(() => _shuffling = false);
    }
  }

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
    _c.init().then((_) => _refreshArrivals());
  }

  int _arrivalRun = 0;
  Set<String> _arrivals = {};
  Future<void> _refreshArrivals() async {
    if (!mounted || widget.albumName != null || !_c.access.canRead) return;
    final run = ++_arrivalRun;
    try {
      final prefs = await SharedPreferences.getInstance();
      final since = Arrivals.since(prefs, DateTime.now());
      final albums = await ReviewProtection.albums();
      final ids = await catalogChannel.invokeListMethod<String>('arrivals', {
        'since': since,
        'albums': albums.toList(),
      });
      final favorites = (await FavoriteStore.load()).toSet();
      if (!mounted || run != _arrivalRun) return;
      setState(
        () => _arrivals = (ids ?? const <String>[])
            .where(
              (id) =>
                  !favorites.contains(id) &&
                  !_c.reviewed(id) &&
                  !_c.trash.contains(id),
            )
            .toSet(),
      );
    } catch (_) {
      // 首页提示不阻塞原本的整理流程。
      if (mounted && run == _arrivalRun) setState(() => _arrivals = {});
    }
  }

  @override
  void didUpdateWidget(OrganizePage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.visible && oldWidget.visible) {
      _menu = false;
      _menuCtrl.value = 0;
      _stackKey.currentState?.cancelMotion();
      _reveal.value = (null, 0);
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
      _c.refreshPermission().then((_) => _refreshArrivals());
    } else {
      _refreshArrivals();
    }
  }

  void _onChanged() {
    if (!mounted) return;
    setState(() {});
    if (_reveal.value.$1 != _c.currentItem?.id) _reveal.value = (null, 0);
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
    _reveal.dispose();
    _menuCtrl.dispose();
    _preloader.dispose();
    _c.removeListener(_onChanged);
    _c.dispose();
    super.dispose();
  }

  Future<void> _decide(SwipeDecision d) async {
    AppHaptics.confirm(context);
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
    // 换一组时保留旧卡直到新队列就绪，不在整页和加载占位图之间闪切。
    if (_shuffling &&
        _c.currentItem != null &&
        _c.stage == OrganizeStage.loading) {
      return _buildSwiping(context);
    }
    return switch (_c.stage) {
      OrganizeStage.needPermission => PermissionStateView(
        access: _c.access,
        permissions: _c.repo.permission,
        onRequest: ({required includeLocation, required includeManageMedia}) =>
            _c.retryPermission(
              includeLocation: includeLocation,
              includeManageMedia: includeManageMedia,
            ),
        onOpenSettings: () => _c.repo.permission.openSettings(),
        onSelectMore: () => _c.repo.permission.presentLimited(),
        onRefresh: () => _c.refreshPermission(),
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

  bool _menu = false;

  void _setMenu(bool open) {
    if (_menu == open) return;
    setState(() => _menu = open);
    final instant = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (instant) {
      _menuCtrl.value = open ? 1 : 0;
    } else if (open) {
      _menuCtrl.forward();
    } else {
      _menuCtrl.reverse();
    }
  }

  Future<void> _efficient({bool smart = false}) async {
    if (_stackKey.currentState?.busy == true) return;
    _setMenu(false);
    await _c.flush();
    if (!mounted) return;
    await Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (_) => EfficientPage(controller: _c, startSmart: smart),
      ),
    );
    if (mounted) {
      _c.reconcileTrash();
      _onChanged();
      _refreshArrivals();
    }
  }

  Future<void> _openGrid() async {
    if (_stackKey.currentState?.busy != false || !_c.hasMore) return;
    final items = _c.queueSnapshot.skip(_c.seen).toList(growable: false);
    final result = await Navigator.of(context).push<RoundSelection>(
      MaterialPageRoute(builder: (_) => RoundGrid(items: items)),
    );
    if (!mounted || result == null || result.ids.isEmpty) return;
    final ids = result.ids.toSet();
    if (result.mark) {
      try {
        ids.removeAll(await ReviewProtection.load());
      } catch (_) {
        if (mounted) {
          showAppToast(context, '无法核对保护状态，未移入待删箱', tone: AppToastTone.error);
        }
        return;
      }
      if (!mounted) return;
      final skipped = result.ids.length - ids.length;
      if (skipped > 0) {
        showAppToast(context, '已跳过收藏和受保护相簿中的 $skipped 项');
      }
      if (ids.isEmpty) return;
    }
    AppHaptics.confirm(context);
    await _c.decideBatch(ids, mark: result.mark);
  }

  Widget _buildSwiping(BuildContext context) {
    final c = context.c;
    final reduced = MediaQuery.disableAnimationsOf(context);
    final resume = _c.resumable;
    final item = _c.currentItem;
    final label = _c.filter == MediaFilter.all ? '混合' : _c.filter.label;
    void close() => _setMenu(false);
    return PopScope(
      canPop: !_menu,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _menu) close();
      },
      child: AbsorbPointer(
        absorbing: _shuffling,
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (item != null)
              PhotoBackdrop(
                current: item,
                next: _c.nextItem1,
                progress: _reveal,
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 10, 18, 8),
              child: Column(
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: PressFeedback(
                            scale: .96,
                            child: InkWell(
                              borderRadius: BorderRadius.circular(22),
                              onTap: () {
                                if (_stackKey.currentState?.busy != true) {
                                  AppHaptics.select(context);
                                  _setMenu(!_menu);
                                }
                              },
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      '整理',
                                      style: AppText.h1Small(c).copyWith(
                                        fontSize: 24,
                                        fontWeight: FontWeight.w900,
                                      ),
                                    ),
                                    const SizedBox(width: 7),
                                    Container(
                                      padding: const EdgeInsets.fromLTRB(
                                        12,
                                        4,
                                        7,
                                        5,
                                      ),
                                      decoration: BoxDecoration(
                                        color: c.accent,
                                        borderRadius: BorderRadius.circular(24),
                                      ),
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Text(
                                            label,
                                            style: TextStyle(
                                              fontSize: 20,
                                              fontWeight: FontWeight.w800,
                                              color: c.accentText,
                                            ),
                                          ),
                                          const SizedBox(width: 4),
                                          AnimatedRotation(
                                            turns: _menu ? 0.5 : 0,
                                            duration: const Duration(
                                              milliseconds: 220,
                                            ),
                                            curve: Curves.easeOutCubic,
                                            child: AppChevron(
                                              direction:
                                                  AppChevronDirection.down,
                                              color: c.accentText,
                                              size: 16,
                                              strokeWidth: 2.2,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      GlassIconButton(
                        size: 39,
                        icon: Icons.undo_rounded,
                        tooltip: '撤销',
                        onTap: _c.seen == 0
                            ? null
                            : () {
                                if (_stackKey.currentState?.busy == false) {
                                  AppHaptics.select(context);
                                  close();
                                  _c.undo();
                                }
                              },
                      ),
                      const SizedBox(width: 7),
                      GlassIconButton(
                        size: 39,
                        tooltip: '随机换一组',
                        onTap: _shuffle,
                        child: AnimatedRotation(
                          turns: _mix.toDouble(),
                          duration: reduced
                              ? Duration.zero
                              : const Duration(milliseconds: 520),
                          curve: AppMotion.travel,
                          child: const Icon(Icons.sync_rounded, size: 20),
                        ),
                      ),
                      const SizedBox(width: 7),
                      Badge(
                        key: _binKey,
                        isLabelVisible: _c.trash.count > 0,
                        label: RollingCount(_c.trash.count),
                        backgroundColor: c.danger,
                        child: GlassIconButton(
                          size: 39,
                          tooltip: '待删箱',
                          onTap: () {
                            close();
                            _openTrash();
                          },
                          child: ActionPulse(
                            value: _c.trash.count,
                            child: const Icon(
                              Icons.delete_outline_rounded,
                              size: 20,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Expanded(
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        Column(
                          children: [
                            Row(
                              children: [
                                TextButton.icon(
                                  onPressed: _efficient,
                                  icon: Badge(
                                    backgroundColor: c.positive,
                                    isLabelVisible: _arrivals.any(
                                      (id) =>
                                          !_c.reviewed(id) &&
                                          !_c.trash.contains(id),
                                    ),
                                    child: const Icon(
                                      Icons.bolt_rounded,
                                      size: 18,
                                    ),
                                  ),
                                  label: const Text('高效整理'),
                                  style: TextButton.styleFrom(
                                    foregroundColor: c.positive,
                                    minimumSize: const Size(0, 36),
                                    padding: const EdgeInsets.only(right: 6),
                                    tapTargetSize:
                                        MaterialTapTargetSize.shrinkWrap,
                                  ),
                                ),
                                if (widget.albumName == null &&
                                    context.sw >= 360 &&
                                    _c.selectedDay == null &&
                                    _c.days == 0 &&
                                    MediaQuery.textScalerOf(context)
                                            .scale(14) <=
                                        15)
                                  TextButton.icon(
                                    icon: const Icon(
                                      Icons.auto_awesome_rounded,
                                      size: 16,
                                    ),
                                    label: const Text('智能建议'),
                                    onPressed: () => _efficient(smart: true),
                                    style: TextButton.styleFrom(
                                      foregroundColor: c.accentDeep,
                                      minimumSize: const Size(0, 36),
                                      padding: const EdgeInsets.only(right: 10),
                                      tapTargetSize:
                                          MaterialTapTargetSize.shrinkWrap,
                                    ),
                                  )
                                else if (widget.albumName == null)
                                  IconButton(
                                    tooltip: '智能建议',
                                    onPressed: () => _efficient(smart: true),
                                    icon: Icon(
                                      Icons.auto_awesome_rounded,
                                      size: 19,
                                      color: c.accentDeep,
                                    ),
                                    constraints: const BoxConstraints.tightFor(
                                      width: 38,
                                      height: 38,
                                    ),
                                    padding: EdgeInsets.zero,
                                    visualDensity: VisualDensity.compact,
                                  ),
                                if (widget.albumName != null ||
                                    _c.selectedDay != null ||
                                    _c.days > 0)
                                  Flexible(
                                    child: Text(
                                      [
                                        if (widget.albumName != null)
                                          widget.albumName!,
                                        if (_c.selectedDay != null)
                                          _c.selectedDay!
                                              .toString()
                                              .split(' ')
                                              .first
                                        else if (_c.days > 0)
                                          OrganizeController.periods[_c.days]!,
                                      ].join(' · '),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: AppText.sub(c),
                                    ),
                                  ),
                                Expanded(
                                  flex: 2,
                                  child: TweenAnimationBuilder<double>(
                                    tween: Tween(
                                      end: _c.total == 0
                                          ? 0.0
                                          : _c.seen / _c.total,
                                    ),
                                    duration: reduced
                                        ? Duration.zero
                                        : AppMotion.menu,
                                    curve: AppMotion.arrive,
                                    builder: (_, value, _) =>
                                        LinearProgressIndicator(
                                          value: value,
                                          color: c.accentDeep,
                                          backgroundColor: c.accent.withValues(
                                            alpha: .25,
                                          ),
                                          minHeight: 5,
                                          borderRadius: BorderRadius.circular(
                                            9,
                                          ),
                                        ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                TextButton.icon(
                                  onPressed: item == null ? null : _openGrid,
                                  icon: const Icon(
                                    Icons.grid_view_rounded,
                                    size: 16,
                                  ),
                                  label: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      RollingCount(_c.seen),
                                      Text(' / ${_c.total} · 批量'),
                                    ],
                                  ),
                                  style: TextButton.styleFrom(
                                    foregroundColor: c.accentDeep,
                                    minimumSize: const Size(0, 36),
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 4,
                                    ),
                                    tapTargetSize:
                                        MaterialTapTargetSize.shrinkWrap,
                                  ),
                                ),
                              ],
                            ),
                            if (resume != null)
                              ResumeBanner(
                                progress: resume,
                                onResume: _c.resume,
                                onDismiss: _c.discardResume,
                              ),
                            const SizedBox(height: 8),
                            if (item == null)
                              Expanded(
                                child: Center(
                                  child: SingleChildScrollView(
                                    child: EmptyStateView(
                                      onRefresh: _c.reviewAgain,
                                    ),
                                  ),
                                ),
                              )
                            else
                              Expanded(
                                child: TickerMode(
                                  enabled: !_menu,
                                  child: AnimatedScale(
                                    scale: _shuffling && !reduced ? .955 : 1,
                                    curve: AppMotion.release,
                                    duration: reduced
                                        ? Duration.zero
                                        : AppMotion.menu,
                                    child: SwipeCardStack(
                                      key: _stackKey,
                                      trashCenter: _binCenter,
                                      onReveal: (t) =>
                                          _reveal.value = (item.id, t),
                                      current: item,
                                      next1: _c.nextItem1,
                                      next2: _c.nextItem2,
                                      index: _c.seen,
                                      total: _c.total,
                                      onDecision: _decide,
                                      rightFavorite: _c.rightFavorite,
                                      onTapCard: () => openMediaViewer(
                                        context,
                                        item,
                                        heroTag: item.id,
                                        onDelete: () => _stackKey.currentState
                                            ?.trigger(SwipeDecision.delete),
                                        onKeep: () => _stackKey.currentState
                                            ?.trigger(SwipeDecision.keep),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                        AnimatedBuilder(
                          animation: _menuCtrl,
                          builder: (context, child) {
                            if (_menuCtrl.isDismissed && !_menu) {
                              return const SizedBox.shrink();
                            }
                            return IgnorePointer(
                              ignoring: !_menu,
                              child: Stack(
                                fit: StackFit.expand,
                                children: [
                                  FadeTransition(
                                    opacity: _menuFade,
                                    child: GestureDetector(
                                      behavior: HitTestBehavior.opaque,
                                      onTap: close,
                                      child: ColoredBox(
                                        color: c.paper.withValues(alpha: .82),
                                      ),
                                    ),
                                  ),
                                  Align(
                                    alignment: Alignment.topCenter,
                                    child: FadeTransition(
                                      opacity: _menuFade,
                                      child: SlideTransition(
                                        position: _menuSlide,
                                        child: ScaleTransition(
                                          scale: _menuScale,
                                          alignment: Alignment.topLeft,
                                          child: child,
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            );
                          },
                          child: DragDismiss(
                            onDismiss: close,
                            child: TypePanel(controller: _c, close: close),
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
      ),
    );
  }
}
