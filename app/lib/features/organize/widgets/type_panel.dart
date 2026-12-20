import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_theme.dart';
import '../../../data/models/media_item.dart';
import '../../../widgets/media_thumb.dart';
import '../organize_controller.dart';
import 'date_picker_sheet.dart';

class TypePanel extends StatefulWidget {
  const TypePanel({super.key, required this.controller, required this.close});
  final OrganizeController controller;
  final VoidCallback close;
  @override
  State<TypePanel> createState() => _TypePanelState();
}

class _TypePanelState extends State<TypePanel> {
  OrganizeController get ctrl => widget.controller;
  late final _summary = const MethodChannel('cn.fanpian/types')
      .invokeMapMethod<String, dynamic>('summary', {'album': ctrl.albumId});
  late int _limit = ctrl.roundLimit;
  late int _days = ctrl.days;
  late DateTime? _day = ctrl.selectedDay;
  late SortMode _sort = ctrl.sort;
  void _apply([MediaFilter? filter]) {
    widget.close();
    ctrl.configure(
      _limit,
      _sort,
      ctrl.rightFavorite,
      _days,
      type: filter,
      date: _day,
      updateDate: true,
    );
  }

  Future<void> _date() async {
    final result = await showOrganizeDateSheet(context, initialDate: _day);
    if (mounted && result != null) {
      setState(() {
        _day = result.date;
        if (_day != null) _days = 0;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return Material(
      color: c.glass,
      elevation: 10,
      shadowColor: c.shadow,
      borderRadius: BorderRadius.circular(26),
      clipBehavior: Clip.antiAlias,
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(10),
        child: FutureBuilder(
          future: _summary,
          builder: (context, snapshot) {
            final counts = snapshot.data?['counts'] as Map?;
            final covers = snapshot.data?['covers'] as Map?;
            Widget tile(MediaFilter filter, {IconData? icon}) {
              final key = filter.name;
              final active = ctrl.filter == filter;
              final row = covers?[key];
              final item = row == null ? null : MediaItem.fromStore(row);
              final total = counts?[key] ?? 0;
              final large = filter == MediaFilter.all;
              final image = icon == null && item != null;
              final color = image ? Colors.white : c.ink;
              return GestureDetector(
                onTap: () => _apply(filter),
                behavior: HitTestBehavior.opaque,
                child: Container(
                  decoration: BoxDecoration(
                    color: active ? c.accent.withValues(alpha: .25) : c.paper2,
                    borderRadius: BorderRadius.circular(16),
                  ),
                  foregroundDecoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(16),
                    border: active
                        ? Border.all(color: c.accent, width: 2.5)
                        : null,
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      if (image) ...[
                        MediaThumb(
                          item: item,
                          size: large ? 560 : 300,
                          showVideoBadge: false,
                        ),
                        const DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [Colors.black12, Colors.black87],
                            ),
                          ),
                        ),
                      ],
                      if (icon != null)
                        Positioned(
                          left: 10,
                          top: 9,
                          child: Icon(icon, size: 19, color: c.ink2),
                        ),
                      Positioned(
                        left: 10,
                        bottom: 9,
                        right: 6,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(
                                large ? '混合整理' : filter.label,
                                style: TextStyle(
                                  color: color,
                                  fontSize: large ? 21 : 14,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ),
                            if (icon == null && counts != null)
                              Text(
                                '$total',
                                style: TextStyle(
                                  color: color,
                                  fontWeight: FontWeight.w600,
                                  fontSize: 13,
                                ),
                              ),
                            if (large)
                              Text(
                                '照片、实况和视频',
                                style: TextStyle(color: color, fontSize: 11),
                              ),
                          ],
                        ),
                      ),
                      if (icon != null && counts != null && total >= 0)
                        Positioned(
                          right: 8,
                          bottom: 10,
                          child: Text(
                            '$total',
                            style: TextStyle(color: c.ink2, fontSize: 11),
                          ),
                        ),
                      if (active)
                        Positioned(
                          right: 6,
                          top: 6,
                          child: CircleAvatar(
                            radius: 10,
                            backgroundColor: c.accent,
                            child: Icon(
                              Icons.check_rounded,
                              color: c.accentText,
                              size: 15,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              );
            }

            return Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  height: 148,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(flex: 2, child: tile(MediaFilter.all)),
                      const SizedBox(width: 7),
                      Expanded(
                        child: Column(
                          children: [
                            Expanded(child: tile(MediaFilter.photo)),
                            const SizedBox(height: 7),
                            Expanded(child: tile(MediaFilter.video)),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                for (final row in [
                  [
                    tile(
                      MediaFilter.motion,
                      icon: Icons.motion_photos_on_outlined,
                    ),
                    tile(MediaFilter.selfie, icon: Icons.camera_front_outlined),
                    tile(
                      MediaFilter.screenshot,
                      icon: Icons.screenshot_rounded,
                    ),
                  ],
                  [
                    tile(MediaFilter.recording, icon: Icons.videocam_outlined),
                    tile(MediaFilter.gif, icon: Icons.gif_box_outlined),
                    Material(
                      color: _day != null ? c.accent : c.paper2,
                      borderRadius: BorderRadius.circular(16),
                      clipBehavior: Clip.antiAlias,
                      child: InkWell(
                        onTap: _date,
                        child: Padding(
                          padding: const EdgeInsets.all(10),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Icon(
                                Icons.calendar_month_outlined,
                                size: 19,
                                color: _day != null ? c.accentText : c.ink2,
                              ),
                              const Spacer(),
                              FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Text(
                                  _day == null
                                      ? '按日期选择'
                                      : '${_day!.year}/${_day!.month}/${_day!.day}',
                                  style: TextStyle(
                                    color: _day != null ? c.accentText : c.ink,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                ])
                  Padding(
                    padding: const EdgeInsets.only(top: 7),
                    child: SizedBox(
                      height: 66,
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          for (final (i, t) in row.indexed) ...[
                            if (i != 0) const SizedBox(width: 7),
                            Expanded(child: t),
                          ],
                        ],
                      ),
                    ),
                  ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(10, 12, 10, 0),
                  child: Row(
                    children: [
                      const Text('每轮数量'),
                      const Spacer(),
                      Text(
                        '$_limit',
                        style: TextStyle(
                          color: c.accentDeep,
                          fontWeight: FontWeight.w800,
                          fontSize: 18,
                        ),
                      ),
                    ],
                  ),
                ),
                Slider(
                  min: 10,
                  max: 300,
                  divisions: 290,
                  activeColor: c.accentDeep,
                  value: _limit.toDouble(),
                  onChanged: (v) => setState(() => _limit = v.round()),
                ),
                Row(
                  children: [
                    Expanded(
                      child: PopupMenuButton<int>(
                        onSelected: (v) => setState(() {
                          _days = v;
                          _day = null;
                        }),
                        itemBuilder: (_) => [
                          for (final e in OrganizeController.periods.entries)
                            PopupMenuItem(value: e.key, child: Text(e.value)),
                        ],
                        child: Center(
                          child: Text(
                            _day == null
                                ? '${OrganizeController.periods[_days]} ⌄'
                                : '指定日期 ⌄',
                            style: AppText.sub(c),
                          ),
                        ),
                      ),
                    ),
                    Expanded(
                      child: PopupMenuButton<SortMode>(
                        onSelected: (v) => setState(() => _sort = v),
                        itemBuilder: (_) => [
                          for (final s in SortMode.values)
                            PopupMenuItem(value: s, child: Text(s.label)),
                        ],
                        child: Center(
                          child: Text(
                            '${_sort.label} ⌄',
                            style: AppText.sub(c),
                          ),
                        ),
                      ),
                    ),
                    FilledButton(
                      onPressed: () => _apply(),
                      style: FilledButton.styleFrom(
                        backgroundColor: c.accent,
                        foregroundColor: c.accentText,
                      ),
                      child: const Text('完成'),
                    ),
                  ],
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}
