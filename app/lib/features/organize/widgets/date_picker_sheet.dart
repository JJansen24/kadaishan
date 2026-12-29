import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../../widgets/drag_dismiss.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_theme.dart';
import '../../../widgets/app_ui.dart';

/// 日期面板结果：返回 null 表示取消；date == null 表示清除日期筛选。
class DatePickResult {
  const DatePickResult(this.date);
  final DateTime? date;
}

/// 高质感底部日期选择面板 —— 支持快捷日期、左右滑切月与年月快选
Future<DatePickResult?> showOrganizeDateSheet(
  BuildContext context, {
  DateTime? initialDate,
}) {
  return showAppSheet<DatePickResult>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    barrierColor: context.isDark ? context.c.scrim : Colors.black45,
    builder: (_) => _OrganizeDateSheet(initialDate: initialDate),
  );
}

class _OrganizeDateSheet extends StatefulWidget {
  const _OrganizeDateSheet({this.initialDate});
  final DateTime? initialDate;

  @override
  State<_OrganizeDateSheet> createState() => _OrganizeDateSheetState();
}

class _OrganizeDateSheetState extends State<_OrganizeDateSheet> {
  static const _firstYear = 2000;
  static const _weekdays = ['日', '一', '二', '三', '四', '五', '六'];

  late final DateTime _today = _dateOnly(DateTime.now());
  late DateTime _selected = _clampDate(widget.initialDate ?? _today);
  late int _viewYear = _selected.year;
  late int _viewMonth = _selected.month;
  late final int _maxMonthIndex = _monthIndex(_today.year, _today.month);
  late final PageController _monthPages = PageController(
    initialPage: _monthIndex(_selected.year, _selected.month),
  );
  bool _pickingMonth = false;

  static DateTime _dateOnly(DateTime d) => DateTime(d.year, d.month, d.day);

  DateTime _clampDate(DateTime d) {
    final day = _dateOnly(d);
    final min = DateTime(_firstYear, 1, 1);
    if (day.isBefore(min)) return min;
    if (day.isAfter(_today)) return _today;
    return day;
  }

  static int _monthIndex(int year, int month) =>
      (year - _firstYear) * 12 + (month - 1);

  static (int, int) _fromMonthIndex(int index) =>
      (_firstYear + index ~/ 12, index % 12 + 1);

  @override
  void dispose() {
    _monthPages.dispose();
    super.dispose();
  }

  void _selectDate(DateTime date, {bool jumpPage = true}) {
    final target = _clampDate(date);
    HapticFeedback.selectionClick();
    final idx = _monthIndex(target.year, target.month);
    setState(() {
      _selected = target;
      _viewYear = target.year;
      _viewMonth = target.month;
      _pickingMonth = false;
    });
    if (jumpPage && _monthPages.hasClients) {
      final current = _monthPages.page?.round() ?? idx;
      if ((current - idx).abs() <= 2) {
        _monthPages.animateToPage(
          idx,
          duration: const Duration(milliseconds: 240),
          curve: Curves.easeOutCubic,
        );
      } else {
        _monthPages.jumpToPage(idx);
      }
    }
  }

