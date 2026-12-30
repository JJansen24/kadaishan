import 'package:material_ui/material_ui.dart';

import '../../../widgets/drag_dismiss.dart';
import '../../../core/device_profile.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_theme.dart';
import '../../../data/models/media_item.dart';
import '../../../data/repositories/trash_bin.dart';
import '../../../data/repositories/review_protection.dart';
import 'trash_groups.dart';
import '../../../data/services/media_permission_service.dart';
import '../../../widgets/app_ui.dart';
import '../../../widgets/glass.dart';
import '../../../widgets/media_thumb.dart';
import '../../viewer/media_viewer_page.dart';

/// 待删箱 —— Android 上必须自建的安全网
///
/// 用户在这里最终确认要删哪些，可以逐项还原，
/// 确认后才真正调用 deleteWithIds 物理删除。
class TrashBinPage extends StatefulWidget {
  const TrashBinPage({
    super.key,
    required this.trash,
    required this.onCommit,
    this.permissions = const MediaPermissionService(),
  });

  final MediaPermissionService permissions;

  final TrashBin trash;

  /// 确认删除：传入要删的 id，返回实际删除成功数
  final Future<int> Function(List<String> ids) onCommit;

  @override
  State<TrashBinPage> createState() => _TrashBinPageState();
}

class _TrashBinPageState extends State<TrashBinPage>
    with WidgetsBindingObserver {
  DeleteConfirmation? _mode;
  int _query = 0;
  late List<PendingDelete> _items;
  final Set<String> _selected = {};
  bool _selecting = false;
  bool _busy = false;
  bool _deleting = false;
  TrashGrouping _grouping = TrashGrouping.all;

  @override
  void initState() {
    super.initState();
    _items = widget.trash.items;
    WidgetsBinding.instance.addObserver(this);
    _refreshMode();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refreshMode();
  }

  Future<void> _refreshMode() async {
    final query = ++_query;
    final mode = await widget.permissions.deleteConfirmation();
    if (mounted && query == _query && mode != _mode) {
      setState(() => _mode = mode);
    }
  }

  Future<void> _settings() async {
    try {
      if (await widget.permissions.requestManageMedia()) return;
    } on Exception {
      // 部分定制系统未提供此设置入口。
    }
    if (mounted) {
      showAppToast(context, '系统未提供媒体管理入口，仍可使用系统确认', tone: AppToastTone.warning);
    }
  }

  void _reload() {
    setState(() {
      _items = widget.trash.items;
      _selected.removeWhere((id) => !widget.trash.contains(id));
      if (_selected.isEmpty) _selecting = false;
    });
  }

  Future<void> _restore(String id) async {
    await widget.trash.restore(id);
    if (!mounted) return;
    _reload();
  }

  Future<void> _restoreAll() async {
    await widget.trash.clear();
    if (!mounted) return;
    _reload();
  }

  Future<void> _restoreBatch(String key) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await widget.trash.restoreBatch(key);
      if (mounted) showAppToast(context, '已还原整批，原文件未改动');
    } finally {
      if (mounted) {
        _busy = false;
        _reload();
      }
    }
  }

  Future<void> _commit() async {
    if (_busy || (_selecting && _selected.isEmpty)) return;
    final requested = !_selecting
        ? _items.map((e) => e.id).toList()
        : _selected.toList();
    if (requested.isEmpty) return;
    setState(() => _busy = true);
    int deleted;
    int? skipped;
    try {
      final protected = await ReviewProtection.load();
      if (!mounted || ModalRoute.isCurrentOf(context) != true) return;
      final safe = requested
          .where(widget.trash.contains)
          .where((id) => !protected.contains(id));
      skipped = requested.where(protected.contains).length;
      final ids = safe.take(2000).toList();
      if (ids.isEmpty) {
        showAppToast(context, '没有可删除项，已跳过收藏和受保护相簿', tone: AppToastTone.warning);
        return;
      }
      // 授权可能刚在设置中改变，删除前重新判断；不复用页面加载时的结果。
      final mode = await widget.permissions.deleteConfirmation();
      if (!mounted || ModalRoute.isCurrentOf(context) != true) return;
      if (mode.askInApp) {
        final batch = ids.toSet();
        final targets = _items.where((e) => batch.contains(e.id)).toList();
        final ok = await _showPermanentDeleteSheet(context, targets, skipped);
        if (!mounted || ok != true) return;
      }
      setState(() => _deleting = true);
      deleted = await widget.onCommit(ids);
    } catch (_) {
      if (mounted) {
        showAppToast(
          context,
          skipped == null ? '无法核对收藏和相簿保护，未执行删除' : '未能完成删除，请稍后重试',
          tone: AppToastTone.error,
        );
      }
      return;
    } finally {
      if (mounted) {
        _busy = false;
        _deleting = false;
        _reload();
      }
    }
    if (!mounted) return;
    showAppToast(
      context,
      (deleted == 0 ? '未删除任何项目，已保留在待删箱' : '已删除 $deleted 项') +
          (skipped > 0 ? ' · 已跳过 $skipped 项保护内容' : ''),
      tone: deleted == 0 ? AppToastTone.info : AppToastTone.success,
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final size = formatBytes(widget.trash.totalBytes);

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: PaperBackground(
        child: SafeArea(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SizedBox(height: 6),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: AppSpace.pageH),
                child: Row(
                  children: [
                    GlassIconButton(
                      tooltip: '返回',
                      child: AppChevron(
                        direction: AppChevronDirection.left,
                        size: 18,
                        strokeWidth: 2.1,
                        color: c.ink,
                      ),
                      onTap: () => Navigator.of(context).pop(),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text('待删箱', style: AppText.h1Small(c)),
                          const SizedBox(height: 5),
                          Text(
                            _items.isEmpty
                                ? '待删箱是空的'
                                : '${_items.length} 项 · 约 $size · ${widget.trash.retentionDays} 天内可还原',
                            style: AppText.sub(c),
                          ),
                        ],
                      ),
                    ),
                    if (_items.isNotEmpty)
                      GlassIconButton(
                        icon: _selecting
                            ? Icons.close_rounded
                            : Icons.checklist_rounded,
                        onTap: _busy
                            ? null
                            : () => setState(() {
                                _selecting = !_selecting;
                                if (!_selecting) _selected.clear();
                              }),
                      ),
                  ],
                ),
              ),
              if (_items.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    AppSpace.pageH,
                    14,
                    AppSpace.pageH,
                    10,
                  ),
                  child: TrashGroupPicker(
                    value: _grouping,
                    onChanged: (value) {
                      if (!_busy) setState(() => _grouping = value);
                    },
                  ),
                ),
              Expanded(
                child: _items.isEmpty
                    ? _buildEmpty(context)
                    : TrashGroups(
                        items: _items,
                        grouping: _grouping,
                        onRestoreBatch: _busy || _selecting
                            ? null
                            : _restoreBatch,
                        tile: (context, it) {
                          return _TrashTile(
                            key: ValueKey(it.id),
                            pending: it,
                            selected: _selected.contains(it.id),
                            selecting: _selecting,
                            onTap: () async {
                              if (_busy) return;
                              if (_selecting) {
                                setState(() {
                                  if (!_selected.remove(it.id)) {
                                    _selected.add(it.id);
                                  }
                                });
                              } else {
                                final item = await MediaItem.byId(it.id);
                                if (!context.mounted || _busy) return;
                                if (item == null) {
                                  showAppToast(
                                    context,
                                    '无法读取原件',
                                    tone: AppToastTone.error,
                                  );
                                  return;
                                }
                                await openMediaViewer(
                                  context,
                                  item,
                                  heroTag: 'trash-${item.id}',
                                );
                                if (mounted) _reload();
                              }
                            },
                            onRestore: () {
                              if (!_busy) _restore(it.id);
                            },
                          );
                        },
                      ),
              ),
              if (_items.isNotEmpty) ...[
                if (_mode == DeleteConfirmation.systemWithSettings)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(
                      AppSpace.pageH,
                      10,
                      AppSpace.pageH,
                      0,
                    ),
                    child: Container(
                      padding: const EdgeInsets.fromLTRB(14, 11, 10, 11),
                      decoration: BoxDecoration(
                        color: c.popover,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: c.rim),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            Icons.bolt_rounded,
                            size: 18,
                            color: context.isDark ? c.accent : c.accentDeep,
                          ),
                          const SizedBox(width: 9),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  '开启应用内快捷删除',
                                  style: TextStyle(
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w700,
                                    color: c.ink,
                                  ),
                                ),
                                const SizedBox(height: 1),
                                Text(
                                  '免去每次删图弹出系统确认框',
                                  style: TextStyle(fontSize: 12, color: c.ink2),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          Material(
                            color: (context.isDark ? c.accent : c.accentDeep)
                                .withValues(alpha: 0.14),
                            shape: const StadiumBorder(),
                            clipBehavior: Clip.antiAlias,
                            child: InkWell(
                              onTap: _busy ? null : _settings,
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 7,
                                ),
                                child: Text(
                                  '改用应用内确认',
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w700,
                                    color: context.isDark
                                        ? c.accent
                                        : c.accentDeep,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  )
                else if (_mode == DeleteConfirmation.inApp)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(
                      AppSpace.pageH,
                      6,
                      AppSpace.pageH,
                      0,
                    ),
                    child: Row(
                      children: [
                        Icon(Icons.shield_outlined, size: 15, color: c.ink3),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            '已开启快捷删除 · 永久删除前由翻篇确认',
                            style: AppText.sub(c).copyWith(fontSize: 12.5),
                          ),
                        ),
                        TextButton(
                          onPressed: _busy ? null : _settings,
                          child: Text(
                            '管理权限',
                            style: TextStyle(
                              fontSize: 12.5,
                              color: context.isDark ? c.accent : c.accentDeep,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                _buildFooter(context),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildEmpty(BuildContext context) {
    final c = context.c;
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(Icons.delete_outline_rounded, size: 44, color: c.ink3),
          const SizedBox(height: 18),
          Text(
            '待删箱是空的',
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w600,
              color: c.ink2,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            '左滑的照片会先留在这里，确认前都能撤回',
            style: TextStyle(fontSize: 12.5, color: c.ink3),
          ),
        ],
      ),
    );
  }

  Widget _buildFooter(BuildContext context) {
    final c = context.c;
    final count = _selecting ? _selected.length : _items.length;
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpace.pageH,
        14,
        AppSpace.pageH,
        22,
      ),
      child: Row(
        children: [
          Expanded(
            flex: 2,
            child: GestureDetector(
              onTap: _busy
                  ? null
                  : _selecting
                  ? () => setState(() {
                      _selected.clear();
                      _selecting = false;
                    })
                  : _restoreAll,
              child: Container(
                height: 56,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(18),
                  color: c.glass2,
                  border: Border.all(color: c.glassLine),
                ),
                child: Center(
                  child: Text(
                    _selecting ? '取消' : '全部还原',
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
            flex: 3,
            child: GestureDetector(
              onTap: _busy || count == 0 ? null : _commit,
              child: Container(
                height: 56,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(18),
                  color: count == 0 ? c.ink3 : c.danger,
                ),
                child: Center(
                  child: _deleting
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : Text(
                          count > 2000 ? '先删除 2000 项' : '删除 $count 项',
                          style: const TextStyle(
                            fontSize: 16,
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
    );
  }
}

class _TrashTile extends StatelessWidget {
  const _TrashTile({
    super.key,
    required this.pending,
    required this.selected,
    required this.selecting,
    required this.onTap,
    required this.onRestore,
  });

  final PendingDelete pending;
  final bool selected;
  final bool selecting;
  final VoidCallback onTap;
  final VoidCallback onRestore;

  @override
  Widget build(BuildContext context) {
    final c = context.c;

    return GestureDetector(
      onTap: onTap,
      child: Stack(
        children: [
          Positioned.fill(
            child: Container(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(13),
                border: Border.all(
                  color: selected ? c.danger : Colors.transparent,
                  width: 2.5,
                ),
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(11),
                child: _TrashThumb(id: pending.id),
              ),
            ),
          ),
          // 还原按钮（非选择模式）
          if (!selecting)
            Positioned(
              right: 5,
              top: 5,
              child: GestureDetector(
                onTap: onRestore,
                child: Container(
                  width: 24,
                  height: 24,
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.45),
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(
                    Icons.undo_rounded,
                    size: 13,
                    color: Colors.white,
                  ),
                ),
              ),
            ),
          if (selecting && selected)
            Positioned(
              right: 5,
              top: 5,
              child: Container(
                width: 22,
                height: 22,
                decoration: BoxDecoration(
                  color: c.danger,
                  shape: BoxShape.circle,
                ),
                child: const Icon(
                  Icons.check_rounded,
                  size: 14,
                  color: Colors.white,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// 待删项只有 id，没有 AssetEntity，按 id 反查缩略图
class _TrashThumb extends StatefulWidget {
  const _TrashThumb({required this.id});
  final String id;

  @override
  State<_TrashThumb> createState() => _TrashThumbState();
}

class _TrashThumbState extends State<_TrashThumb> {
  MediaItem? _item;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final item = await MediaItem.byId(widget.id);
    if (mounted) setState(() => _item = item);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    if (_item == null) {
      return ColoredBox(color: c.ink.withValues(alpha: 0.06));
    }
    return MediaThumb(
      item: _item!,
      size: DeviceProfile.thumbRow,
      heroTag: 'trash-${_item!.id}',
    );
  }
}

/// 待删箱专属底部悬浮确认卡：用真实照片微缩叠影替代呆板警告图标，
/// 贴合单手拇指操作区，克制直接、零说教感。
Future<bool?> _showPermanentDeleteSheet(
  BuildContext context,
  List<PendingDelete> targets,
  int skipped,
) {
  final count = targets.length;
  final bytes = targets.fold<int>(0, (sum, e) => sum + e.sizeBytes);
  final title = count == 1 ? '彻底删除这项内容' : '彻底删除这 $count 项';
  final subtitle = bytes > 0
      ? '将释放约 ${formatBytes(bytes)} · 删除后无法找回'
      : '将从本机相册移除 · 删除后无法找回';

  return showAppSheet<bool>(
    context: context,
    backgroundColor: Colors.transparent,
    barrierColor: context.isDark ? context.c.scrim : Colors.black45,
    builder: (ctx) {
      final c = ctx.c;
      final dark = ctx.isDark;
      final confirmBg = dark ? c.danger.withValues(alpha: 0.16) : c.danger;
      final confirmFg = dark ? c.danger : Colors.white;
      final confirmBorder = dark
          ? BorderSide(color: c.danger.withValues(alpha: 0.36))
          : BorderSide.none;

      return SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
          child: Container(
            padding: const EdgeInsets.fromLTRB(20, 10, 20, 18),
            decoration: BoxDecoration(
              color: c.popover,
              borderRadius: BorderRadius.circular(28),
              border: Border.all(color: c.rim),
              boxShadow: [
                BoxShadow(
                  color: c.shadow.withValues(alpha: dark ? 0.55 : 0.22),
                  blurRadius: 32,
                  offset: const Offset(0, 14),
                ),
              ],
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Center(
                  child: Container(
                    width: 36,
                    height: 4,
                    decoration: BoxDecoration(
                      color: c.ink3.withValues(alpha: 0.35),
                      borderRadius: BorderRadius.circular(99),
                    ),
                  ),
                ),
                const SizedBox(height: 18),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    _DeletePreviewStack(targets: targets),
                    const SizedBox(width: 15),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            title,
                            style: AppText.h1Small(c).copyWith(
                              fontSize: 18.5,
                              fontWeight: FontWeight.w800,
                              letterSpacing: -0.2,
                            ),
                          ),
                          const SizedBox(height: 5),
                          Text(
                            skipped > 0
                                ? '$subtitle\n已跳过 $skipped 项保护内容'
                                : subtitle,
                            style: AppText.sub(c).copyWith(
                              fontSize: 13.5,
                              height: 1.45,
                              color: c.ink2,
                              fontFeatures: AppText.tnum,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 18),
                Divider(height: 1, thickness: 0.7, color: c.rim),
                const SizedBox(height: 16),
                Material(
                  color: confirmBg,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                    side: confirmBorder,
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    onTap: () => Navigator.of(ctx).pop(true),
                    child: SizedBox(
                      height: 50,
                      child: Center(
                        child: Text(
                          '永久删除',
                          style: TextStyle(
                            fontSize: 15.5,
                            fontWeight: FontWeight.w700,
                            color: confirmFg,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                Material(
                  color: c.raised,
                  borderRadius: BorderRadius.circular(16),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    onTap: () => Navigator.of(ctx).pop(false),
                    child: SizedBox(
                      height: 46,
                      child: Center(
                        child: Text(
                          '再想想',
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                            color: c.ink,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    },
  );
}

/// 待删照片微缩叠卡预览（最多叠放前 3 张真实缩略图，超量显示 +N）。
class _DeletePreviewStack extends StatelessWidget {
  const _DeletePreviewStack({required this.targets});

  final List<PendingDelete> targets;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final sample = targets.take(3).toList(growable: false);
    final extra = targets.length - sample.length;

    Widget card(String id, {bool badge = false}) => Container(
      width: 46,
      height: 46,
      decoration: BoxDecoration(
        color: c.raised,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: c.popover, width: 2),
        boxShadow: [
          BoxShadow(
            color: c.shadow.withValues(alpha: 0.22),
            blurRadius: 8,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(10),
        child: Stack(
          fit: StackFit.expand,
          children: [
            _TrashThumb(id: id),
            if (badge && extra > 0)
              ColoredBox(
                color: Colors.black.withValues(alpha: 0.52),
                child: Center(
                  child: Text(
                    '+$extra',
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 11.5,
                      fontWeight: FontWeight.w800,
                      fontFeatures: AppText.tnum,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );

    if (sample.length == 1) {
      return SizedBox(
        width: 56,
        height: 56,
        child: Center(child: card(sample.first.id)),
      );
    }

    return SizedBox(
      width: 64,
      height: 56,
      child: Stack(
        alignment: Alignment.center,
        clipBehavior: Clip.none,
        children: [
          if (sample.length >= 3)
            Positioned(
              left: 0,
              top: 4,
              child: Transform.rotate(angle: -0.10, child: card(sample[2].id)),
            ),
          Positioned(
            left: sample.length >= 3 ? 8 : 3,
            top: 2,
            child: Transform.rotate(
              angle: sample.length >= 3 ? 0.03 : -0.07,
              child: card(sample[1].id),
            ),
          ),
          Positioned(
            left: sample.length >= 3 ? 16 : 12,
            top: 6,
            child: Transform.rotate(
              angle: 0.06,
              child: card(sample[0].id, badge: true),
            ),
          ),
        ],
      ),
    );
  }
}
