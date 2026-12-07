import 'package:flutter/material.dart';

import '../../../core/device_profile.dart';
import '../../viewer/media_viewer_page.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_theme.dart';
import '../../../data/models/media_item.dart';
import '../../../data/repositories/similar_repository.dart';
import '../../../data/repositories/trash_bin.dart';
import '../../../widgets/glass.dart';
import '../../../widgets/media_thumb.dart';

/// 相似照片 —— 分组对比，勾选后批量清理
class SimilarPage extends StatefulWidget {
  const SimilarPage({super.key, this.visible = false});

  /// 仅在用户切到「相似」Tab 时再扫描，避免后台占满 CPU。
  final bool visible;

  @override
  State<SimilarPage> createState() => _SimilarPageState();
}

class _SimilarPageState extends State<SimilarPage> {
  late final SimilarRepository _repo;
  late final TrashBin _trash;

  final List<SimilarGroupView> _groups = [];
  bool _scanning = false;
  bool _scanned = false;
  String? _error;
  String _stage = '';
  double _progress = 0;

  @override
  void initState() {
    super.initState();
    _repo = SimilarRepository();
    _trash = TrashBin();
    _repo.progress.addListener(_onProgress);
    _repo.stageLabel.addListener(_onProgress);
    if (widget.visible) _bootstrap();
  }

