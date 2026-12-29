import 'cleanup_suggestions.dart';
import '../../../core/app_haptics.dart';
import '../../../data/repositories/review_protection.dart';

import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_theme.dart';
import '../../../data/models/media_item.dart';
import '../../../widgets/app_ui.dart';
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
  late final _scope = suggestionScope(ctrl, DateTime.now());
  late final _summary = _readSummary();
  Future<Map<String, dynamic>?> _readSummary() async {
    final protected = await ReviewProtection.load();
    _scope['excluded'] = {
      ...(_scope['excluded'] as List<String>),
      ...protected,
    }.toList();
    return typesChannel.invokeMapMethod<String, dynamic>('summary', _scope);
  }

  late int _limit = ctrl.roundLimit;
  late int _days = ctrl.days;
  late DateTime? _day = ctrl.selectedDay;
  late SortMode _sort = ctrl.sort;
  void _apply([MediaFilter? filter]) {
    AppHaptics.select(context);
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
      color: context.isDark ? c.sheet : c.glass,
      elevation: 10,
      shadowColor: c.shadow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(26),
        side: BorderSide(color: c.rim),
      ),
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
                    color: active
                        ? c.accent.withValues(alpha: .25)
                        : (context.isDark ? c.popover : c.paper2),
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
                      color: _day != null
                          ? c.accent
                          : (context.isDark ? c.popover : c.paper2),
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
                if (counts != null && counts['all'] != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Material(
                      borderRadius: BorderRadius.circular(16),
                      color: context.isDark ? c.popover : c.paper2,
                      clipBehavior: Clip.antiAlias,
                      child: InkWell(
                        onTap: () => openSuggestions(
                          context,
                          ctrl,
                          counts,
                          _scope,
                          _limit,
                          widget.close,
                        ),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 12,
                          ),
                          child: Row(
                            children: [
                              Icon(
                                Icons.auto_awesome_rounded,
                                size: 18,
                                color: c.accentDeep,
                              ),
                              const SizedBox(width: 8),
                              Text(
                                '建议整理',
                                style: TextStyle(
                                  fontWeight: FontWeight.w700,
                                  color: c.ink,
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Text(
                                  '旧截图、大视频等',
                                  textAlign: TextAlign.right,
                                  overflow: TextOverflow.ellipsis,
                                  style: AppText.sub(c),
                                ),
                              ),
                              Icon(
                                Icons.chevron_right_rounded,
                                color: c.ink3,
                                size: 18,
                              ),
                            ],
                          ),
                        ),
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
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Row(
                    children: [
                      Flexible(
                        child: AppPillDropdown<int>(
                          tooltip: '筛选时间范围',
                          label: _day == null
                              ? OrganizeController.periods[_days]!
                              : '指定日期',
                          highlighted: _days > 0 || _day != null,
                          onSelected: (v) => setState(() {
                            _days = v;
                            _day = null;
                          }),
                          options: [
                            for (final e in OrganizeController.periods.entries)
                              AppMenuOption(
                                value: e.key,
                                label: e.value,
                                icon: Icons.schedule_rounded,
                                selected: _day == null && e.key == _days,
                              ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      Flexible(
                        child: AppPillDropdown<SortMode>(
                          tooltip: '排序方式',
                          label: _sort.label,
                          highlighted: _sort != SortMode.newest,
                          onSelected: (v) => setState(() => _sort = v),
                          options: [
                            for (final s in SortMode.values)
                              AppMenuOption(
                                value: s,
                                label: s.label,
                                icon: switch (s) {
                                  SortMode.newest => Icons.south_rounded,
                                  SortMode.oldest => Icons.north_rounded,
                                  SortMode.largest => Icons.data_usage_rounded,
                                  SortMode.random => Icons.shuffle_rounded,
                                },
                                selected: s == _sort,
                              ),
                          ],
                        ),
                      ),
                      const Spacer(),
                      FilledButton(
                        onPressed: () => _apply(),
                        style: FilledButton.styleFrom(
                          backgroundColor: c.accent,
                          foregroundColor: c.accentText,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 20,
                            vertical: 10,
                          ),
                          shape: const StadiumBorder(),
                        ),
                        child: const Text(
                          '完成',
                          style: TextStyle(fontWeight: FontWeight.w800),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}
