import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_theme.dart';
import '../../../data/models/media_item.dart';
import '../../../widgets/glass.dart';
import '../../trash/view/trash_bin_page.dart';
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
  final _preloader = ThumbPreloader(ahead: 3, behind: 1);
  final _stackKey = GlobalKey<SwipeCardStackState>();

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
    // 游标变化时预热窗口内的缩略图（±3 张）
    _preloader.warmAround(_c.queueSnapshot, _c.seen);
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
            ),
          ),
        ),
        const SizedBox(height: 16),
        _QuickActions(
          onDelete: () => _stackKey.currentState?.trigger(SwipeDecision.delete),
          onKeep: () => _stackKey.currentState?.trigger(SwipeDecision.keep),
          onFavorite: () => _stackKey.currentState?.trigger(SwipeDecision.favorite),
          onUndo: _c.seen > 0 ? () => _c.undo() : null,
        ),
        const SizedBox(height: 14),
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
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: AppSpace.pageH),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Opacity(
            opacity: onUndo == null ? 0.35 : 1,
            child: GlassIconButton(
              icon: Icons.undo_rounded,
              size: 60,
              iconSize: 22,
              onTap: onUndo,
            ),
          ),
          const SizedBox(width: 16),
          _BigAction(
            icon: Icons.close_rounded,
            size: 72,
            fg: Colors.white,
            bg: [const Color(0xFFFF8497), c.danger],
            glow: c.danger,
            onTap: onDelete,
          ),
          const SizedBox(width: 16),
          GlassIconButton(
            icon: Icons.favorite_border_rounded,
            size: 60,
            iconSize: 22,
            onTap: onFavorite,
          ),
          const SizedBox(width: 16),
          _BigAction(
            icon: Icons.check_rounded,
            size: 72,
            fg: c.accentText,
            bg: [const Color(0xFF78EBBE), c.accentDeep],
            glow: c.accentDeep,
            onTap: onKeep,
          ),
        ],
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