  @override
  void didUpdateWidget(SimilarPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.visible && !oldWidget.visible) _bootstrap();
  }

  void _onProgress() {
    if (mounted) {
      setState(() {
        _progress = _repo.progress.value;
        _stage = _repo.stageLabel.value;
      });
    }
  }

  Future<void> _bootstrap() async {
    if (_scanning || _scanned) return;
    await _trash.load();
    await _scan();
  }

  Future<void> _scan() async {
    setState(() {
      _scanning = true;
      _error = null;
      _groups.clear();
    });
    try {
      final limit = DeviceProfile.lowEnd ? 600 : 2000;
      final groups = await _repo.scan(scanLimit: limit, threshold: 10);
      if (!mounted) return;
      setState(() {
        _groups
          ..clear()
          ..addAll(groups);
        _scanning = false;
        _scanned = true;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _scanning = false;
        _scanned = true;
      });
    }
  }

  int get _totalDeletable =>
      _groups.where((g) => !g.ignored).fold(0, (s, g) => s + g.selectedIds.length);

  double get _totalMb =>
      _groups.where((g) => !g.ignored).fold(0.0, (s, g) => s + g.releasableMb);

  Future<void> _deleteSelected() async {
    final ids = <String>[];
    for (final g in _groups) {
      if (!g.ignored) ids.addAll(g.selectedIds);
    }
    if (ids.isEmpty) return;

    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => _ConfirmDialog(count: ids.length, mb: _totalMb),
    );
    if (ok != true) return;

    for (final id in ids) {
      await _trash.add(id, sizeBytes: 3 * 1024 * 1024);
    }
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('已加入待删箱 ${ids.length} 张'),
        behavior: SnackBarBehavior.floating,
      ),
    );
    setState(() {
      _groups.removeWhere((g) => !g.ignored && g.selectedIds.length == g.count - 1);
    });
  }

  @override
  void dispose() {
    _repo.progress.removeListener(_onProgress);
    _repo.stageLabel.removeListener(_onProgress);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.c;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 8),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppSpace.pageH),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text('相似照片', style: AppText.h1Small(c)),
                    const SizedBox(height: 6),
                    Text(
                      _scanned && !_scanning
                          ? '${_groups.length} 组 · $_totalDeletable 张可清理 · ${_totalMb.toStringAsFixed(1)} MB'
                          : '正在扫描相似照片',
                      style: AppText.sub(c),
                    ),
                  ],
                ),
              ),
              GlassIconButton(
                icon: _scanning ? Icons.close_rounded : Icons.refresh_rounded,
                onTap: _scanning
                    ? () {
                        _repo.cancel();
                        setState(() => _scanning = false);
                      }
                    : _scan,
              ),
              const SizedBox(width: 44),
            ],
          ),
        ),
        const SizedBox(height: 16),
        Expanded(child: _buildBody(context)),
        if (!_scanning && _groups.isNotEmpty) _buildFooter(context),
      ],
    );
  }

  Widget _buildBody(BuildContext context) {
    final c = context.c;

    if (_scanning) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppSpace.pageH),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              SizedBox(
                width: 64,
                height: 64,
                child: CircularProgressIndicator(
                  value: _progress == 0 ? null : _progress,
                  strokeWidth: 5,
                  color: c.accentDeep,
                  backgroundColor: c.ink.withValues(alpha: 0.07),
                ),
              ),
              const SizedBox(height: 22),
              Text(
                _stage,
                style: TextStyle(fontSize: 13, color: c.ink2),
              ),
              const SizedBox(height: 10),
              Text(
                '首次扫描需要给每张照片算指纹，请稍候',
                style: TextStyle(fontSize: 11.5, color: c.ink3),
                textAlign: TextAlign.center,
              ),
            ],
          ),
        ),
      );
    }

    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppSpace.pageH),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(Icons.error_outline_rounded, size: 40, color: c.danger),
              const SizedBox(height: 16),
              Text('扫描失败', style: AppText.h1Small(c).copyWith(fontSize: 20)),
              const SizedBox(height: 10),
              Text(
                _error!,
                style: TextStyle(fontSize: 11.5, color: c.ink3),
                textAlign: TextAlign.center,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
              ),
              const SizedBox(height: 22),
              GestureDetector(
                onTap: _scan,
                child: Text('重试', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: c.accentDeep)),
              ),
            ],
          ),
        ),
      );
    }

    if (_groups.isEmpty) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              width: 84,
              height: 84,
              decoration: BoxDecoration(
                color: c.accent.withValues(alpha: 0.10),
                shape: BoxShape.circle,
              ),
              child: Icon(Icons.auto_awesome_rounded, size: 36, color: c.accentDeep),
            ),
            const SizedBox(height: 24),
            Text('没有找到相似照片', style: AppText.h1Small(c).copyWith(fontSize: 22)),
            const SizedBox(height: 10),
            Text(
              '已扫描最近的 2000 张\n相册很干净',
              style: AppText.sub(c),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      );
    }

    return ListView.separated(
      padding: const EdgeInsets.symmetric(horizontal: AppSpace.pageH),
      itemCount: _groups.length,
      separatorBuilder: (_, __) => const SizedBox(height: 14),
      itemBuilder: (context, i) {
        final g = _groups[i];
        return _GroupCard(
          group: g,
          onToggle: (id) {
            setState(() {
              if (!g.selectedIds.remove(id)) g.selectedIds.add(id);
            });
          },
          onIgnore: () => setState(() => g.ignored = !g.ignored),
        );
      },
    );
  }

  Widget _buildFooter(BuildContext context) {
    final c = context.c;
    return Padding(
      padding: const EdgeInsets.fromLTRB(AppSpace.pageH, 12, AppSpace.pageH, 18),
      child: GestureDetector(
        onTap: _totalDeletable == 0 ? null : _deleteSelected,
        child: Container(
          height: 56,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            gradient: _totalDeletable == 0
                ? null
                : LinearGradient(
                    begin: const Alignment(-0.4, -1),
                    end: const Alignment(0.4, 1),
                    colors: [const Color(0xFFFF8497), c.danger],
                  ),
            color: _totalDeletable == 0 ? c.ink.withValues(alpha: 0.06) : null,
            boxShadow: _totalDeletable == 0
                ? null
                : [
                    BoxShadow(
                      color: c.danger.withValues(alpha: 0.45),
                      blurRadius: 26,
                      offset: const Offset(0, 12),
                    ),
                  ],
          ),
          child: Center(
            child: Text(
              _totalDeletable == 0
                  ? '已全部保留'
                  : '清理 $_totalDeletable 张 · ${_totalMb.toStringAsFixed(1)} MB',
              style: TextStyle(
                fontSize: 15.5,
                fontWeight: FontWeight.w800,
                color: _totalDeletable == 0 ? c.ink3 : Colors.white,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _GroupCard extends StatelessWidget {
  const _GroupCard({
    required this.group,
    required this.onToggle,
    required this.onIgnore,
  });

  final SimilarGroupView group;
  final ValueChanged<String> onToggle;
  final VoidCallback onIgnore;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final ignored = group.ignored;

    return Opacity(
      opacity: ignored ? 0.45 : 1,
      child: GlassCard(
        radius: AppRadius.group,
        padding: const EdgeInsets.all(16),
        child: Column(
          children: [
            Row(
              children: [
                Text(
                  '${group.count} 张相似',
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: c.ink),
                ),
                const Spacer(),
                Text(
                  '可释放 ${group.releasableMb.toStringAsFixed(1)} MB',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: c.accentDeep),
                ),
              ],
            ),
            const SizedBox(height: 12),
            SizedBox(
              height: _SimilarThumb.height,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                clipBehavior: Clip.none,
                itemCount: group.items.length,
                separatorBuilder: (_, __) => const SizedBox(width: 8),
                itemBuilder: (context, i) => _Thumb(
                  item: group.items[i],
                  best: i == group.bestIndex,
                  selected: group.selectedIds.contains(group.items[i].id),
                  onTap: i == group.bestIndex
                      ? null
                      : () => onToggle(group.items[i].id),
                ),
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: _Action(
                    label: ignored ? '恢复此项' : '忽略此项',
                    onTap: onIgnore,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _Action(
                    label: '删除选中 ${group.selectedIds.length} 张',
                    danger: true,
                    onTap: group.selectedIds.isEmpty ? null : () => onToggle(group.selectedIds.first),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _SimilarThumb {
  static const width = 80.0;
  static const height = 106.0;
}

class _Thumb extends StatelessWidget {
  const _Thumb({
    required this.item,
    required this.best,
    required this.selected,
    required this.onTap,
  });

  final MediaItem item;
  final bool best;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final borderColor = best ? c.accent : (selected ? c.danger : Colors.transparent);

    return GestureDetector(
      onTap: onTap,
      // 点按=选中/取消，长按=看大图，两者不冲突
      onLongPress: () => openMediaViewer(context, item, heroTag: 'similar-${item.id}'),
      child: SizedBox(
        width: _SimilarThumb.width,
        height: _SimilarThumb.height,
        child: Stack(
          children: [
            Positioned.fill(
              child: Container(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: borderColor, width: 2.5),
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(11),
                  child: MediaThumb(
                    item: item,
                    size: DeviceProfile.thumbSmall,
                    fit: BoxFit.cover,
                  ),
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
                color: best ? Colors.white : (selected ? c.danger : Colors.black26),
                border: best ? Border.all(color: c.accent, width: 2) : null,
              ),
              child: Icon(
                best ? Icons.circle_outlined : (selected ? Icons.check_rounded : Icons.remove_rounded),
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

class _Action extends StatelessWidget {
  const _Action({required this.label, this.danger = false, required this.onTap});
  final String label;
  final bool danger;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final disabled = onTap == null;
    return GestureDetector(
      onTap: onTap,
      child: Opacity(
        opacity: disabled ? 0.45 : 1,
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
      ),
    );
  }
}

class _ConfirmDialog extends StatelessWidget {
  const _ConfirmDialog({required this.count, required this.mb});
  final int count;
  final double mb;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return Dialog(
      backgroundColor: Colors.transparent,
      child: Container(
        padding: const EdgeInsets.all(24),
        decoration: BoxDecoration(
          color: c.paper,
          borderRadius: BorderRadius.circular(26),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.auto_awesome_rounded, size: 38, color: c.accentDeep),
            const SizedBox(height: 16),
            Text('清理 $count 张相似照片？', style: AppText.h1Small(c).copyWith(fontSize: 19)),
            const SizedBox(height: 10),
            Text(
              '约可释放 ${mb.toStringAsFixed(1)} MB\n它们会先进入待删箱，7 天内可还原',
              style: AppText.sub(c),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 22),
            Row(
              children: [
                Expanded(
                  child: GestureDetector(
                    onTap: () => Navigator.pop(context, false),
                    child: Container(
                      height: 48,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(15),
                        color: c.glass2,
                        border: Border.all(color: c.glassLine),
                      ),
                      child: Center(
                        child: Text('取消', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: c.ink2)),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: GestureDetector(
                    onTap: () => Navigator.pop(context, true),
                    child: Container(
                      height: 48,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(15),
                        gradient: LinearGradient(
                          colors: [const Color(0xFFFF8497), c.danger],
                        ),
                      ),
                      child: const Center(
                        child: Text('清理', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: Colors.white)),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}