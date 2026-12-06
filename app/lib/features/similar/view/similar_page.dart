import 'package:flutter/material.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_theme.dart';
import '../../../widgets/glass.dart';

/// 相似照片 —— 分组对比
class SimilarPage extends StatelessWidget {
  const SimilarPage({super.key});

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 8),
        const PageHeader(
          title: '相似照片',
          subtitle: '2014/10 – 2026/12 · 67 组 · 84 张可清理',
          small: true,
        ),
        const SizedBox(height: 16),
        // 年份芯片
        SizedBox(
          height: 34,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: AppSpace.pageH),
            children: const [
              _Chip('最近', on: true),
              _Chip('2026'),
              _Chip('2025'),
              _Chip('2024'),
              _Chip('2023'),
            ],
          ),
        ),
        const SizedBox(height: 18),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.symmetric(horizontal: AppSpace.pageH),
            children: const [
              _SimilarGroup(
                count: 3,
                size: '18.2 MB',
                deleteCount: 2,
              ),
              SizedBox(height: 16),
              _SimilarGroup(
                count: 2,
                size: '13.4 MB',
                deleteCount: 1,
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
      ],
    );
  }
}

class _Chip extends StatelessWidget {
  const _Chip(this.label, {this.on = false});
  final String label;
  final bool on;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: GlassCard(
        radius: AppRadius.chip,
        tint: on ? c.accent : null,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 15),
          child: Center(
            child: Text(
              label,
              style: TextStyle(
                fontSize: 13,
                fontWeight: on ? FontWeight.w700 : FontWeight.w600,
                color: on ? c.accentText : c.ink2,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SimilarGroup extends StatelessWidget {
  const _SimilarGroup({
    required this.count,
    required this.size,
    required this.deleteCount,
  });

  final int count;
  final String size;
  final int deleteCount;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return GlassCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        children: [
          Row(
            children: [
              Text('$count 张相似', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: c.ink)),
              const Spacer(),
              Text('可释放 $size', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: c.accentDeep)),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: List.generate(count, (i) {
              final best = i == 0;
              return Expanded(
                child: Padding(
                  padding: EdgeInsets.only(right: i == count - 1 ? 0 : 8),
                  child: AspectRatio(
                    aspectRatio: 1,
                    child: _Thumb(best: best),
                  ),
                ),
              );
            }),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(child: _GroupAction(label: '忽略此项', onTap: () {})),
              const SizedBox(width: 8),
              Expanded(
                child: _GroupAction(
                  label: '删除选中 $deleteCount 张',
                  danger: true,
                  onTap: () {},
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _Thumb extends StatelessWidget {
  const _Thumb({required this.best});
  final bool best;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: best ? c.accent : c.danger, width: 2.5),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(10),
        child: Stack(
          fit: StackFit.expand,
          children: [
            const DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment(-0.4, -1),
                  end: Alignment(0.3, 1),
                  colors: [Color(0xFFF6C48C), Color(0xFFD98A63), Color(0xFF7B5470)],
                ),
              ),
            ),
            if (best)
              Positioned(
                left: 0,
                top: 0,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(
                    color: c.accent,
                    borderRadius: const BorderRadius.only(bottomRight: Radius.circular(10)),
                  ),
                  child: Text(
                    '★ 最优',
                    style: TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: c.accentText),
                  ),
                ),
              ),
            Positioned(
              right: 6,
              bottom: 6,
              child: Container(
                width: 22,
                height: 22,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: best ? Colors.white : c.danger,
                  border: best ? Border.all(color: c.accent, width: 2) : null,
                ),
                child: Icon(
                  best ? Icons.circle_outlined : Icons.check_rounded,
                  size: best ? 12 : 14,
                  color: best ? c.accentDeep : Colors.white,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _GroupAction extends StatelessWidget {
  const _GroupAction({required this.label, this.danger = false, required this.onTap});
  final String label;
  final bool danger;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return GestureDetector(
      onTap: onTap,
      child: Container(
        height: 40,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(14),
          color: danger ? c.danger.withValues(alpha: 0.08) : c.glass2,
          border: Border.all(
            color: danger ? c.danger.withValues(alpha: 0.30) : c.glassLine,
          ),
        ),
        child: Center(
          child: Text(
            label,
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w700,
              color: danger ? c.danger : c.ink2,
            ),
          ),
        ),
      ),
    );
  }
}