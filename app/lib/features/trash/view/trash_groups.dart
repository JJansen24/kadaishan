import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/theme/app_colors.dart';
import '../../../data/models/media_item.dart';
import '../../../data/repositories/trash_bin.dart';

enum TrashGrouping {
  all('全部'),
  batch('按批次'),
  date('按日期'),
  reason('按原因');

  const TrashGrouping(this.label);
  final String label;
}

class TrashGroupPicker extends StatelessWidget {
  const TrashGroupPicker({
    super.key,
    required this.value,
    required this.onChanged,
  });
  final TrashGrouping value;
  final ValueChanged<TrashGrouping> onChanged;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: c.ink.withValues(alpha: .06),
        borderRadius: BorderRadius.circular(15),
      ),
      child: Row(
        children: [
          for (final group in TrashGrouping.values)
            Expanded(
              child: Semantics(
                button: true,
                selected: group == value,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => onChanged(group),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 150),
                    height: 36,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: group == value ? c.popover : Colors.transparent,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        group.label,
                        style: TextStyle(
                          color: group == value ? c.ink : c.ink2,
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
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

String _digits(int n) => n.toString().padLeft(2, '0');
String _day(DateTime d) => '${d.year}年${d.month}月${d.day}日';

class _Group {
  final items = <PendingDelete>[];
  int bytes = 0;
  void add(PendingDelete item) {
    items.add(item);
    bytes += item.sizeBytes;
  }
}

class TrashGroups extends StatefulWidget {
  const TrashGroups({
    super.key,
    required this.items,
    required this.grouping,
    required this.tile,
    required this.onRestoreBatch,
  });
  final List<PendingDelete> items;
  final TrashGrouping grouping;
  final Widget Function(BuildContext, PendingDelete) tile;
  final ValueChanged<String>? onRestoreBatch;

  @override
  State<TrashGroups> createState() => _TrashGroupsState();
}

class _TrashGroupsState extends State<TrashGroups> {
  // 分组只在清单或筛选变化时计算。标题和图片行共用一个懒加载列表。
  final _rows = <(_Group, int)>[];
  @override
  void initState() {
    super.initState();
    _index();
  }

  @override
  void didUpdateWidget(TrashGroups oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.items != widget.items ||
        oldWidget.grouping != widget.grouping) {
      _index();
    }
  }

  void _index() {
    _rows.clear();
    if (widget.grouping == TrashGrouping.all) return;
    final groups = <String, _Group>{};
    for (final item in widget.items) {
      final key = switch (widget.grouping) {
        TrashGrouping.batch => item.batchKey,
        TrashGrouping.date => _day(item.addedAt),
        TrashGrouping.reason => item.reasonLabel,
        TrashGrouping.all => '',
      };
      groups.putIfAbsent(key, _Group.new).add(item);
    }
    for (final group in groups.values) {
      _rows.add((group, -1));
      for (var start = 0; start < group.items.length; start += 4) {
        _rows.add((group, start));
      }
    }
  }

  Widget _heading(BuildContext context, _Group group) {
    final first = group.items.first;
    final at = first.addedAt;
    final batch = widget.grouping == TrashGrouping.batch;
    final title = batch
        ? first.source
        : widget.grouping == TrashGrouping.date
        ? _day(at)
        : first.reasonLabel;
    final time = batch
        ? '${at.month}/${at.day} ${_digits(at.hour)}:${_digits(at.minute)}  ·  '
        : '';
    return Padding(
      padding: const EdgeInsets.only(top: 10, bottom: 8),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    color: context.c.ink,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  '$time${group.items.length} 项 · ${formatBytes(group.bytes)}',
                  style: AppText.sub(context.c),
                ),
              ],
            ),
          ),
          if (batch && widget.onRestoreBatch != null)
            TextButton(
              onPressed: () => widget.onRestoreBatch?.call(first.batchKey),
              child: const Text('还原整批'),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    const padding = EdgeInsets.symmetric(horizontal: AppSpace.pageH);
    if (widget.grouping == TrashGrouping.all) {
      return GridView.builder(
        padding: padding,
        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: 4,
          mainAxisSpacing: 8,
          crossAxisSpacing: 8,
        ),
        itemCount: widget.items.length,
        itemBuilder: (context, i) => widget.tile(context, widget.items[i]),
      );
    }
    return ListView.builder(
      key: ValueKey(widget.grouping),
      padding: padding,
      itemCount: _rows.length,
      itemBuilder: (context, i) {
        final (group, start) = _rows[i];
        if (start < 0) return _heading(context, group);
        return Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Row(
            children: [
              for (var j = 0; j < 4; j++) ...[
                if (j > 0) const SizedBox(width: 8),
                Expanded(
                  child: AspectRatio(
                    aspectRatio: 1,
                    child: start + j < group.items.length
                        ? widget.tile(context, group.items[start + j])
                        : null,
                  ),
                ),
              ],
            ],
          ),
        );
      },
    );
  }
}
