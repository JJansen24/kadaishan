import 'package:material_ui/material_ui.dart';

import '../../../core/device_profile.dart';
import '../../../core/theme/app_theme.dart';
import '../../../data/models/media_item.dart';
import '../../../widgets/media_thumb.dart';
import '../../viewer/media_viewer_page.dart';

/// 使用当前轮次快照。长按预览不会改变选择，返回时仅交付用户选中的 ID。
typedef RoundSelection = ({Set<String> ids, bool mark});

class RoundGrid extends StatefulWidget {
  const RoundGrid({super.key, required this.items});
  final List<MediaItem> items;

  @override
  State<RoundGrid> createState() => _RoundGridState();
}

class _RoundGridState extends State<RoundGrid> {
  final _selected = <String>{};
  void finishSingle(String id) =>
      Navigator.pop(context, (ids: {id}, mark: true));
  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final items = widget.items;
    final all = _selected.length == items.length;
    final sizes = items
        .where((m) => _selected.contains(m.id))
        .map((m) => m.sizeBytes);
    final bytes = sizes.fold<int>(0, (sum, n) => sum + (n ?? 0));
    final hasSize = bytes > 0 && !sizes.contains(null);
    void finish(bool mark) =>
        Navigator.pop(context, (ids: Set.of(_selected), mark: mark));
    return Scaffold(
      appBar: AppBar(
        title: Text('批量整理', style: AppText.h1Small(c).copyWith(fontSize: 21)),
        centerTitle: false,
        actions: [
          TextButton(
            onPressed: () => setState(() {
              if (all) {
                _selected.clear();
              } else {
                _selected.addAll(items.map((m) => m.id));
              }
            }),
            child: Text(all ? '取消全选' : '全选'),
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: SafeArea(
        top: false,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 4, 18, 14),
              child: Row(
                children: [
                  Text('本轮剩余 ${items.length} 项', style: AppText.sub(c)),
                  const Spacer(),
                  Text('长按预览', style: AppText.sub(c)),
                ],
              ),
            ),
            Expanded(
              child: LayoutBuilder(
                builder: (context, box) {
                  final columns = (box.maxWidth / 116).round().clamp(3, 7);
                  final size = DeviceProfile.px(
                    box.maxWidth / columns,
                    cap: 480,
                  );
                  return GridView.builder(
                    padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: columns,
                      crossAxisSpacing: 5,
                      mainAxisSpacing: 5,
                    ),
                    itemCount: items.length,
                    itemBuilder: (context, index) {
                      final m = items[index];
                      final on = _selected.contains(m.id);
                      return Semantics(
                        button: true,
                        selected: on,
                        label: '${m.isVideo ? '视频' : '照片'} ${index + 1}',
                        child: GestureDetector(
                          onTap: () => setState(() {
                            if (!_selected.remove(m.id)) _selected.add(m.id);
                          }),
                          onLongPress: () => openMediaViewer(
                            context,
                            m,
                            heroTag: 'round-${m.id}',
                            onDelete: () => finishSingle(m.id),
                          ),
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(12),
                            child: Stack(
                              fit: StackFit.expand,
                              children: [
                                MediaThumb(
                                  item: m,
                                  size: size,
                                  heroTag: 'round-${m.id}',
                                ),
                                if (on)
                                  DecoratedBox(
                                    decoration: BoxDecoration(
                                      color: c.accentDeep.withValues(alpha: .2),
                                      border: Border.all(
                                        width: 3,
                                        color: c.accent,
                                      ),
                                      borderRadius: BorderRadius.circular(12),
                                    ),
                                  ),
                                Positioned(
                                  top: 7,
                                  right: 7,
                                  child: Container(
                                    width: 23,
                                    height: 23,
                                    decoration: BoxDecoration(
                                      shape: BoxShape.circle,
                                      color: on ? c.accent : Colors.black26,
                                      border: Border.all(
                                        width: 1.6,
                                        color: Colors.white,
                                      ),
                                    ),
                                    child: on
                                        ? Icon(
                                            Icons.check_rounded,
                                            size: 16,
                                            color: c.accentText,
                                          )
                                        : null,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      );
                    },
                  );
                },
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 12, 18, 14),
              child: Column(
                children: [
                  Text(
                    _selected.isEmpty
                        ? '点选要处理的项目，未选的留在本轮'
                        : '已选 ${_selected.length} 项${hasSize ? "  ·  ${formatBytes(bytes)}" : ""}',
                    style: AppText.sub(c).copyWith(fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: FilledButton.icon(
                          style: FilledButton.styleFrom(
                            backgroundColor: c.danger,
                            foregroundColor: Colors.white,
                            minimumSize: const Size.fromHeight(52),
                            padding: EdgeInsets.zero,
                          ),
                          onPressed: _selected.isEmpty
                              ? null
                              : () => finish(true),
                          icon: const Icon(Icons.delete_outline_rounded),
                          label: const Text('移入待删箱'),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: FilledButton.icon(
                          style: FilledButton.styleFrom(
                            backgroundColor: c.accent,
                            foregroundColor: c.accentText,
                            minimumSize: const Size.fromHeight(52),
                            padding: EdgeInsets.zero,
                          ),
                          onPressed: _selected.isEmpty
                              ? null
                              : () => finish(false),
                          icon: const Icon(Icons.check_rounded),
                          label: const Text('保留所选'),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
