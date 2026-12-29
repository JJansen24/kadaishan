import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../../widgets/drag_dismiss.dart';
import '../../../core/device_profile.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/user_preferences.dart';
import '../../../data/models/media_item.dart';
import '../../../data/repositories/memories_repository.dart';
import '../../../widgets/app_ui.dart';
import '../../../widgets/media_thumb.dart';
import '../../albums/view/album_layout.dart';
import '../../viewer/media_viewer_page.dart';
import '../../viewer/preview_actions.dart';
import 'journey_review.dart';

/// 「往年 / 那年今日」时间轴视图 —— 按年份由近到远展示历年同月同日拍摄的回忆
class PastYearsView extends StatefulWidget {
  const PastYearsView({
    super.key,
    required this.month,
    required this.day,
    required this.onPickDate,
    this.repository = const MemoriesRepository(),
    this.onCommit,
    this.onSummaryChanged,
    this.now,
  });

  final int month;
  final int day;
  final void Function(int month, int day) onPickDate;
  final MemoriesRepository repository;
  final Future<int> Function(List<String>)? onCommit;
  final ValueChanged<String>? onSummaryChanged;
  final DateTime? now;

  @override
  State<PastYearsView> createState() => _PastYearsViewState();
}

class _PastYearsViewState extends State<PastYearsView> {
  List<YearMemories> _groups = const [];
  bool _loading = true;
  String? _error;
  int _run = 0;

  DateTime get _today => widget.now ?? DateTime.now();

  bool get _isToday => widget.month == _today.month && widget.day == _today.day;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(PastYearsView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.month != widget.month || oldWidget.day != widget.day) {
      _load();
    }
  }

  Future<void> _load() async {
    final run = ++_run;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final groups = await widget.repository.loadForDay(
        widget.month,
        widget.day,
      );
      if (!mounted || run != _run) return;
      setState(() {
        _groups = groups;
        _loading = false;
      });
      widget.onSummaryChanged?.call(_buildSummary(groups));
    } catch (e) {
      if (!mounted || run != _run) return;
      setState(() {
        _error = e.toString();
        _loading = false;
      });
      widget.onSummaryChanged?.call('读取往年回忆失败');
    }
  }

  String _buildSummary(List<YearMemories> groups) {
    if (groups.isEmpty) return '${widget.month}月${widget.day}日暂无往年回忆';
    final thisYear = _today.year;
    final current = groups.where((g) => g.year == thisYear).firstOrNull;
    final pastCount = groups
        .where((g) => g.year != thisYear)
        .fold<int>(0, (s, g) => s + g.total);
    final totalAll = groups.fold<int>(0, (s, g) => s + g.total);
    if (_isToday) {
      final todayCount = current?.total ?? 0;
      if (todayCount > 0 && pastCount > 0) {
        return '今天 $todayCount 项  ·  往年 $pastCount 条回忆';
      }
      if (todayCount > 0) return '今天 $todayCount 条回忆';
      return '往年共 ${groups.length} 年  ·  $pastCount 条回忆';
    }
    return '跨越 ${groups.length} 年  ·  $totalAll 条回忆';
  }

  Future<void> _openYearSheet(YearMemories group) async {
    final deleted = <String>{};
    await showAppSheet<void>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      barrierColor: context.c.scrim,
      builder: (_) => FractionallySizedBox(
        heightFactor: 0.92,
        child: _YearMemoriesSheet(
          group: group,
          month: widget.month,
          day: widget.day,
          today: _today,
          deleted: deleted,
          onCommit: widget.onCommit,
        ),
      ),
    );
    if (deleted.isNotEmpty && mounted) {
      await _load();
    }
  }

  void _openViewer(List<MediaItem> items, int index, int year) {
    Navigator.of(context).push<void>(
      PreviewRoute(
        builder: (_) =>
            MediaPager(items: items, initial: index, heroPrefix: 'past-$year'),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    if (_loading) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CircularProgressIndicator(color: c.accentDeep, strokeWidth: 2.4),
            const SizedBox(height: 12),
            Text(
              '正在翻阅 ${widget.month}月${widget.day}日 的时光',
              style: AppText.sub(c),
            ),
          ],
        ),
      );
    }

    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.history_toggle_off_rounded, size: 42, color: c.danger),
              const SizedBox(height: 12),
              Text(
                '读取往年回忆失败',
                style: AppText.h1Small(c).copyWith(fontSize: 19),
              ),
              const SizedBox(height: 14),
              FilledButton(
                onPressed: _load,
                style: FilledButton.styleFrom(
                  backgroundColor: c.accent,
                  foregroundColor: c.accentText,
                ),
                child: const Text('重试'),
              ),
            ],
          ),
        ),
      );
    }

    if (_groups.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 78,
                height: 78,
                decoration: BoxDecoration(
                  color: c.accent.withValues(alpha: 0.14),
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  Icons.auto_stories_outlined,
                  size: 36,
                  color: c.accentDeep,
                ),
              ),
              const SizedBox(height: 18),
              Text(
                '${widget.month}月${widget.day}日 还没有回忆',
                style: AppText.h1Small(c).copyWith(fontSize: 20),
              ),
              const SizedBox(height: 8),
              Text(
                '点右上角切换前一天或后一天，\n翻翻其他日子的那年今日吧',
                textAlign: TextAlign.center,
                style: AppText.sub(c),
              ),
              if (!_isToday) ...[
                const SizedBox(height: 18),
                TextButton(
                  onPressed: () => widget.onPickDate(_today.month, _today.day),
                  child: Text(
                    '回到今天',
                    style: TextStyle(
                      color: c.accentDeep,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      );
    }

    final bottom = MediaQuery.paddingOf(context).bottom;
    return RefreshIndicator(
      onRefresh: _load,
      child: AnimatedSwitcher(
        duration: const Duration(milliseconds: 220),
        switchInCurve: Curves.easeOutCubic,
        child: ListView.builder(
          key: ValueKey('${widget.month}-${widget.day}'),
          physics: const AlwaysScrollableScrollPhysics(),
          padding: EdgeInsets.fromLTRB(18, 6, 18, bottom + 108),
          itemCount: _groups.length,
          itemBuilder: (context, index) {
            final group = _groups[index];
            return _YearTimelineSection(
              group: group,
              today: _today,
              isTodayDate: _isToday,
              isFirst: index == 0,
              isLast: index == _groups.length - 1,
              onOpenYear: () => _openYearSheet(group),
              onTapItem: (i) => _openViewer(group.items, i, group.year),
            );
          },
        ),
      ),
    );
  }
}