  void _jumpToMonth(int year, int month) {
    var m = month;
    if (year == _today.year && m > _today.month) m = _today.month;
    final idx = _monthIndex(year, m).clamp(0, _maxMonthIndex);
    final (y, clampedMonth) = _fromMonthIndex(idx);
    HapticFeedback.selectionClick();
    setState(() {
      _viewYear = y;
      _viewMonth = clampedMonth;
      _pickingMonth = false;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_monthPages.hasClients) return;
      final current = _monthPages.page?.round() ?? idx;
      if ((current - idx).abs() <= 2) {
        _monthPages.animateToPage(
          idx,
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
        );
      } else {
        _monthPages.jumpToPage(idx);
      }
    });
  }

  void _stepMonth(int delta) {
    final next = (_monthIndex(_viewYear, _viewMonth) + delta).clamp(
      0,
      _maxMonthIndex,
    );
    final (y, m) = _fromMonthIndex(next);
    _jumpToMonth(y, m);
  }

  String _weekdayLabel(DateTime d) =>
      const ['周一', '周二', '周三', '周四', '周五', '周六', '周日'][d.weekday - 1];

  DateTime _lastYearToday() {
    final y = _today.year - 1;
    final maxDay = DateUtils.getDaysInMonth(y, _today.month);
    return DateTime(y, _today.month, _today.day.clamp(1, maxDay));
  }

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final isDark = context.isDark;
    final currentMonthIdx = _monthIndex(_viewYear, _viewMonth);
    final shortcuts = <(String, DateTime)>[
      ('今天', _today),
      ('昨天', _today.subtract(const Duration(days: 1))),
      ('7 天前', _today.subtract(const Duration(days: 7))),
      ('30 天前', _today.subtract(const Duration(days: 30))),
      ('去年今日', _lastYearToday()),
    ];

    return SafeArea(
      top: false,
      child: Container(
        margin: const EdgeInsets.fromLTRB(10, 0, 10, 10),
        decoration: BoxDecoration(
          color: context.isDark ? c.sheet : c.glass,
          borderRadius: BorderRadius.circular(28),
          border: Border.all(color: c.rim),
          boxShadow: [
            BoxShadow(
              color: c.shadow,
              blurRadius: 28,
              offset: const Offset(0, 12),
            ),
          ],
        ),
        clipBehavior: Clip.antiAlias,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(18, 10, 18, 18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  width: 38,
                  height: 4,
                  decoration: BoxDecoration(
                    color: c.ink3.withValues(alpha: 0.3),
                    borderRadius: BorderRadius.circular(99),
                  ),
                ),
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '按日期整理',
                          style: AppText.h1Small(c).copyWith(fontSize: 20),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          '${_selected.year} 年 ${_selected.month} 月 ${_selected.day} 日 · ${_weekdayLabel(_selected)}',
                          style: AppText.num(
                            TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: c.accentDeep,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (widget.initialDate != null)
                    TextButton(
                      onPressed: () =>
                          Navigator.pop(context, const DatePickResult(null)),
                      style: TextButton.styleFrom(
                        foregroundColor: c.ink2,
                        backgroundColor: context.isDark ? c.popover : c.paper2,
                        shape: const StadiumBorder(),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 6,
                        ),
                        minimumSize: Size.zero,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      child: const Text(
                        '清除日期',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    )
                  else
                    IconButton(
                      onPressed: () => Navigator.pop(context),
                      icon: Icon(Icons.close_rounded, color: c.ink2, size: 21),
                      visualDensity: VisualDensity.compact,
                    ),
                ],
              ),
              const SizedBox(height: 14),
              SizedBox(
                height: 34,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: shortcuts.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 8),
                  itemBuilder: (_, i) {
                    final (label, day) = shortcuts[i];
                    final active = DateUtils.isSameDay(_selected, day);
                    return Material(
                      color: active
                          ? c.accent.withValues(alpha: isDark ? 0.24 : 0.34)
                          : c.paper2,
                      shape: StadiumBorder(
                        side: BorderSide(
                          color: active
                              ? c.accentDeep.withValues(alpha: 0.55)
                              : c.glassLine,
                        ),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: InkWell(
                        onTap: () => _selectDate(day),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 13),
                          child: Center(
                            child: Text(
                              label,
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: active
                                    ? FontWeight.w700
                                    : FontWeight.w500,
                                color: active ? c.accentDeep : c.ink2,
                              ),
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
              const SizedBox(height: 14),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                decoration: BoxDecoration(
                  color: c.paper2,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: c.glassLine),
                ),
                child: Row(
                  children: [
                    IconButton(
                      tooltip: '上个月',
                      onPressed: currentMonthIdx > 0 && !_pickingMonth
                          ? () => _stepMonth(-1)
                          : null,
                      icon: AppChevron(
                        direction: AppChevronDirection.left,
                        size: 17,
                        color: currentMonthIdx > 0 && !_pickingMonth
                            ? c.ink
                            : c.ink3.withValues(alpha: 0.3),
                      ),
                      visualDensity: VisualDensity.compact,
                    ),
                    Expanded(
                      child: Center(
                        child: InkWell(
                          borderRadius: BorderRadius.circular(12),
                          onTap: () {
                            HapticFeedback.selectionClick();
                            setState(() => _pickingMonth = !_pickingMonth);
                          },
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 6,
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  '$_viewYear 年 $_viewMonth 月',
                                  style: AppText.num(
                                    TextStyle(
                                      fontSize: 15,
                                      fontWeight: FontWeight.w800,
                                      color: c.ink,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 5),
                                AnimatedRotation(
                                  turns: _pickingMonth ? 0.5 : 0,
                                  duration: const Duration(milliseconds: 200),
                                  curve: Curves.easeOutCubic,
                                  child: AppChevron(
                                    direction: AppChevronDirection.down,
                                    size: 15,
                                    strokeWidth: 2.1,
                                    color: c.accentDeep,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: '下个月',
                      onPressed:
                          currentMonthIdx < _maxMonthIndex && !_pickingMonth
                          ? () => _stepMonth(1)
                          : null,
                      icon: AppChevron(
                        direction: AppChevronDirection.right,
                        size: 17,
                        color:
                            currentMonthIdx < _maxMonthIndex && !_pickingMonth
                            ? c.ink
                            : c.ink3.withValues(alpha: 0.3),
                      ),
                      visualDensity: VisualDensity.compact,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              AnimatedSwitcher(
                duration: const Duration(milliseconds: 220),
                switchInCurve: Curves.easeOutCubic,
                switchOutCurve: Curves.easeInCubic,
                child: _pickingMonth
                    ? _buildYearMonthPicker(c)
                    : _buildCalendar(c),
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: DateUtils.isSameDay(_selected, _today)
                          ? () => Navigator.pop(context)
                          : () => _selectDate(_today),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: c.ink2,
                        side: BorderSide(color: c.glassLine),
                        backgroundColor: context.isDark ? c.popover : c.paper2,
                        minimumSize: const Size(0, 46),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(15),
                        ),
                      ),
                      child: Text(
                        DateUtils.isSameDay(_selected, _today) ? '取消' : '回到今天',
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    flex: 2,
                    child: FilledButton(
                      onPressed: () =>
                          Navigator.pop(context, DatePickResult(_selected)),
                      style: FilledButton.styleFrom(
                        backgroundColor: c.accent,
                        foregroundColor: c.accentText,
                        minimumSize: const Size(0, 46),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(15),
                        ),
                      ),
                      child: Text(
                        '确认 ${_selected.month} 月 ${_selected.day} 日',
                        style: const TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 15,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildCalendar(AppColors c) {
    return Column(
      key: const ValueKey('calendar'),
      mainAxisSize: MainAxisSize.min,
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: Row(
            children: [
              for (final w in _weekdays)
                Expanded(
                  child: Center(
                    child: Text(
                      w,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: c.ink3,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
        SizedBox(
          height: 252,
          child: PageView.builder(
            controller: _monthPages,
            itemCount: _maxMonthIndex + 1,
            onPageChanged: (index) {
              final (y, m) = _fromMonthIndex(index);
              setState(() {
                _viewYear = y;
                _viewMonth = m;
              });
            },
            itemBuilder: (_, index) {
              final (year, month) = _fromMonthIndex(index);
              return _MonthGrid(
                year: year,
                month: month,
                today: _today,
                selected: _selected,
                onSelect: (d) => _selectDate(d, jumpPage: false),
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _buildYearMonthPicker(AppColors c) {
    final years = [for (var y = _today.year; y >= _firstYear; y--) y];
    return SizedBox(
      key: const ValueKey('year-month'),
      height: 274,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            height: 38,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: years.length,
              separatorBuilder: (_, _) => const SizedBox(width: 8),
              itemBuilder: (_, i) {
                final y = years[i];
                final active = y == _viewYear;
                return Material(
                  color: active ? c.accent : c.paper2,
                  borderRadius: BorderRadius.circular(12),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    onTap: () {
                      HapticFeedback.selectionClick();
                      setState(() {
                        _viewYear = y;
                        if (_viewYear == _today.year &&
                            _viewMonth > _today.month) {
                          _viewMonth = _today.month;
                        }
                      });
                    },
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                      child: Center(
                        child: Text(
                          '$y',
                          style: AppText.num(
                            TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w800,
                              color: active ? c.accentText : c.ink2,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
          const SizedBox(height: 14),
          Expanded(
            child: GridView.builder(
              physics: const NeverScrollableScrollPhysics(),
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 4,
                mainAxisSpacing: 10,
                crossAxisSpacing: 10,
                childAspectRatio: 1.55,
              ),
              itemCount: 12,
              itemBuilder: (_, i) {
                final m = i + 1;
                final disabled = _viewYear == _today.year && m > _today.month;
                final active =
                    _viewYear == _selected.year && m == _selected.month;
                final current = m == _viewMonth;
                return Material(
                  color: disabled
                      ? c.paper2.withValues(alpha: 0.45)
                      : active
                      ? c.accent
                      : c.paper2,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                    side: current && !active && !disabled
                        ? BorderSide(color: c.accentDeep, width: 1.4)
                        : BorderSide(color: c.glassLine),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    onTap: disabled ? null : () => _jumpToMonth(_viewYear, m),
                    child: Center(
                      child: Text(
                        '$m 月',
                        style: AppText.num(
                          TextStyle(
                            fontSize: 14,
                            fontWeight: active || current
                                ? FontWeight.w800
                                : FontWeight.w600,
                            color: disabled
                                ? c.ink3.withValues(alpha: 0.35)
                                : active
                                ? c.accentText
                                : c.ink,
                          ),
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _MonthGrid extends StatelessWidget {
  const _MonthGrid({
    required this.year,
    required this.month,
    required this.today,
    required this.selected,
    required this.onSelect,
  });

  final int year;
  final int month;
  final DateTime today;
  final DateTime selected;
  final ValueChanged<DateTime> onSelect;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final daysInMonth = DateUtils.getDaysInMonth(year, month);
    final leading = DateTime(year, month, 1).weekday % 7;

    return Column(
      children: [
        for (var row = 0; row < 6; row++)
          Expanded(
            child: Row(
              children: [
                for (var col = 0; col < 7; col++)
                  Expanded(
                    child: _buildCell(
                      c,
                      row * 7 + col - leading + 1,
                      daysInMonth,
                    ),
                  ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _buildCell(AppColors c, int day, int daysInMonth) {
    if (day < 1 || day > daysInMonth) return const SizedBox.shrink();
    final date = DateTime(year, month, day);
    final disabled = date.isAfter(today);
    final isSelected = DateUtils.isSameDay(date, selected);
    final isToday = DateUtils.isSameDay(date, today);

    return Padding(
      padding: const EdgeInsets.all(2.5),
      child: Material(
        color: isSelected ? c.accent : Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: isToday && !isSelected
              ? BorderSide(
                  color: c.accentDeep.withValues(alpha: 0.7),
                  width: 1.3,
                )
              : BorderSide.none,
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: disabled ? null : () => onSelect(date),
          child: Stack(
            alignment: Alignment.center,
            children: [
              Text(
                '$day',
                style: AppText.num(
                  TextStyle(
                    fontSize: 14,
                    fontWeight: isSelected || isToday
                        ? FontWeight.w800
                        : FontWeight.w500,
                    color: disabled
                        ? c.ink3.withValues(alpha: 0.3)
                        : isSelected
                        ? c.accentText
                        : isToday
                        ? c.accentDeep
                        : c.ink,
                  ),
                ),
              ),
              if (isToday && !isSelected)
                Positioned(
                  bottom: 4,
                  child: Container(
                    width: 4,
                    height: 4,
                    decoration: BoxDecoration(
                      color: c.accentDeep,
                      shape: BoxShape.circle,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
