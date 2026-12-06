import 'package:flutter/material.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_theme.dart';
import '../../../widgets/glass.dart';
import '../widgets/swipe_card_stack.dart';

/// 整理页 —— 卡片滑流（核心）
class OrganizePage extends StatefulWidget {
  const OrganizePage({super.key});

  @override
  State<OrganizePage> createState() => _OrganizePageState();
}

class _OrganizePageState extends State<OrganizePage> {
  int _index = 23;
  int _deleted = 6;
  int _fav = 3;
  final _total = 300;

  void _onDecision(SwipeDecision d) {
    setState(() {
      _index = (_index + 1).clamp(0, _total);
      if (d == SwipeDecision.delete) _deleted++;
      if (d == SwipeDecision.favorite) _fav++;
    });
  }

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 8),
        PageHeader(
          title: '整理',
          subtitle: '2024 年 5 月 · 随机顺序',
          trailing: Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            mainAxisSize: MainAxisSize.min,
            children: [
              RichText(
                text: TextSpan(
                  style: AppText.num(AppText.h1Small(c).copyWith(fontSize: 13, fontWeight: FontWeight.w800)),
                  children: [
                    TextSpan(text: '$_index'),
                    TextSpan(
                      text: ' / $_total',
                      style: TextStyle(color: c.ink3, fontWeight: FontWeight.w500),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 4),
              Text(
                '已删 $_deleted · 收藏 $_fav',
                style: TextStyle(fontSize: 11, color: c.ink3),
              ),
              const SizedBox(height: 44), // 给右上角设置按钮让位
            ],
          ),
        ),
        const SizedBox(height: 24),
        Expanded(child: SwipeCardStack(onDecision: _onDecision)),
        const SizedBox(height: 18),
        _QuickActions(onDecision: _onDecision),
        const SizedBox(height: 12),
      ],
    );
  }
}

class _QuickActions extends StatelessWidget {
  const _QuickActions({required this.onDecision});
  final ValueChanged<SwipeDecision> onDecision;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: AppSpace.pageH),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          GlassIconButton(icon: Icons.undo_rounded, size: 60, iconSize: 22),
          const SizedBox(width: 18),
          _BigAction(
            icon: Icons.close_rounded,
            size: 72,
            fg: Colors.white,
            bg: [const Color(0xFFFF8497), c.danger],
            glow: c.danger,
            onTap: () => onDecision(SwipeDecision.delete),
          ),
          const SizedBox(width: 18),
          GlassIconButton(
            icon: Icons.favorite_border_rounded,
            size: 60,
            iconSize: 22,
            onTap: () => onDecision(SwipeDecision.favorite),
          ),
          const SizedBox(width: 18),
          _BigAction(
            icon: Icons.check_rounded,
            size: 72,
            fg: c.accentText,
            bg: [const Color(0xFF78EBBE), c.accentDeep],
            glow: c.accentDeep,
            onTap: () => onDecision(SwipeDecision.keep),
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
