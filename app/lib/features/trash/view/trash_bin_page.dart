import 'package:material_ui/material_ui.dart';

import '../../../core/device_profile.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_theme.dart';
import '../../../data/models/media_item.dart';
import '../../../data/repositories/trash_bin.dart';
import '../../../data/services/media_permission_service.dart';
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
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('系统未提供媒体管理入口，仍可使用系统确认')));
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

  Future<void> _commit() async {
    if (_busy || (_selecting && _selected.isEmpty)) return;
    final ids = !_selecting
        ? _items.map((e) => e.id).toList()
        : _selected.toList();
    if (ids.isEmpty) return;

    setState(() => _busy = true);
    int deleted;
    try {
      // 授权可能刚在设置中改变，删除前重新判断；不复用页面加载时的结果。
      final mode = await widget.permissions.deleteConfirmation();
      if (!mounted || ModalRoute.isCurrentOf(context) != true) return;
      if (ids.length > 2000) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('请分批选择，每次最多删除 2000 项')));
        return;
      }
      if (mode.askInApp) {
        final ok = await showDialog<bool>(
          context: context,
          builder: (ctx) => _ConfirmDialog(count: ids.length),
        );
        if (!mounted || ok != true) return;
      }
      setState(() => _deleting = true);
      deleted = await widget.onCommit(ids);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('未能完成删除，请稍后重试')));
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
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(deleted == 0 ? '未删除任何项目，已保留在待删箱' : '已删除 $deleted 项'),
        behavior: SnackBarBehavior.floating,
      ),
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
                      icon: Icons.arrow_back_ios_new_rounded,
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
              const SizedBox(height: 20),
              Expanded(
                child: _items.isEmpty
                    ? _buildEmpty(context)
                    : GridView.builder(
                        padding: const EdgeInsets.symmetric(
                          horizontal: AppSpace.pageH,
                        ),
                        gridDelegate:
                            const SliverGridDelegateWithFixedCrossAxisCount(
                              crossAxisCount: 4,
                              mainAxisSpacing: 8,
                              crossAxisSpacing: 8,
                            ),
                        itemCount: _items.length,
                        itemBuilder: (context, i) {
                          final it = _items[i];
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
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    const SnackBar(content: Text('无法读取原件')),
                                  );
                                  return;
                                }
                                await openMediaViewer(context, item);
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
                if (_mode?.hasSettings == true)
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppSpace.pageH,
                    ),
                    child: Row(
                      children: [
                        Icon(Icons.shield_outlined, size: 16, color: c.ink2),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            _mode == DeleteConfirmation.inApp
                                ? '永久删除前由翻篇确认'
                                : '永久删除前由系统确认',
                            style: AppText.sub(c),
                          ),
                        ),
                        TextButton(
                          onPressed: _busy ? null : _settings,
                          child: Text(
                            _mode == DeleteConfirmation.inApp
                                ? '管理权限'
                                : '改用应用内确认',
                            style: TextStyle(
                              color: c.accentDeep,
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
            '左滑的照片和视频会先放到这里',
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
                          '删除 $count 项',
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
    return MediaThumb(item: _item!, size: DeviceProfile.thumbRow);
  }
}

class _ConfirmDialog extends StatelessWidget {
  const _ConfirmDialog({required this.count});
  final int count;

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
          boxShadow: [
            BoxShadow(
              color: c.shadow.withValues(alpha: 0.4),
              blurRadius: 40,
              offset: const Offset(0, 20),
            ),
          ],
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.warning_amber_rounded, size: 40, color: c.danger),
            const SizedBox(height: 18),
            Text(
              '删除 $count 项？',
              style: AppText.h1Small(c).copyWith(fontSize: 20),
            ),
            const SizedBox(height: 12),
            Text(
              '所选项目会从这台设备上永久移除，\n之后无法在翻篇里恢复。',
              style: AppText.sub(c),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 24),
            Row(
              children: [
                Expanded(
                  child: GestureDetector(
                    onTap: () => Navigator.of(context).pop(false),
                    child: Container(
                      height: 50,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(16),
                        color: c.glass2,
                        border: Border.all(color: c.glassLine),
                      ),
                      child: Center(
                        child: Text(
                          '再想想',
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
                    onTap: () => Navigator.of(context).pop(true),
                    child: Container(
                      height: 50,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(16),
                        color: c.danger,
                      ),
                      child: const Center(
                        child: Text(
                          '永久删除',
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
