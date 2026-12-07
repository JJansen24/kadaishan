import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/device_profile.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_theme.dart';
import '../../../data/models/media_item.dart';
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
  });

  /// 限定只整理某个相簿；为 null 表示「所有照片」
  final String? albumId;
  final String? albumName;

  @override
  State<OrganizePage> createState() => _OrganizePageState();
}

class _OrganizePageState extends State<OrganizePage> {
  late final OrganizeController _c;
  final _preloader = ThumbPreloader(ahead: DeviceProfile.preloadAhead, behind: 1);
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
    _c = OrganizeController(albumId: widget.albumId, albumName: widget.albumName);
    _c.addListener(_onChanged);
    _c.init();
  }

  void _onChanged() {
    if (!mounted) return;
    setState(() {});
    // 游标变化时预热窗口内的缩略图；尺寸必须与前台卡片一致，
    // 否则预热出来的图在缓存里是另一档，等于白做。
    _preloader.warmAround(
      _c.queueSnapshot,
      _c.seen,
      size: DeviceProfile.cardThumb(_screenW),
    );
  }

  @override
  void dispose() {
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
      OrganizeStage.empty => EmptyStateView(
          onRefresh: () => _c.nextRound(),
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
    _c.nextRound();
  }

  Widget _buildSwiping(BuildContext context) {
    final c = context.c;
    final resume = _c.resumable;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 14),
        if (resume != null) ...[
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: AppSpace.pageH),
            child: ResumeBanner(
              progress: resume,
              onResume: () => _c.resume(),
              onDismiss: () => _c.discardResume(),
            ),
          ),
          const SizedBox(height: 14),
        ],
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppSpace.pageH),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      widget.albumName ?? (_c.currentItem?.monthLabel ?? '整理'),
                      style: AppText.h1Small(c),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 6),
                    Text(
                      widget.albumName != null
                          ? '${_c.sort.label} · ${_c.currentItem?.monthLabel ?? ''}'
                          : _c.sort.label,
                      style: AppText.sub(c),
                    ),
                  ],
                ),
              ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                mainAxisSize: MainAxisSize.min,
                children: [
                  RichText(
                    text: TextSpan(
                      style: AppText.num(
                        TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: c.ink),
                      ),
                      children: [
                        TextSpan(text: '${_c.seen}'),
                        TextSpan(
                          text: ' / ${_c.total}',
                          style: TextStyle(color: c.ink3, fontWeight: FontWeight.w500),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '已删 ${_c.deletedThisRound} · 收藏 ${_c.favThisRound}',
                    style: TextStyle(fontSize: 11, color: c.ink3),
                  ),
                ],
              ),
              const SizedBox(width: 46), // 给右上角设置按钮让位
            ],
          ),
        ),
        const SizedBox(height: 20),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: AppSpace.pageH),
            child: SwipeCardStack(
              key: _stackKey,
              current: _c.currentItem,
              next1: _c.nextItem1,
              next2: _c.nextItem2,
              onDecision: _decide,
              onTapCard: () {
                final item = _c.currentItem;
                if (item == null) return;
                openMediaViewer(
                  context,
                  item,
                  heroTag: item.id,
                  onDelete: () => _stackKey.currentState?.trigger(SwipeDecision.delete),
                  onKeep: () => _stackKey.currentState?.trigger(SwipeDecision.keep),
                );
              },
            ),
          ),
        ),
        const SizedBox(height: 14),
        _QuickActions(
          onDelete: () => _stackKey.currentState?.trigger(SwipeDecision.delete),
          onKeep: () => _stackKey.currentState?.trigger(SwipeDecision.keep),
          onFavorite: () => _stackKey.currentState?.trigger(SwipeDecision.favorite),
          onUndo: _c.seen > 0 ? () => _c.undo() : null,
        ),
        // tabbar 是浮在内容之上的（距底 22 + 高 72），
        // 这里必须让出完整高度，否则大按钮会被压到 tabbar 底下。
        const SizedBox(height: AppSpace.tabbarGap),
      ],
    );
  }
}

class _QuickActions extends StatelessWidget {
  const _QuickActions({
    required this.onDelete,
    required this.onKeep,
    required this.onFavorite,
    required this.onUndo,
  });

  final VoidCallback onDelete;
  final VoidCallback onKeep;
  final VoidCallback onFavorite;
  final VoidCallback? onUndo;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    // ⚠️ 必须自适应：四个按钮的理想总宽是
    // 60+16+72+16+60+16+72 = 312，而 720p 窄屏扣掉左右内边距只剩 308，
    // 固定尺寸会直接溢出（表现为右侧出现黄黑警示条 + 按钮被 tabbar 压住）。
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: AppSpace.pageH),
      child: LayoutBuilder(
        builder: (context, constraints) {
          const idealBig = 72.0;
          const idealSmall = 60.0;
          const idealGap = 16.0;
          const gapCount = 3;
          final idealTotal = idealBig * 2 + idealSmall * 2 + idealGap * gapCount;
          // 留 2px 余量：等比缩放后各元素累加的浮点误差会刚好等于 maxWidth，
          // 而 RenderFlex 判定是 > maxWidth，于是仍报 overflowed by 4.0 pixels。
          final avail = constraints.maxWidth - 2;
          final scale = idealTotal > avail ? (avail / idealTotal) : 1.0;

          final big = (idealBig * scale).floorToDouble();
          final small = (idealSmall * scale).floorToDouble();
          // 间距吃掉剩余空间，避免按钮尺寸取整后再次累积超界
          final gap = ((avail - big * 2 - small * 2) / gapCount).clamp(4.0, idealGap);

          return Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Opacity(
                opacity: onUndo == null ? 0.35 : 1,
                child: GlassIconButton(
                  icon: Icons.undo_rounded,
                  size: small,
                  iconSize: 22 * scale,
                  onTap: onUndo,
                ),
              ),
              SizedBox(width: gap),
              _BigAction(
                icon: Icons.close_rounded,
                size: big,
                fg: Colors.white,
                bg: [const Color(0xFFFF8497), c.danger],
                glow: c.danger,
                onTap: onDelete,
              ),
              SizedBox(width: gap),
              GlassIconButton(
                icon: Icons.favorite_border_rounded,
                size: small,
                iconSize: 22 * scale,
                onTap: onFavorite,
              ),
              SizedBox(width: gap),
              _BigAction(
                icon: Icons.check_rounded,
                size: big,
                fg: c.accentText,
                bg: [const Color(0xFF78EBBE), c.accentDeep],
                glow: c.accentDeep,
                onTap: onKeep,
              ),
            ],
          );
        },
      ),
    );
  }
}

class _BigAction extends StatelessWidget {
  const _BigAction({
    required this.icon,
    required this.size,
    required this.fg,
    required this.bg,
    required this.glow,
    required this.onTap,
  });

  final IconData icon;
  final double size;
  final Color fg;
  final List<Color> bg;
  final Color glow;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          gradient: LinearGradient(
            begin: const Alignment(-0.4, -1),
            end: const Alignment(0.4, 1),
            colors: bg,
          ),
          boxShadow: [
            BoxShadow(color: glow.withValues(alpha: 0.55), blurRadius: 30, offset: const Offset(0, 14)),
          ],
        ),
        child: Icon(icon, size: size * 0.36, color: fg),
      ),
    );
  }
}