class _YearTimelineSection extends StatelessWidget {
  const _YearTimelineSection({
    required this.group,
    required this.today,
    required this.isTodayDate,
    required this.isFirst,
    required this.isLast,
    required this.onOpenYear,
    required this.onTapItem,
  });

  final YearMemories group;
  final DateTime today;
  final bool isTodayDate;
  final bool isFirst;
  final bool isLast;
  final VoidCallback onOpenYear;
  final ValueChanged<int> onTapItem;

  String _countLabel() => [
    if (group.photos > 0) '${group.photos} 张照片',
    if (group.videos > 0) '${group.videos} 段视频',
  ].join(' · ');

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final dark = context.isDark;
    final isCurrentYear = group.year == today.year;
    final isTodayCard = isCurrentYear && isTodayDate;
    final diffYears = today.year - group.year;
    final subtitle = isTodayCard
        ? '今天拍摄 · ${_countLabel()}'
        : diffYears > 0
        ? '$diffYears年前 · ${_countLabel()}'
        : '今年 · ${_countLabel()}';

    final railColor = c.ink3.withValues(alpha: dark ? 0.28 : 0.22);

    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // 左侧贯穿时间轴轨道与节点圆点
          SizedBox(
            width: 24,
            child: Column(
              children: [
                SizedBox(
                  height: 10,
                  child: isFirst
                      ? null
                      : Center(child: Container(width: 1.8, color: railColor)),
                ),
                _TimelineDot(highlight: isTodayCard, colors: c, dark: dark),
                Expanded(
                  child: isLast
                      ? const SizedBox.shrink()
                      : Center(child: Container(width: 1.8, color: railColor)),
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          // 右侧年份标题 + 智能拼图卡片
          Expanded(
            child: Padding(
              padding: EdgeInsets.only(bottom: isLast ? 8 : 26),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  InkWell(
                    borderRadius: BorderRadius.circular(14),
                    onTap: onOpenYear,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        vertical: 2,
                        horizontal: 2,
                      ),
                      child: Row(
                        children: [
                          Text(
                            isTodayCard ? '今天' : '${group.year}',
                            style: AppText.num(
                              TextStyle(
                                fontSize: 22,
                                fontWeight: FontWeight.w900,
                                color: c.ink,
                                height: 1.15,
                              ),
                            ),
                          ),
                          if (isTodayCard) ...[
                            const SizedBox(width: 8),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 2.5,
                              ),
                              decoration: BoxDecoration(
                                color: c.accent.withValues(
                                  alpha: dark ? 0.22 : 0.30,
                                ),
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Text(
                                '${group.year}',
                                style: AppText.num(
                                  TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w800,
                                    color: dark ? c.accent : c.accentDeep,
                                  ),
                                ),
                              ),
                            ),
                          ],
                          const Spacer(),
                          AppChevron(
                            direction: AppChevronDirection.right,
                            size: 16,
                            color: c.ink3,
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 3),
                  Padding(
                    padding: const EdgeInsets.only(left: 2),
                    child: Text(
                      subtitle,
                      style: AppText.sub(c)
                          .copyWith(fontSize: 13, fontWeight: FontWeight.w500),
                    ),
                  ),
                  const SizedBox(height: 11),
                  _MemoryCollage(
                    items: group.items,
                    year: group.year,
                    onTapItem: onTapItem,
                    onTapMore: onOpenYear,
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _TimelineDot extends StatelessWidget {
  const _TimelineDot({
    required this.highlight,
    required this.colors,
    required this.dark,
  });

  final bool highlight;
  final AppColors colors;
  final bool dark;

  @override
  Widget build(BuildContext context) {
    if (highlight) {
      return Container(
        width: 18,
        height: 18,
        decoration: BoxDecoration(
          color: colors.accent.withValues(alpha: dark ? 0.30 : 0.36),
          shape: BoxShape.circle,
        ),
        alignment: Alignment.center,
        child: Container(
          width: 9,
          height: 9,
          decoration: BoxDecoration(
            color: dark ? colors.accent : colors.accentDeep,
            shape: BoxShape.circle,
          ),
        ),
      );
    }
    return Container(
      width: 14,
      height: 14,
      decoration: BoxDecoration(
        color: colors.glass,
        shape: BoxShape.circle,
        border: Border.all(
          color: colors.ink3.withValues(alpha: 0.45),
          width: 2.2,
        ),
      ),
      alignment: Alignment.center,
      child: Container(
        width: 4,
        height: 4,
        decoration: BoxDecoration(color: colors.ink2, shape: BoxShape.circle),
      ),
    );
  }
}

/// 智能杂志拼图：1 张宽幅 / 2 张双列 / 3+ 张左大右二 + 右下 "+N" 角标
class _MemoryCollage extends StatelessWidget {
  const _MemoryCollage({
    required this.items,
    required this.year,
    required this.onTapItem,
    required this.onTapMore,
  });

  final List<MediaItem> items;
  final int year;
  final ValueChanged<int> onTapItem;
  final VoidCallback onTapMore;

  Widget _tile(
    BuildContext context,
    int index, {
    int? moreCount,
    int thumbSize = 480,
  }) {
    final item = items[index];
    return GestureDetector(
      onTap: moreCount != null ? onTapMore : () => onTapItem(index),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(16),
        child: Stack(
          fit: StackFit.expand,
          children: [
            MediaThumb(
              item: item,
              size: thumbSize,
              heroTag: 'past-$year-${item.id}',
            ),
            if (moreCount != null)
              ColoredBox(
                color: Colors.black.withValues(alpha: 0.48),
                child: Center(
                  child: Text(
                    '+$moreCount',
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 22,
                      fontWeight: FontWeight.w900,
                      fontFeatures: AppText.tnum,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final thumbLarge = DeviceProfile.px(context.sw * 0.65, cap: 760);
    final thumbSmall = DeviceProfile.px(context.sw * 0.36, cap: 460);

    Widget frame(Widget child) => DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(18),
        boxShadow: [
          BoxShadow(
            color: c.shadow.withValues(alpha: 0.14),
            blurRadius: 16,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: child,
    );

    if (items.length == 1) {
      return frame(
        AspectRatio(
          aspectRatio: 16 / 10,
          child: _tile(context, 0, thumbSize: thumbLarge),
        ),
      );
    }

    if (items.length == 2) {
      return frame(
        SizedBox(
          height: 196,
          child: Row(
            children: [
              Expanded(child: _tile(context, 0, thumbSize: thumbSmall)),
              const SizedBox(width: 7),
              Expanded(child: _tile(context, 1, thumbSize: thumbSmall)),
            ],
          ),
        ),
      );
    }

    final extra = items.length - 3;
    return frame(
      SizedBox(
        height: 226,
        child: Row(
          children: [
            Expanded(flex: 56, child: _tile(context, 0, thumbSize: thumbLarge)),
            const SizedBox(width: 7),
            Expanded(
              flex: 44,
              child: Column(
                children: [
                  Expanded(child: _tile(context, 1, thumbSize: thumbSmall)),
                  const SizedBox(height: 7),
                  Expanded(
                    child: _tile(
                      context,
                      2,
                      moreCount: extra > 0 ? extra : null,
                      thumbSize: thumbSmall,
                    ),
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

/// 顶部日期胶囊：`< 12月26日 >`，支持左右切天与点击快选月日
class DayStepperPill extends StatelessWidget {
  const DayStepperPill({
    super.key,
    required this.month,
    required this.day,
    required this.onStep,
    required this.onTapDate,
  });

  final int month;
  final int day;
  final ValueChanged<int> onStep;
  final VoidCallback onTapDate;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final dark = context.isDark;
    return Container(
      decoration: BoxDecoration(
        color: dark ? c.popover : Colors.white.withValues(alpha: 0.88),
        borderRadius: BorderRadius.circular(99),
        border: Border.all(color: c.glassLine),
        boxShadow: [
          BoxShadow(
            color: c.shadow.withValues(alpha: 0.14),
            blurRadius: 10,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            tooltip: '前一天',
            onPressed: () => onStep(-1),
            icon: AppChevron(
              direction: AppChevronDirection.left,
              size: 16,
              color: c.ink2,
            ),
            constraints: const BoxConstraints.tightFor(width: 34, height: 34),
            padding: EdgeInsets.zero,
          ),
          InkWell(
            borderRadius: BorderRadius.circular(16),
            onTap: onTapDate,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
              child: Text(
                '$month月$day日',
                style: AppText.num(
                  TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w800,
                    color: c.ink,
                  ),
                ),
              ),
            ),
          ),
          IconButton(
            tooltip: '后一天',
            onPressed: () => onStep(1),
            icon: AppChevron(
              direction: AppChevronDirection.right,
              size: 16,
              color: c.ink2,
            ),
            constraints: const BoxConstraints.tightFor(width: 34, height: 34),
            padding: EdgeInsets.zero,
          ),
        ],
      ),
    );
  }
}

/// 轻量的月/日选择弹窗（用于「往年」快速跳到任意月日，如生日、纪念日、国庆等）
Future<(int, int)?> showMonthDaySheet(
  BuildContext context, {
  required int initialMonth,
  required int initialDay,
}) {
  return showAppSheet<(int, int)>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    barrierColor: context.c.scrim,
    builder: (_) =>
        _MonthDaySheet(initialMonth: initialMonth, initialDay: initialDay),
  );
}

class _MonthDaySheet extends StatefulWidget {
  const _MonthDaySheet({required this.initialMonth, required this.initialDay});

  final int initialMonth;
  final int initialDay;

  @override
  State<_MonthDaySheet> createState() => _MonthDaySheetState();
}

class _MonthDaySheetState extends State<_MonthDaySheet> {
  late int _month = widget.initialMonth;
  late int _day = widget.initialDay;

  int get _daysInMonth => DateUtils.getDaysInMonth(2024, _month); // 含 2 月 29 日

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final today = DateTime.now();
    return SafeArea(
      top: false,
      child: Container(
        margin: const EdgeInsets.fromLTRB(12, 0, 12, 12),
        padding: const EdgeInsets.fromLTRB(18, 10, 18, 18),
        decoration: BoxDecoration(
          color: context.isDark ? c.sheet : c.glass,
          borderRadius: BorderRadius.circular(28),
          border: Border.all(color: c.rim),
          boxShadow: [
            BoxShadow(
              color: c.shadow,
              blurRadius: 26,
              offset: const Offset(0, 10),
            ),
          ],
        ),
        child: SingleChildScrollView(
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
                    child: Text(
                      '选择往年日期 · $_month月$_day日',
                      style: AppText.num(
                        AppText.h1Small(c).copyWith(fontSize: 18.5),
                      ),
                    ),
                  ),
                  TextButton(
                    onPressed: () =>
                        Navigator.pop(context, (today.month, today.day)),
                    child: Text(
                      '今天',
                      style: TextStyle(
                        color: c.accentDeep,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              SizedBox(
                height: 36,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: 12,
                  separatorBuilder: (_, _) => const SizedBox(width: 7),
                  itemBuilder: (_, i) {
                    final m = i + 1;
                    final active = m == _month;
                    return Material(
                      color: active
                          ? c.accent
                          : (context.isDark ? c.popover : c.paper2),
                      borderRadius: BorderRadius.circular(12),
                      clipBehavior: Clip.antiAlias,
                      child: InkWell(
                        onTap: () {
                          if (Preference.haptics.read(context)) {
                            HapticFeedback.selectionClick();
                          }
                          setState(() {
                            _month = m;
                            if (_day > _daysInMonth) _day = _daysInMonth;
                          });
                        },
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 13),
                          child: Center(
                            child: Text(
                              '$m月',
                              style: AppText.num(
                                TextStyle(
                                  fontSize: 13.5,
                                  fontWeight: active
                                      ? FontWeight.w800
                                      : FontWeight.w600,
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
              GridView.builder(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 7,
                  mainAxisSpacing: 6,
                  crossAxisSpacing: 6,
                ),
                itemCount: _daysInMonth,
                itemBuilder: (_, i) {
                  final d = i + 1;
                  final active = d == _day;
                  return Material(
                    color: active
                        ? c.accent
                        : (context.isDark
                              ? c.popover
                              : c.paper2.withValues(alpha: 0.7)),
                    borderRadius: BorderRadius.circular(11),
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      onTap: () {
                        if (Preference.haptics.read(context)) {
                          HapticFeedback.selectionClick();
                        }
                        setState(() => _day = d);
                      },
                      child: Center(
                        child: Text(
                          '$d',
                          style: AppText.num(
                            TextStyle(
                              fontSize: 13.5,
                              fontWeight: active
                                  ? FontWeight.w800
                                  : FontWeight.w500,
                              color: active ? c.accentText : c.ink,
                            ),
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),
              const SizedBox(height: 14),
              FilledButton(
                onPressed: () => Navigator.pop(context, (_month, _day)),
                style: FilledButton.styleFrom(
                  backgroundColor: c.accent,
                  foregroundColor: c.accentText,
                  minimumSize: const Size(0, 46),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(15),
                  ),
                ),
                child: Text(
                  '查看 $_month 月 $_day 日的往年回忆',
                  style: const TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 15,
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

/// 某年某日回忆详情底部弹窗：支持瀑布流浏览 + 一键滑卡整理
class _YearMemoriesSheet extends StatefulWidget {
  const _YearMemoriesSheet({
    required this.group,
    required this.month,
    required this.day,
    required this.today,
    required this.deleted,
    this.onCommit,
  });

  final YearMemories group;
  final int month;
  final int day;
  final DateTime today;
  final Set<String> deleted;
  final Future<int> Function(List<String>)? onCommit;

  @override
  State<_YearMemoriesSheet> createState() => _YearMemoriesSheetState();
}

class _YearMemoriesSheetState extends State<_YearMemoriesSheet> {
  AlbumLayout _layout = AlbumLayout();
  late List<MediaItem> _items;
  bool _opening = false;

  @override
  void initState() {
    super.initState();
    _sync();
  }

  void _sync() {
    _items = widget.group.items
        .where((i) => !widget.deleted.contains(i.id))
        .toList(growable: false);
    _layout = AlbumLayout();
  }

  String get _title => '${widget.group.year}年 ${widget.month}月${widget.day}日';

  Future<void> _review() async {
    final library = context.getInheritedWidgetOfExactType<PreviewLibrary>();
    if (_opening || _items.isEmpty || library == null) return;
    _opening = true;
    final before = widget.deleted.length;
    try {
      if (!library.trash.isLoaded) await library.trash.load();
      if (!mounted) return;
      await Navigator.of(context).push<void>(
        MaterialPageRoute(
          fullscreenDialog: true,
          builder: (_) => JourneyReview(
            title: _title,
            items: _items,
            library: library,
            deleted: widget.deleted,
            onCommit: widget.onCommit,
          ),
        ),
      );
      if (mounted && before != widget.deleted.length) {
        setState(_sync);
      }
    } finally {
      _opening = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final bottom = MediaQuery.paddingOf(context).bottom;
    final diff = widget.today.year - widget.group.year;
    final sub = diff <= 0
        ? '${_items.length} 条回忆'
        : '$diff年前  ·  ${_items.length} 条回忆';

    return Material(
      color: c.sheet,
      clipBehavior: Clip.antiAlias,
      shape: c.sheetShape(30),
      elevation: context.isDark ? 14 : 0,
      shadowColor: c.shadow,
      child: Column(
        children: [
          const SizedBox(height: 10),
          Container(
            width: 40,
            height: 4,
            decoration: BoxDecoration(
              color: c.ink3.withValues(alpha: 0.45),
              borderRadius: BorderRadius.circular(99),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 14, 12),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _title,
                        style: AppText.num(
                          AppText.h1Small(c).copyWith(fontSize: 22),
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(sub, style: AppText.sub(c)),
                    ],
                  ),
                ),
                if (_items.isNotEmpty &&
                    context.getInheritedWidgetOfExactType<PreviewLibrary>() !=
                        null)
                  FilledButton.tonalIcon(
                    onPressed: _review,
                    icon: const Icon(Icons.style_outlined, size: 18),
                    label: const Text('整理'),
                    style: FilledButton.styleFrom(
                      backgroundColor: c.accent.withValues(alpha: 0.25),
                      foregroundColor: c.accentDeep,
                    ),
                  ),
                const SizedBox(width: 4),
                IconButton(
                  tooltip: '关闭',
                  onPressed: () => Navigator.pop(context),
                  icon: Icon(Icons.close_rounded, color: c.ink2),
                ),
              ],
            ),
          ),
          Expanded(
            child: _items.isEmpty
                ? Center(child: Text('这一天的回忆已整理完', style: AppText.sub(c)))
                : LayoutBuilder(
                    builder: (context, box) {
                      const margin = 15.0;
                      final width =
                          (box.maxWidth - margin * 2 - AlbumLayout.gap) / 2;
                      return CustomScrollView(
                        primary: false,
                        slivers: [
                          SliverPadding(
                            padding: EdgeInsets.fromLTRB(
                              margin,
                              2,
                              margin,
                              bottom + 24,
                            ),
                            sliver: SliverGrid.builder(
                              gridDelegate: AlbumGridDelegate(_layout, _items),
                              itemCount: _items.length,
                              addAutomaticKeepAlives: false,
                              itemBuilder: (context, index) {
                                final item = _items[index];
                                return GestureDetector(
                                  onTap: () => Navigator.of(context).push<void>(
                                    PreviewRoute(
                                      builder: (_) => MediaPager(
                                        items: _items,
                                        initial: index,
                                        heroPrefix:
                                            'past-sheet-${widget.group.year}',
                                      ),
                                    ),
                                  ),
                                  child: ClipRRect(
                                    borderRadius: BorderRadius.circular(16),
                                    child: MediaThumb(
                                      item: item,
                                      size: DeviceProfile.px(width, cap: 720),
                                      heroTag:
                                          'past-sheet-${widget.group.year}-${item.id}',
                                      priority: () => _layout.priority(index),
                                    ),
                                  ),
                                );
                              },
                            ),
                          ),
                        ],
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}
