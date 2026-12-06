import 'package:flutter/material.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_theme.dart';
import '../../../widgets/glass.dart';

/// 相簿 —— 分类入口
class AlbumsPage extends StatelessWidget {
  const AlbumsPage({super.key});

  static const _albums = <(String, String, String)>[
    ('相机胶卷', '最近一张 · 3 天前', '8,204'),
    ('截图', '最近一张 · 昨天', '1,876'),
    ('视频', '共 24.6 GB', '312'),
    ('下载', '最近一张 · 1 周前', '640'),
    ('微信', '最近一张 · 5 天前', '1,451'),
    ('自拍', '最近一张 · 2 周前', '203'),
    ('他人共享', '最近一张 · 3 周前', '96'),
  ];

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 8),
        const PageHeader(title: '相簿', subtitle: '从想整理的那一类开始'),
        const SizedBox(height: 16),
        SizedBox(
          height: 34,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: AppSpace.pageH),
            children: const [
              _Chip('相簿', on: true),
              _Chip('类型'),
              _Chip('时间'),
            ],
          ),
        ),
        const SizedBox(height: 18),
        Expanded(
          child: ListView.separated(
            padding: const EdgeInsets.symmetric(horizontal: AppSpace.pageH),
            itemCount: _albums.length,
            separatorBuilder: (_, __) => const SizedBox(height: 8),
            itemBuilder: (context, i) {
              final a = _albums[i];
              return _AlbumRow(name: a.$1, meta: a.$2, count: a.$3, tone: i);
            },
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

class _AlbumRow extends StatelessWidget {
  const _AlbumRow({required this.name, required this.meta, required this.count, required this.tone});
  final String name;
  final String meta;
  final String count;
  final int tone;

  static const _grads = [
    [Color(0xFFF6C48C), Color(0xFFD98A63), Color(0xFF7B5470)],
    [Color(0xFFAECBEE), Color(0xFF5D73B8), Color(0xFF262C52)],
    [Color(0xFFEFDFC8), Color(0xFFBF9F82), Color(0xFF4E3B30)],
  ];

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final g = _grads[tone % _grads.length];
    return GlassCard(
      radius: AppRadius.row,
      padding: const EdgeInsets.all(10),
      child: Row(
        children: [
          Container(
            width: 52,
            height: 52,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(13),
              gradient: LinearGradient(begin: const Alignment(-0.4, -1), end: const Alignment(0.3, 1), colors: g),
            ),
          ),
          const SizedBox(width: 13),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(name, style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700, color: c.ink)),
                const SizedBox(height: 3),
                Text(meta, style: TextStyle(fontSize: 11.5, color: c.ink3)),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: Text(
              count,
              style: AppText.num(TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: c.ink2)),
            ),
          ),
        ],
      ),
    );
  }
}
