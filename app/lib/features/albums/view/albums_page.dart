import 'package:flutter/material.dart';

import '../../../core/device_profile.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_theme.dart';
import '../../../data/models/media_item.dart';
import '../../../data/repositories/media_repository.dart';
import '../../../widgets/glass.dart';
import '../../../widgets/media_thumb.dart';

/// 相簿 —— 真实相簿列表，可进入某个相簿开始整理
class AlbumsPage extends StatefulWidget {
  const AlbumsPage({super.key, this.onStartOrganize});

  /// 选中某个相簿后回调（由外层跳到整理页）
  final void Function(String albumId, String albumName)? onStartOrganize;

  @override
  State<AlbumsPage> createState() => _AlbumsPageState();
}

class _AlbumsPageState extends State<AlbumsPage> {
  final _repo = MediaRepository();

  List<AlbumItem> _albums = [];
  bool _loading = true;
  String? _error;
  int _tab = 0; // 0=相簿 1=类型 2=时间

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final albums = await _repo.loadAlbums();
      if (!mounted) return;
      setState(() {
        _albums = albums;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _loading = false;
      });
    }
  }

  /// 「类型」页签下的固定分类（走 filter 而非相簿）
  static const _typeEntries = <({String name, String hint, MediaFilter filter})>[
    (name: '照片', hint: '所有静态图片', filter: MediaFilter.photo),
    (name: '视频', hint: '所有视频', filter: MediaFilter.video),
    (name: '截图', hint: '按相簿名识别', filter: MediaFilter.screenshot),
    (name: '自拍', hint: '按相簿名识别', filter: MediaFilter.selfie),
  ];

  @override
  Widget build(BuildContext context) {
    final c = context.c;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 8),
        PageHeader(
          title: '相簿',
          subtitle: _loading ? '正在读取' : '从想整理的那一类开始',
        ),
        const SizedBox(height: 16),
        SizedBox(
          height: 34,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: AppSpace.pageH),
            children: [
              _Chip('相簿', on: _tab == 0, onTap: () => setState(() => _tab = 0)),
              _Chip('类型', on: _tab == 1, onTap: () => setState(() => _tab = 1)),
              _Chip('时间', on: _tab == 2, onTap: () => setState(() => _tab = 2)),
            ],
          ),
        ),
        const SizedBox(height: 18),
        Expanded(child: _buildBody(c)),
      ],
    );
  }

  Widget _buildBody(AppColors c) {
    if (_loading) {
      return const Center(child: CircularProgressIndicator(strokeWidth: 2.5));
    }
    if (_error != null) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.folder_off_outlined, size: 38, color: c.danger),
            const SizedBox(height: 14),
            Text('读取相簿失败', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: c.ink2)),
            const SizedBox(height: 16),
            GestureDetector(
              onTap: _load,
              child: Text('重试', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: c.accentDeep)),
            ),
          ],
        ),
      );
    }

    if (_tab == 1) return _buildTypes();

    if (_albums.isEmpty) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.inbox_outlined, size: 40, color: c.ink3),
            const SizedBox(height: 16),
            Text('没有相簿', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: c.ink2)),
          ],
        ),
      );
    }

    return ListView.separated(
      padding: const EdgeInsets.symmetric(horizontal: AppSpace.pageH),
      itemCount: _albums.length,
      separatorBuilder: (_, __) => const SizedBox(height: 8),
      itemBuilder: (context, i) {
        final a = _albums[i];
        return _AlbumRow(
          album: a,
          onTap: () => widget.onStartOrganize?.call(a.id, a.displayName),
        );
      },
    );
  }

  Widget _buildTypes() {
    return ListView.separated(
      padding: const EdgeInsets.symmetric(horizontal: AppSpace.pageH),
      itemCount: _typeEntries.length,
      separatorBuilder: (_, __) => const SizedBox(height: 8),
      itemBuilder: (context, i) {
        final t = _typeEntries[i];
        return _TypeRow(
          name: t.name,
          hint: t.hint,
          onTap: () => widget.onStartOrganize?.call('', t.name),
        );
      },
    );
  }
}

class _Chip extends StatelessWidget {
  const _Chip(this.label, {required this.on, required this.onTap});
  final String label;
  final bool on;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: GestureDetector(
        onTap: onTap,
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
      ),
    );
  }
}

class _AlbumRow extends StatelessWidget {
  const _AlbumRow({required this.album, required this.onTap});
  final AlbumItem album;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return GestureDetector(
      onTap: onTap,
      child: GlassCard(
        radius: AppRadius.row,
        padding: const EdgeInsets.all(10),
        child: Row(
          children: [
            Container(
              width: 52,
              height: 52,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(13),
                color: c.ink.withValues(alpha: 0.06),
              ),
              clipBehavior: Clip.antiAlias,
              child: album.cover != null
                  ? MediaThumb(item: album.cover!, size: DeviceProfile.thumbRow)
                  : Icon(Icons.photo_outlined, size: 22, color: c.ink3),
            ),
            const SizedBox(width: 13),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    album.displayName,
                    style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700, color: c.ink),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 3),
                  Text(
                    album.lastModified != null
                        ? '最近一张 · ${_ago(album.lastModified!)}'
                        : '空相簿',
                    style: TextStyle(fontSize: 11.5, color: c.ink3),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: Text(
                _fmt(album.count),
                style: AppText.num(
                  TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: c.ink2),
                ),
              ),
            ),
            Icon(Icons.chevron_right_rounded, size: 18, color: c.ink3),
          ],
        ),
      ),
    );
  }

  String _ago(DateTime t) {
    final d = DateTime.now().difference(t);
    if (d.inDays == 0) return '今天';
    if (d.inDays == 1) return '昨天';
    if (d.inDays < 7) return '${d.inDays} 天前';
    if (d.inDays < 30) return '${d.inDays ~/ 7} 周前';
    return '${d.inDays ~/ 30} 个月前';
  }

  String _fmt(int n) => n.toString().replaceAllMapped(
        RegExp(r'(\d)(?=(\d{3})+$)'),
        (m) => '${m[1]},',
      );
}

class _TypeRow extends StatelessWidget {
  const _TypeRow({required this.name, required this.hint, required this.onTap});
  final String name;
  final String hint;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return GestureDetector(
      onTap: onTap,
      child: GlassCard(
        radius: AppRadius.row,
        padding: const EdgeInsets.symmetric(horizontal: 17, vertical: 16),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(name, style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700, color: c.ink)),
                  const SizedBox(height: 3),
                  Text(hint, style: TextStyle(fontSize: 11.5, color: c.ink3)),
                ],
              ),
            ),
            Icon(Icons.chevron_right_rounded, size: 18, color: c.ink3),
          ],
        ),
      ),
    );
  }
}
