import 'package:material_ui/material_ui.dart';

import '../../../core/app_haptics.dart';
import '../../../core/device_profile.dart';
import '../../viewer/media_viewer_page.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_theme.dart';
import '../../../data/models/media_item.dart';
import '../../../data/repositories/similar_repository.dart';
import '../../../data/repositories/review_protection.dart';
import 'photo_compare.dart';
import '../../../data/repositories/trash_bin.dart';
import '../../../widgets/app_ui.dart';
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
  Set<String> _protected = {};
  Future<bool> _refreshProtection() async {
    try {
      final updated = await ReviewProtection.load();
      if (!mounted) return false;
      setState(() {
        _protected = updated;
        for (final g in _groups) {
          g.selectedIds.removeWhere(updated.contains);
        }
      });
      return true;
    } catch (_) {
      if (mounted) {
        showAppToast(context, '无法核对收藏和相簿保护，请重试', tone: AppToastTone.error);
      }
      return false;
    }
  }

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
    if (widget.visible && !oldWidget.visible && _scanned) _refreshProtection();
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
      _protected = await ReviewProtection.load();
      if (!mounted || run != _run) return;
      final groups = await _repo.scan(
        exclude: (id) => _trash.contains(id) || _protected.contains(id),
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
      _syncTrash();
    } catch (e) {
      if (!mounted || run != _run) return;
      setState(() {
        _error = e.toString();
        _scanning = false;
        _scanned = true;
      });
    }
  }

  int? _year;
  List<SimilarGroupView> get _shown => _year == null
      ? _groups
      : _groups.where((g) => g.items.first.createdAt.year == _year).toList();
  List<MediaItem> _selected(Iterable<SimilarGroupView> groups) => [
    for (final group in groups)
      if (!group.ignored)
        for (final item in group.items)
          if (group.selectedIds.contains(item.id)) item,
  ];
  int _bytes(List<MediaItem> items) =>
      items.fold(0, (n, item) => n + (item.sizeBytes ?? 3 * 1024 * 1024));

  void _syncTrash() {
    _lastRevision = _trash.revision;
    setState(() {
      for (final group in _groups) {
        group.items.removeWhere((item) => _trash.contains(item.id));
        group.selectedIds.removeWhere(_trash.contains);
        if (group.items.isNotEmpty && group.selectedIds.length >= group.count) {
          group.selectedIds.remove(group.items.first.id);
        }
      }
      _groups.removeWhere((g) => g.items.length < 2);
      if (_shown.isEmpty) _year = null;
    });
  }

  Future<void> _preview(SimilarGroupView group, int i) async {
    final before = _trash.revision;
    await PreviewRoute.show(
      context,
      (_) => SimilarViewer(items: List.of(group.items), initial: i),
    );
    if (mounted && _trash.revision != before) _syncTrash();
    if (mounted) await _refreshProtection();
  }

  Future<void> _compare(SimilarGroupView group) async {
    final snapshot = List<MediaItem>.of(group.items);
    final keep = await Navigator.push<String>(
      context,
      MaterialPageRoute(builder: (_) => PhotoCompare(items: snapshot)),
    );
    if (!mounted ||
        keep == null ||
        !_groups.contains(group) ||
        !group.items.any((i) => i.id == keep) ||
        _trash.contains(keep)) {
      return;
    }
    await _deleteSelected(group, keep);
  }

  Future<void> _deleteSelected([SimilarGroupView? group, String? keep]) async {
    if (!await _refreshProtection() || !mounted) return;
    final items = keep == null
        ? _selected(group == null ? _shown : [group])
        : group!.items
              .where(
                (i) =>
                    i.id != keep &&
                    !_trash.contains(i.id) &&
                    !_protected.contains(i.id),
              )
              .toList();
    if (items.isEmpty) {
      showAppToast(context, '没有可清理项，收藏和受保护相簿已跳过');
      return;
    }
    final ok = await showAppConfirmDialog(
      context: context,
      title: keep == null
          ? '清理 ${items.length} 张相似照片？'
          : '保留第 ${group!.items.indexWhere((i) => i.id == keep) + 1} 张？',
      message: keep != null
          ? '同组另 ${items.length} 张将移入待删箱，包括未勾选项。已跳过收藏和受保护相簿。'
          : '约可释放 ${(_bytes(items) / (1 << 20)).toStringAsFixed(1)} MB\n它们会先进入待删箱，7 天内可还原',
      icon: Icons.auto_awesome_rounded,
      cancelLabel: '取消',
      confirmLabel: keep == null ? '清理' : '移入待删箱',
      destructive: true,
    );
    if (!mounted || ok != true) return;

    final now = DateTime.now();
    await _trash.addAll(
      items.map(
        (item) => PendingDelete(
          id: item.id,
          title: item.title,
          addedAt: now,
          source: '相似照片',
          sizeBytes: item.sizeBytes ?? 3 * 1024 * 1024,
        ),
      ),
    );
    _lastRevision = _trash.revision;
    widget.onTrashChanged?.call();
    if (!mounted) return;
    showAppToast(
      context,
      '已加入待删箱 ${items.length} 张',
      tone: AppToastTone.success,
      mergeKey: 'trash_add',
      mergeDelta: items.length,
      mergeText: (total) => '已加入待删箱 $total 张',
    );
    _syncTrash();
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
                                ? '扫描可访问的照片，跳过收藏和保护相簿'
                                : '已发现 ${_groups.length} 组 · 正在更新')
                          : _paused
                          ? '扫描已暂停'
                          : _error != null
                          ? '未完成扫描'
                          : '${_shown.length} 组 · 已选 ${_selected(_shown).length} 张',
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
            ],
          ),
        ),
        const SizedBox(height: 16),
        if (_scanning)
          Padding(
            padding: const EdgeInsets.fromLTRB(
              AppSpace.pageH,
              0,
              AppSpace.pageH,
              10,
            ),
            child: ValueListenableBuilder(
              valueListenable: _repo.status,
              builder: (context, state, _) => Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(state.label, style: AppText.sub(c)),
                  const SizedBox(height: 6),
                  LinearProgressIndicator(
                    value: state.progress == 0 ? null : state.progress,
                    color: c.accentDeep,
                    borderRadius: BorderRadius.circular(4),
                  ),
                ],
              ),
            ),
          ),
        if (_scanned && _error == null && _groups.isNotEmpty) ...[
          SizedBox(
            height: 40,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 18),
              children: [
                for (final year in <int?>[
                  null,
                  ...(_groups
                      .map((g) => g.items.first.createdAt.year)
                      .toSet()
                      .toList()
                    ..sort((a, b) => b.compareTo(a))),
                ])
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: AppPillChip(
                      selected: _year == year,
                      label: year?.toString() ?? '全部',
                      onTap: () => setState(() => _year = year),
                    ),
                  ),
              ],
            ),
          ),
          _buildFooter(context),
        ],
        Expanded(child: _buildBody(context)),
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
            Text('这次没发现相似照片', style: AppText.h1Small(c).copyWith(fontSize: 22)),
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

    final shown = _shown;
    return ListView.separated(
      key: ValueKey(_year),
      padding: const EdgeInsets.symmetric(horizontal: AppSpace.pageH),
      itemCount: shown.length,
      separatorBuilder: (_, _) => const SizedBox(height: 14),
      itemBuilder: (context, i) {
        final g = shown[i];
        return _GroupCard(
          key: ValueKey(g.items.first.id),
          group: g,
          onPreview: (i) => _preview(g, i),
          onCompare: () => _compare(g),
          onDelete: () => _deleteSelected(g),
          preview: _scanning,
          onToggle: (id) {
            if (_protected.contains(id)) {
              showAppToast(context, '这张照片已受保护', tone: AppToastTone.warning);
              return;
            }
            final selected = g.selectedIds.contains(id);
            if (!selected && g.selectedIds.length == g.count - 1) {
              showAppToast(
                context,
                '每组至少留一张，请先取消另一张的勾选',
                tone: AppToastTone.warning,
              );
              return;
            }
            AppHaptics.select(context);
            setState(() {
              if (selected) {
                g.selectedIds.remove(id);
              } else {
                g.selectedIds.add(id);
              }
            });
          },
          onToggleOthers: () => setState(() {
            if (g.selectedIds.isEmpty) {
              g.selectedIds.addAll(
                g.items
                    .skip(1)
                    .map((item) => item.id)
                    .where((id) => !_protected.contains(id)),
              );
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
    final items = _selected(_shown);
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 12, 18, 14),
      child: GlassCard(
        tint: Color.alphaBlend(c.accent.withValues(alpha: .15), c.glass),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('预计可释放', style: AppText.sub(c)),
                  Text(
                    formatBytes(_bytes(items)),
                    style: TextStyle(
                      color: c.accentDeep,
                      fontSize: 21,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ],
              ),
            ),
            FilledButton.icon(
              style: FilledButton.styleFrom(
                backgroundColor: c.accent,
                foregroundColor: c.accentText,
              ),
              onPressed: items.isEmpty ? null : () => _deleteSelected(),
              icon: const Icon(Icons.auto_awesome_rounded, size: 17),
              label: const Text('清理选中'),
            ),
          ],
        ),
      ),
    );
  }
}

