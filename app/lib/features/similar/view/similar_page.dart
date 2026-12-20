import 'package:material_ui/material_ui.dart';

import '../../../core/device_profile.dart';
import '../../viewer/media_viewer_page.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_theme.dart';
import '../../../data/models/media_item.dart';
import '../../../data/repositories/similar_repository.dart';
import '../../../data/repositories/trash_bin.dart';
import '../../../widgets/glass.dart';
import '../../../widgets/media_thumb.dart';

import 'package:shared_preferences/shared_preferences.dart';

import '../../../data/services/media_permission_service.dart';

/// 相似照片 —— 分组对比，勾选后批量清理
class SimilarPage extends StatefulWidget {
  const SimilarPage({
    super.key,
    this.visible = false,
    this.trash,
    this.onTrashChanged,
  });

  /// 初次打开时启动，离开标签后继续保存索引。
  final bool visible;
  final TrashBin? trash;
  final VoidCallback? onTrashChanged;

  @override
  State<SimilarPage> createState() => _SimilarPageState();
}

class _SimilarPageState extends State<SimilarPage> with WidgetsBindingObserver {
  late final SimilarRepository _repo;
  late final TrashBin _trash;

  final List<SimilarGroupView> _groups = [];
  bool _scanning = false;
  bool _scanned = false;
  String? _error;
  int _run = 0;
  int _lastRevision = 0;
  bool _paused = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _repo = SimilarRepository();
    _trash = widget.trash ?? TrashBin();
    _scan();
  }

  @override
  void didUpdateWidget(SimilarPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.visible &&
        !_paused &&
        !oldWidget.visible &&
        (!_scanned || _lastRevision != _trash.revision)) {
      _scan();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused && _scanning) _repo.checkpoint();
  }

  void _cancel() {
    _run++;
    _repo.cancel();
    SharedPreferences.getInstance().then((p) => p.remove('similar_pending'));
    setState(() {
      _scanning = false;
      _paused = true;
    });
  }

  Future<void> _scan() async {
    if (_scanning) return;
    final run = ++_run;
    setState(() {
      _scanning = true;
      _scanned = _paused = false;
      _error = null;
    });
    try {
      if (!widget.visible &&
          !(await const MediaPermissionService().current()).canRead) {
        if (mounted && run == _run) setState(() => _scanning = false);
        return;
      }
      final prefs = await SharedPreferences.getInstance();
      if (!mounted || run != _run) return;
      await prefs.setBool('similar_pending', true);
      if (!_trash.isLoaded) await _trash.load();
      if (!mounted || run != _run) return;
      final limit = DeviceProfile.lowEnd ? 600 : 2000;
      final groups = await _repo.scan(
        scanLimit: limit,
        exclude: _trash.contains,
        onSnapshot: (groups) {
          if (!mounted || run != _run || groups.length < _groups.length) return;
          void update() {
            _groups
              ..clear()
              ..addAll(groups);
          }

          if (widget.visible) {
            setState(update);
          } else {
            update();
          }
        },
      );
      if (!mounted || run != _run) return;
      await prefs.remove('similar_pending');
      if (!mounted || run != _run) return;
      setState(() {
        _lastRevision = _trash.revision;
        _groups
          ..clear()
          ..addAll(groups);
        _scanning = false;
        _scanned = true;
      });
    } catch (e) {
      if (!mounted || run != _run) return;
      setState(() {
        _error = e.toString();
        _scanning = false;
        _scanned = true;
      });
    }
  }

  int get _totalDeletable => _groups
      .where((g) => !g.ignored)
      .fold(0, (s, g) => s + g.selectedIds.length);

  double get _totalMb => _totalDeletable * 3.0;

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
    if (!mounted || ok != true) return;

    final now = DateTime.now();
    await _trash.addAll(
      ids.map(
        (id) => PendingDelete(id: id, addedAt: now, sizeBytes: 3 * 1024 * 1024),
      ),
    );
    _lastRevision = _trash.revision;
    widget.onTrashChanged?.call();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('已加入待删箱 ${ids.length} 张'),
        behavior: SnackBarBehavior.floating,
      ),
    );
    setState(() {
      for (final group in _groups.where((g) => !g.ignored)) {
        group.items.removeWhere((item) => group.selectedIds.contains(item.id));
        group.selectedIds.clear();
      }
      _groups.removeWhere((group) => group.items.length < 2);
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _repo.dispose();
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
                      _scanning
                          ? (_groups.isEmpty
                                ? '正在后台比对'
                                : '已发现 ${_groups.length} 组 · 正在更新')
                          : _paused
                          ? '扫描已暂停'
                          : _error != null
                          ? '未完成扫描'
                          : '${_groups.length} 组 · 已比对 ${_repo.indexed} 张 · 复用 ${_repo.reused} 张',
                      style: AppText.sub(c),
                    ),
                  ],
                ),
              ),
              GlassIconButton(
                tooltip: _scanning ? '暂停扫描' : '重新扫描',
                icon: _scanning ? Icons.pause_rounded : Icons.refresh_rounded,
                onTap: _scanning ? _cancel : _scan,
              ),
              const SizedBox(width: 44),
            ],
          ),
        ),
        const SizedBox(height: 16),
        Expanded(child: _buildBody(context)),
        if (_scanned && _error == null && _groups.isNotEmpty)
          _buildFooter(context),
      ],
    );
  }

  Widget _buildBody(BuildContext context) {
    final c = context.c;

    if (_scanning && _groups.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.photo_library_outlined, size: 44, color: c.accentDeep),
            const SizedBox(height: 14),
            Text('正在寻找相似照片', style: AppText.h1Small(c).copyWith(fontSize: 19)),
            const SizedBox(height: 8),
            Text('切到其他页面也会继续比对', style: AppText.sub(c)),
          ],
        ),
      );
    }
    if (_paused) {
      return Center(
        child: FilledButton.icon(
          onPressed: _scan,
          icon: const Icon(Icons.play_arrow_rounded),
          label: const Text('继续扫描'),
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
                child: Text(
                  '重试',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: c.accentDeep,
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }

    if (_repo.indexed == 0 && _repo.skipped > 0) {
      return Center(
        child: TextButton.icon(
          onPressed: _scan,
          icon: const Icon(Icons.refresh_rounded),
          label: const Text('照片读取失败，点击重试'),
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
              child: Icon(
                Icons.auto_awesome_rounded,
                size: 36,
                color: c.accentDeep,
              ),
            ),
            const SizedBox(height: 24),
            Text('没有找到相似照片', style: AppText.h1Small(c).copyWith(fontSize: 22)),
            const SizedBox(height: 10),
            Text(
              _repo.skipped > 0
                  ? '有 ${_repo.skipped} 张读取失败，可稍后重试'
                  : '已比对 ${_repo.indexed} 张照片',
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
      separatorBuilder: (_, _) => const SizedBox(height: 14),
      itemBuilder: (context, i) {
        final g = _groups[i];
        return _GroupCard(
          group: g,
          preview: _scanning,
          onToggle: (id) {
            setState(() {
              if (!g.selectedIds.remove(id)) g.selectedIds.add(id);
            });
          },
          onToggleOthers: () => setState(() {
            if (g.selectedIds.isEmpty) {
              g.selectedIds.addAll(g.items.skip(1).map((item) => item.id));
            } else {
              g.selectedIds.clear();
            }
          }),
          onIgnore: () => setState(() => g.ignored = !g.ignored),
        );
      },
    );
  }

  Widget _buildFooter(BuildContext context) {
    final c = context.c;
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpace.pageH,
        12,
        AppSpace.pageH,
        18,
      ),
      child: GestureDetector(
        onTap: _totalDeletable == 0 ? null : _deleteSelected,
        child: Container(
          height: 56,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            color: _totalDeletable == 0
                ? c.ink.withValues(alpha: 0.06)
                : c.danger,
          ),
          child: Center(
            child: Text(
              _totalDeletable == 0
                  ? '已全部保留'
                  : '移入待删箱 $_totalDeletable 张 · 约 ${_totalMb.toStringAsFixed(1)} MB',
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
    required this.preview,
    required this.onToggle,
    required this.onIgnore,
    required this.onToggleOthers,
  });

  final SimilarGroupView group;
  final bool preview;
  final ValueChanged<String> onToggle;
  final VoidCallback onIgnore;
  final VoidCallback onToggleOthers;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final ignored = group.ignored;
    final width =
        ((context.sw.clamp(300.0, 640.0) - 80) / (group.count == 2 ? 2 : 2.65))
            .clamp(88.0, 174.0);
    final date = group.items.first.createdAt;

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
                  '${date.month} 月 ${date.day} 日  ·  ${group.count} 张相似',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: c.ink,
                  ),
                ),
                const Spacer(),
                Text(
                  preview ? '长按预览' : '已选 ${group.selectedIds.length} 张',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: c.accentDeep,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            SizedBox(
              height: width * 1.25,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                clipBehavior: Clip.hardEdge,
                itemCount: group.items.length,
                separatorBuilder: (_, _) => const SizedBox(width: 8),
                itemBuilder: (context, i) => _Thumb(
                  width: width,
                  item: group.items[i],
                  best: i == group.bestIndex,
                  selected:
                      !preview && group.selectedIds.contains(group.items[i].id),
                  onTap: preview || ignored || i == group.bestIndex
                      ? null
                      : () => onToggle(group.items[i].id),
                ),
              ),
            ),
            if (!preview) const SizedBox(height: 12),
            if (!preview)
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
                      label: group.selectedIds.isEmpty ? '选择其余照片' : '取消选择',
                      onTap: ignored ? null : onToggleOthers,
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

class _Thumb extends StatelessWidget {
  final double width;
  const _Thumb({
    required this.width,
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
    final borderColor = best
        ? c.accent
        : (selected ? c.danger : Colors.transparent);

    return GestureDetector(
      onTap: onTap,
      // 点按=选中/取消，长按=看大图，两者不冲突
      onLongPress: () =>
          openMediaViewer(context, item, heroTag: 'similar-${item.id}'),
      child: SizedBox(
        width: width,
        height: width * 1.25,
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
                    size: DeviceProfile.px(width, cap: 540),
                    heroTag: 'similar-${item.id}',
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
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: c.accent,
                    borderRadius: const BorderRadius.only(
                      bottomRight: Radius.circular(10),
                    ),
                  ),
                  child: Text(
                    '建议保留',
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                      color: c.accentText,
                    ),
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
                  color: best
                      ? Colors.white
                      : (selected ? c.danger : Colors.black26),
                  border: best ? Border.all(color: c.accent, width: 2) : null,
                ),
                child: Icon(
                  best
                      ? Icons.lock_outline_rounded
                      : (selected ? Icons.check_rounded : Icons.remove_rounded),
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
  const _Action({required this.label, required this.onTap});
  final String label;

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
            color: c.paper,
            border: Border.all(color: c.glassLine),
          ),
          child: Center(
            child: Text(
              label,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
                color: c.ink2,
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
            Text(
              '清理 $count 张相似照片？',
              style: AppText.h1Small(c).copyWith(fontSize: 19),
            ),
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
                        child: Text(
                          '取消',
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                            color: c.ink2,
                          ),
                        ),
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
                        child: Text(
                          '清理',
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w800,
                            color: Colors.white,
                          ),
                        ),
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