class _GroupCard extends StatelessWidget {
  const _GroupCard({
    super.key,
    required this.onPreview,
    required this.onCompare,
    required this.onDelete,
    required this.group,
    required this.preview,
    required this.onToggle,
    required this.onIgnore,
    required this.onToggleOthers,
  });

  final ValueChanged<int> onPreview;
  final VoidCallback onCompare;
  final VoidCallback onDelete;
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
    final bytes = group.items
        .where((m) => group.selectedIds.contains(m.id))
        .fold<int>(0, (n, m) => n + (m.sizeBytes ?? 0));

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
                  preview
                      ? '点按预览'
                      : ignored
                      ? '已忽略'
                      : bytes > 0
                      ? '可释放 ${formatBytes(bytes)}'
                      : '已选 ${group.selectedIds.length} 张',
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
                  onPreview: () => onPreview(i),
                  onTap: preview || ignored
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
                      label: ignored ? '恢复此组' : '忽略此组',
                      onTap: onIgnore,
                    ),
                  ),
                  if (!ignored)
                    TextButton(
                      onPressed: onCompare,
                      style: TextButton.styleFrom(
                        minimumSize: const Size(52, 42),
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                      ),
                      child: const Text('对比'),
                    )
                  else
                    const SizedBox(width: 8),
                  Expanded(
                    child: _Action(
                      destructive: group.selectedIds.isNotEmpty,
                      label: group.selectedIds.isEmpty
                          ? '选择其余照片'
                          : '待删 ${group.selectedIds.length} 张',
                      onTap: ignored
                          ? null
                          : group.selectedIds.isEmpty
                          ? onToggleOthers
                          : onDelete,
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
  final VoidCallback onPreview;
  const _Thumb({
    required this.onPreview,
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
    final borderColor = selected
        ? c.danger
        : best
        ? c.accent
        : Colors.transparent;
    return GestureDetector(
      onTap: onPreview,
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
            if (best && !selected)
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
            if (onTap != null)
              Positioned(
                right: 0,
                bottom: 0,
                child: Semantics(
                  label: '选择照片',
                  checked: selected,
                  button: true,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: onTap,
                    child: SizedBox.square(
                      dimension: 44,
                      child: Center(
                        child: Container(
                          width: 25,
                          height: 25,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: selected ? c.danger : Colors.black38,
                            border: Border.all(color: Colors.white, width: 1.6),
                          ),
                          child: selected
                              ? const Icon(
                                  Icons.check_rounded,
                                  size: 17,
                                  color: Colors.white,
                                )
                              : null,
                        ),
                      ),
                    ),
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
  const _Action({
    required this.label,
    required this.onTap,
    this.destructive = false,
  });
  final bool destructive;
  final String label;

  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final disabled = onTap == null;
    final color = destructive ? c.danger : c.accentDeep;
    return GestureDetector(
      onTap: onTap,
      child: Opacity(
        opacity: disabled ? 0.45 : 1,
        child: Container(
          height: 40,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            color: color.withValues(alpha: .04),
            border: Border.all(color: color.withValues(alpha: .28)),
          ),
          child: Center(
            child: Text(
              label,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
                color: color,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
