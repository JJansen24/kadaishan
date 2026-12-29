import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../widgets/drag_dismiss.dart';
import '../../../core/theme/app_theme.dart';
import '../../../data/models/media_item.dart';
import '../../../data/services/media_permission_service.dart';
import '../../../data/repositories/review_catalog.dart';
import '../../../data/repositories/review_protection.dart';
import '../../../data/repositories/progress_store.dart';
import '../../../widgets/app_toast.dart';
import '../../../widgets/media_thumb.dart';
import '../../footprint/widgets/journey_review.dart';
import '../../trash/view/trash_bin_page.dart';
import '../../viewer/preview_actions.dart';
import '../organize_controller.dart';
import '../../../data/services/smart_review.dart';
import '../../../data/services/cleanup_plan.dart';
import 'smart_panel.dart';
import 'review_grid.dart';
import 'rule_editor.dart';
import '../../../data/repositories/review_index.dart';
import '../../../data/services/review_rules.dart';

class EfficientPage extends StatefulWidget {
  const EfficientPage({
    super.key,
    required this.controller,
    this.startSmart = false,
  });
  final bool startSmart;
  final OrganizeController controller;
  @override
  State<EfficientPage> createState() => _EfficientPageState();
}

class _EfficientPageState extends State<EfficientPage> {
  OrganizeController get ctrl => widget.controller;
  List<CatalogEntry> _entries = [];
  ReviewCatalog? _data;
  Set<String> _folders = {};
  int _run = 0, _read = 0;
  int _released = 0;
  late Arrivals _new;
  int _snapshot = 0;
  List<ReviewRule> _rules = [];
  final _matches = <String, ReviewBucket>{};
  bool _savingRule = false;
  bool _error = false;
  late bool _smart = widget.startSmart;
  String? _last;
  int? _expandedYear;
  final _search = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  static const _lastKey = 'efficient_last_filter';
  @override
  void initState() {
    super.initState();
    _load();
  }

  // 只读取元数据；完整访问且媒体库支持增量时复用本地索引。
  Future<void> _load({bool refresh = true}) async {
    final run = ++_run;
    if (refresh) {
      setState(() {
        _read = 0;
        _error = false;
        _data = null;
        _entries = [];
      });
    }
    try {
      if (refresh) {
        final snapshot = DateTime.now().millisecondsSinceEpoch ~/ 1000;
        final entries = await ReviewIndex().read(
          fullAccess: ctrl.access == MediaAccess.granted,
          onProgress: (count) {
            if (!mounted || run != _run) return false;
            if (count > 0 && count % 2400 == 0) setState(() => _read = count);
            return true;
          },
        );
        if (!mounted || run != _run) return;
        _entries = entries;
        _snapshot = snapshot;
      }
      final prefs = await SharedPreferences.getInstance();
      final favorites = (await FavoriteStore.load()).toSet();
      final folders = await ReviewProtection.albums();
      if (!mounted || run != _run) return;
      _last = prefs.getString(_lastKey);
      _released = const ProgressStore().cleanup(prefs).bytes;
      _folders = folders;
      final next = ReviewCatalog(
        _entries,
        favorites: favorites,
        protectedAlbums: folders,
        reviewed: ctrl.reviewed,
        pending: ctrl.trash.contains,
        now: DateTime.now(),
      );
      final now = DateTime.now();
      _new = Arrivals(
        next,
        Arrivals.since(prefs, now),
        now.millisecondsSinceEpoch ~/ 1000,
      );
      _rules = ReviewRule.load(prefs);
      _matches.clear();
      setState(() {
        _data = next;
        _error = false;
      });
    } catch (_) {
      if (mounted && run == _run) setState(() => _error = true);
    }
  }

  Future<void> _bin() async {
    final rev = ctrl.trash.revision;
    await Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (_) =>
            TrashBinPage(trash: ctrl.trash, onCommit: ctrl.commitDelete),
      ),
    );
    if (mounted && rev != ctrl.trash.revision) {
      ctrl.reconcileTrash();
      await _load();
    }
  }

  Future<void> _cards(List<CatalogEntry> entries, {bool timed = false}) async {
    final library = context.getInheritedWidgetOfExactType<PreviewLibrary>();
    if (library == null || entries.isEmpty) return;
    await Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (_) => JourneyReview(
          title: timed ? '整理 3 分钟' : '逐张整理',
          timed: timed,
          items: [for (final e in entries) e.item],
          library: library,
          deleted: {},
          onCommit: null,
          onReviewed: ctrl.recordSuggestion,
        ),
      ),
    );
  }

  Future<void> _startGoal(CleanupGoal goal) async {
    final data = _data!;
    MatchResult? copies;
    if (goal == CleanupGoal.space && data.candidates.isNotEmpty) {
      final check = await showAppSheet<bool>(
        context: context,
        shape: context.c.sheetShape(26),
        builder: (ctx) => SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(22),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('想腾出 1 GB 空间？', style: AppText.h1Small(ctx.c)),
                const SizedBox(height: 10),
                Text(
                  '可以先挑大文件、旧截图和录屏。也可以在本机核对重复文件，只列出内容一致的多余副本。视频较多时核对会久一些。',
                  style: AppText.sub(ctx.c),
                ),
                const SizedBox(height: 18),
                FilledButton(
                  onPressed: () => Navigator.pop(ctx, false),
                  child: const Text('直接挑选'),
                ),
                OutlinedButton(
                  onPressed: () => Navigator.pop(ctx, true),
                  child: const Text('先核对重复文件'),
                ),
              ],
            ),
          ),
        ),
      );
      if (!mounted || check == null) return;
      if (check) {
        copies = await showAppSheet<MatchResult>(
          context: context,
          shape: context.c.sheetShape(26),
          builder: (_) => _ScanSheet(data: data, duplicate: true),
        );
        if (!mounted || copies == null) return;
      }
    }
    final plan = CleanupPlan(goal, data, now: DateTime.now(), copies: copies);
    if (plan.entries.isEmpty) {
      showAppToast(
        context,
        goal == CleanupGoal.recent
            ? '最近 30 天新增的内容都整理好了'
            : '暂时没有合适的项目，收藏和保护相簿已跳过',
      );
      return;
    }
    if (goal == CleanupGoal.timed) {
      await _cards(plan.entries, timed: true);
    } else {
      final openBin = await Navigator.push<bool>(
        context,
        MaterialPageRoute(
          builder: (_) => ReviewGrid(
            controller: ctrl,
            title: goal.title,
            entries: plan.entries,
            onCards: _cards,
            plan: plan,
            hints: plan.reasons,
          ),
        ),
      );
      if (!mounted) return;
      ctrl.reconcileTrash();
      if (openBin == true) {
        await _bin();
        if (mounted) await _load(refresh: false);
        return;
      }
    }
    if (mounted) await _load(refresh: false);
  }

  Future<void> _suggestion(
    ReviewBucket bucket,
    SmartPlan plan,
    SuggestionKind? kind,
  ) async {
    final prefs = ReviewPreferences(await SharedPreferences.getInstance());
    if (!mounted) return;
    await _open(
      bucket,
      matches: kind == SuggestionKind.similar ? plan.similar : null,
      hints: plan.hints,
      reason: kind?.reason ?? '每类最多 4 项。按住滑选或点图预览，没有预先勾选。',
    );
    if (!mounted) return;
    var handled = 0;
    final kept = <SuggestionKind, int>{}, marked = <SuggestionKind, int>{};
    for (final e in bucket.entries) {
      if (ctrl.reviewed(e.id) || ctrl.trash.contains(e.id)) handled++;
      final k = plan.kinds[e.id]!;
      if (ctrl.trash.contains(e.id)) {
        marked[k] = (marked[k] ?? 0) + 1;
      } else if (ctrl.seenIds.contains(e.id)) {
        kept[k] = (kept[k] ?? 0) + 1;
      }
    }
    if (kind == null) {
      await prefs.recordToday(
        DateTime.now(),
        handled,
        offered: bucket.entries.length,
      );
    }
    for (final k in {...kept.keys, ...marked.keys}) {
      await prefs.feedback(k, kept: kept[k] ?? 0, marked: marked[k] ?? 0);
    }
    if (mounted) await _load(refresh: false);
  }

  Future<void> _open(
    ReviewBucket bucket, {
    MatchResult? matches,
    Map<String, String>? hints,
    String? reason,
  }) async {
    if (bucket.entries.isEmpty) return;
    final prefs = await SharedPreferences.getInstance();
    final temporary = bucket.key == 'temporary';
    if (matches == null && hints == null && !temporary) {
      await prefs.setString(_lastKey, bucket.key);
    }
    if (!mounted) return;
    await Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (_) => ReviewGrid(
          controller: ctrl,
          title: bucket.title,
          entries: bucket.entries,
          largest: bucket.key == 'videos' || bucket.key == 'smart.large',
          resumeKey: matches == null && !temporary ? bucket.key : null,
          preferences: prefs,
          matches: matches,
          hints: hints,
          reason: reason,
          onCards: _cards,
        ),
      ),
    );
    if (mounted && hints == null) {
      await _load(refresh: false);
      if (mounted &&
          !_error &&
          bucket.key == 'arrivals' &&
          _new.bucket.total == 0) {
        await Arrivals.completed(prefs, _snapshot);
        if (mounted) showAppToast(context, '这批新增内容整理好了');
      }
    }
  }

  Future<void> _scan(bool duplicate) async {
    final data = _data!;
    final result = await showAppSheet<MatchResult>(
      context: context,
      shape: context.c.sheetShape(26),
      builder: (_) => _ScanSheet(data: data, duplicate: duplicate),
    );
    if (!mounted || result == null) return;
    if (result.entries.isEmpty) {
      showAppToast(
        context,
        '未发现${duplicate ? "重复文件" : "疑似模糊照片"}${result.skipped > 0 ? "，跳过 ${result.skipped} 项" : ""}',
      );
      return;
    }
    final bucket = ReviewBucket('scan', duplicate ? '重复文件' : '可能模糊的照片');
    for (final e in result.entries) {
      bucket.add(e, false);
    }
    await _open(bucket, matches: result);
  }

  Future<void> _protect(String id) async {
    final changed = Set.of(_folders);
    if (!changed.remove(id)) changed.add(id);
    try {
      await ReviewProtection.saveAlbums(changed);
      if (mounted) await _load(refresh: false);
    } catch (_) {
      if (mounted) {
        showAppToast(context, '未能保存相簿保护', tone: AppToastTone.error);
      }
    }
  }

  Widget _row(
    ReviewBucket b,
    IconData icon, {
    int? year,
    int? month,
    String? album,
  }) {
    final c = context.c;
    final n = b.entries.length;
    final protected = _folders.contains(album);
    return ListTile(
      onTap: n == 0 ? null : () => _open(b),
      contentPadding: EdgeInsets.only(
        left: month != null ? 26 : 16,
        right: 12,
        top: 2,
        bottom: 2,
      ),
      leading: month != null
          ? null
          : album != null && n > 0
          ? ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: SizedBox.square(
                dimension: 42,
                child: MediaThumb(item: b.entries.first.item, size: 144),
              ),
            )
          : Icon(
              protected ? Icons.shield_outlined : icon,
              color: n == 0 ? c.ink3 : c.positive,
            ),
      title: Text(
        month != null ? '$month 月' : b.title,
        overflow: TextOverflow.ellipsis,
        maxLines: 1,
        style: TextStyle(
          fontWeight: FontWeight.w500,
          fontSize: month != null ? 15 : 16,
          color: c.ink,
        ),
      ),
      subtitle: Text(
        protected
            ? '已保护'
            : year != null || month != null
            ? '已处理 ${b.reviewed} / ${b.total} 项'
            : '$n 项待整理',
        style: AppText.sub(c),
      ),
      trailing: album == null
          ? Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  n == 0
                      ? (year != null || month != null ? '已完成' : '暂无')
                      : formatBytes(b.bytes),
                  style: TextStyle(fontSize: 13, color: c.ink2),
                ),
                if (year != null && year > 1970)
                  TextButton(
                    style: TextButton.styleFrom(
                      minimumSize: const Size(60, 46),
                      foregroundColor: c.accentDeep,
                      padding: const EdgeInsets.only(left: 8),
                    ),
                    onPressed: () => setState(() {
                      _expandedYear = _expandedYear == year ? null : year;
                    }),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(_expandedYear == year ? '收起' : '按月'),
                        AnimatedRotation(
                          turns: _expandedYear == year ? .5 : 0,
                          duration: const Duration(milliseconds: 180),
                          child: const Icon(
                            Icons.keyboard_arrow_down_rounded,
                            size: 18,
                          ),
                        ),
                      ],
                    ),
                  )
                else if (n > 0)
                  Icon(Icons.chevron_right_rounded, color: c.ink3, size: 20),
              ],
            )
          : IconButton(
              onPressed: () => _protect(album),
              tooltip: protected ? '取消相簿保护' : '保护此相簿',
              icon: Icon(
                protected ? Icons.shield_rounded : Icons.shield_outlined,
                color: protected ? c.positive : c.ink3,
              ),
            ),
    );
  }

  Widget _panel(List<Widget> children) => Card(
    elevation: 0,
    margin: EdgeInsets.zero,
    color: context.c.glass,
    clipBehavior: Clip.antiAlias,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(20),
      side: BorderSide(color: context.c.glassLine, width: .7),
    ),
    child: Column(
      children: [
        for (final (i, child) in children.indexed) ...[
          if (i > 0)
            Divider(
              height: 1,
              thickness: .6,
              indent: 56,
              endIndent: 16,
              color: context.c.glassLine,
            ),
          child,
        ],
      ],
    ),
  );

  Widget _title(String text, {String? detail}) => Padding(
    padding: const EdgeInsets.fromLTRB(4, 30, 4, 12),
    child: Row(
      children: [
        Expanded(
          child: Semantics(
            header: true,
            child: Text(
              text,
              style: TextStyle(
                color: context.c.ink,
                fontSize: 20,
                height: 1.25,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
        ),
        if (detail != null) Text(detail, style: AppText.sub(context.c)),
      ],
    ),
  );

  Widget _year(ReviewCatalog data, int year) {
    final months = data.months[year];
    final expanded = year == _expandedYear && months != null;
    return Column(
      children: [
        _row(data.years[year]!, Icons.calendar_month_outlined, year: year),
        AnimatedSize(
          duration: MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
          alignment: Alignment.topCenter,
          child: expanded
              ? Material(
                  color: context.c.paper2,
                  child: Column(
                    children: [
                      for (int m = 12; m >= 1; m--)
                        if (months[m] case final group?)
                          _row(group, Icons.date_range_outlined, month: m),
                    ],
                  ),
                )
              : const SizedBox(width: double.infinity),
        ),
      ],
    );
  }

  Widget _albumSearch() {
    final c = context.c;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: TextField(
        controller: _search,
        onChanged: (value) => setState(() => _query = value),
        textInputAction: TextInputAction.search,
        onTapOutside: (_) => FocusScope.of(context).unfocus(),
        decoration: InputDecoration(
          hintText: '搜索相簿',
          hintStyle: TextStyle(color: c.ink3, fontSize: 15),
          filled: true,
          fillColor: c.glass,
          contentPadding: const EdgeInsets.symmetric(vertical: 12),
          prefixIcon: Icon(Icons.search_rounded, color: c.ink2),
          suffixIcon: _query.isEmpty
              ? null
              : IconButton(
                  tooltip: '清空搜索',
                  icon: const Icon(Icons.cancel_rounded, size: 19),
                  onPressed: () {
                    _search.clear();
                    setState(() => _query = '');
                  },
                ),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(15),
            borderSide: BorderSide.none,
          ),
        ),
      ),
    );
  }

  Future<void> _editRule([ReviewRule? old]) async {
    if (_savingRule) return;
    final result = await Navigator.push<RuleResult>(
      context,
      MaterialPageRoute(
        builder: (_) => RuleEditor(data: _data!, initial: old),
      ),
    );
    if (!mounted || result == null) return;
    final rule = result.rule;
    if (result.action == RuleAction.view) {
      await _open(rule.match(_data!, DateTime.now(), temporary: true));
      return;
    }
    _savingRule = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final next = List.of(_rules);
      if (result.action == RuleAction.remove) {
        next.removeWhere((r) => r.id == rule.id);
      } else if (old == null) {
        next.insert(0, rule);
      } else {
        next[next.indexWhere((r) => r.id == rule.id)] = rule;
      }
      if (!await ReviewRule.save(prefs, next)) throw StateError('未保存');
      if (!mounted) return;
      setState(() {
        _rules = next;
        _matches.remove(rule.id);
      });
      showAppToast(
        context,
        result.action == RuleAction.remove ? '已删除规则' : '已保存，下次点规则就能整理',
      );
    } catch (_) {
      if (mounted) {
        showAppToast(context, '规则未能保存，请重试', tone: AppToastTone.warning);
      }
    } finally {
      _savingRule = false;
    }
  }

  ReviewBucket _matchRule(ReviewRule rule, ReviewCatalog data) =>
      _matches.putIfAbsent(rule.id, () => rule.match(data, DateTime.now()));

  Widget _ruleRow(ReviewRule rule, ReviewCatalog data) {
    final c = context.c;
    final bucket = _matchRule(rule, data);
    final detail = rule.describe(data);
    final count = bucket.total == 0
        ? '暂无匹配'
        : '${bucket.total} 项 · ${formatBytes(bucket.bytes)}';
    return ListTile(
      onTap: bucket.total > 0 ? () => _open(bucket) : () => _editRule(rule),
      leading: Icon(Icons.tune_rounded, color: c.positive),
      title: Text(bucket.title, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text(
        rule.name.isEmpty ? count : '$detail · $count',
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: AppText.sub(c),
      ),
      trailing: IconButton(
        tooltip: '编辑规则',
        onPressed: () => _editRule(rule),
        icon: const Icon(Icons.more_horiz_rounded),
      ),
    );
  }

  Widget _arrivals() {
    final c = context.c;
    final bucket = _new.bucket;
    final date = DateTime.fromMillisecondsSinceEpoch(_new.sinceSeconds * 1000);
    final now = DateTime.now();
    final from = DateUtils.isSameDay(now, date)
        ? '今天新增'
        : '${date.month} 月 ${date.day} 日以来';
    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: Material(
        color: c.popover,
        borderRadius: BorderRadius.circular(18),
        child: InkWell(
          onTap: () => _open(bucket, reason: '按加入相册的时间统计，未处理的内容下次还能接着看。'),
          borderRadius: BorderRadius.circular(18),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Icon(
                      Icons.auto_awesome_motion_outlined,
                      size: 18,
                      color: c.positive,
                    ),
                    const SizedBox(width: 7),
                    Expanded(
                      child: Text(
                        '新增 ${bucket.total} 项待整理',
                        style: TextStyle(
                          fontSize: 16,
                          color: c.ink,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    Text(
                      '现在整理',
                      style: TextStyle(
                        fontSize: 13,
                        color: c.positive,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    Icon(
                      Icons.chevron_right_rounded,
                      color: c.positive,
                      size: 18,
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(_new.summary, style: AppText.sub(c)),
                const SizedBox(height: 3),
                Text(
                  '$from · 共 ${formatBytes(bucket.bytes)}',
                  style: AppText.sub(c),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _overview(ReviewCatalog data) {
    final c = context.c;
    final all = data.all;
    final resume = data.buckets
        .followedBy(_rules.map((rule) => _matchRule(rule, data)))
        .where((b) => b.key == _last && b.entries.isNotEmpty)
        .firstOrNull;
    final years = data.years.keys.toList()..sort((a, b) => b.compareTo(a));
    final albums = data.findAlbums(_query);
    final fraction = all.total == 0 ? 0.0 : all.reviewed / all.total;
    final amount = data.candidates.values.fold<int>(0, (s, g) => s + g.length);
    final pending = ctrl.trash.totalBytes;
    final limited = ctrl.access == MediaAccess.limited;
    final sections = <Widget>[
      if (limited)
        ListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('仅统计已授权的项目'),
          trailing: TextButton(
            onPressed: () async {
              await ctrl.repo.permission.presentLimited();
              if (mounted) await _load();
            },
            child: const Text('选择更多'),
          ),
        ),
      Container(
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(26),
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              Color.alphaBlend(c.accent.withValues(alpha: .26), c.sheet),
              c.sheet,
            ],
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    '已整理或保护  ${all.reviewed} / ${all.total} 项',
                    style: AppText.sub(c),
                  ),
                ),
                Text(
                  '${(fraction * 100).floor()}%',
                  style: TextStyle(
                    color: c.positive,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 13),
            LinearProgressIndicator(
              value: fraction,
              color: c.accentDeep,
              backgroundColor: c.ink.withValues(alpha: .08),
              minHeight: 7,
              borderRadius: BorderRadius.circular(8),
            ),
            const SizedBox(height: 20),
            Row(
              children: [
                Expanded(
                  child: Text(
                    '还有 ${all.entries.length} 项待整理',
                    style: AppText.h1Small(c),
                  ),
                ),
                TextButton(
                  onPressed: all.entries.isEmpty ? null : () => _open(all),
                  child: const Text('批量整理'),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              '累计释放 ${formatBytes(_released)}  ·  待删箱约 ${formatBytes(pending)}',
              style: AppText.sub(c),
            ),
            if (_new.bucket.total > 0) _arrivals(),
            const SizedBox(height: 16),
            Text(
              '按目标整理',
              style: TextStyle(
                color: c.ink2,
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 9),
            Row(
              children: [
                for (final goal in CleanupGoal.values) ...[
                  if (goal != CleanupGoal.space) const SizedBox(width: 7),
                  Expanded(
                    child: Material(
                      color: c.popover,
                      borderRadius: BorderRadius.circular(16),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(16),
                        onTap: all.entries.isEmpty
                            ? null
                            : () => _startGoal(goal),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            vertical: 12,
                            horizontal: 4,
                          ),
                          child: Column(
                            children: [
                              Icon(
                                switch (goal) {
                                  CleanupGoal.space => Icons.storage_rounded,
                                  CleanupGoal.timed => Icons.timer_outlined,
                                  CleanupGoal.recent =>
                                    Icons.date_range_rounded,
                                },
                                color: all.entries.isEmpty
                                    ? c.ink3
                                    : c.positive,
                                size: 23,
                              ),
                              const SizedBox(height: 7),
                              FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Text(
                                  goal.title,
                                  style: TextStyle(
                                    color: c.ink,
                                    fontSize: 13,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ],
            ),
            if (resume != null && resume != all)
              TextButton(
                onPressed: () => _open(resume),
                child: Text(
                  '继续上次 · ${resume.title}  ›',
                  overflow: TextOverflow.ellipsis,
                ),
              ),
          ],
        ),
      ),
      Padding(
        padding: const EdgeInsets.only(top: 12, bottom: 4),
        child: Row(
          children: [
            Expanded(
              child: Padding(
                padding: const EdgeInsets.only(left: 4),
                child: Text(
                  '我的规则',
                  style: AppText.h1Small(c).copyWith(fontSize: 19),
                ),
              ),
            ),
            TextButton.icon(
              onPressed: () => _editRule(),
              icon: const Icon(Icons.add_rounded, size: 18),
              label: const Text('新建规则'),
            ),
          ],
        ),
      ),
      if (_rules.isNotEmpty)
        _panel([for (final rule in _rules) _ruleRow(rule, data)])
      else
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Text('把常用的相簿、时间、类型和大小组合保存下来。', style: AppText.sub(c)),
        ),
      _title('优先整理'),
      _panel([
        _row(data.recent, Icons.new_releases_outlined),
        _row(data.videos, Icons.video_library_outlined),
        ListTile(
          onTap: amount == 0 ? null : () => _scan(true),
          leading: Icon(Icons.file_copy_outlined, color: c.positive),
          title: const Text(
            '重复文件',
            style: TextStyle(fontWeight: FontWeight.w500),
          ),
          subtitle: Text(
            amount == 0 ? '没有同大小的候选' : '按内容核对 $amount 个候选，含视频',
            style: AppText.sub(c),
          ),
          trailing: const Icon(Icons.chevron_right_rounded),
        ),
        _row(data.screenshots, Icons.screenshot_rounded),
        _row(data.recordings, Icons.videocam_outlined),
        ListTile(
          onTap: data.soft.isEmpty ? null : () => _scan(false),
          leading: Icon(Icons.blur_on_rounded, color: c.positive),
          title: const Text(
            '可能模糊的照片',
            style: TextStyle(fontWeight: FontWeight.w500),
          ),
          subtitle: Text(
            '按需检查 ${data.soft.length} 张待整理照片',
            style: AppText.sub(c),
          ),
          trailing: const Icon(Icons.chevron_right_rounded),
        ),
      ]),
      Padding(
        padding: const EdgeInsets.fromLTRB(6, 10, 6, 0),
        child: Text(
          '大视频超过 200 MB，旧截图早于 30 天，旧录屏早于 90 天。分类可能重叠，容量仅表示文件大小。',
          style: AppText.sub(c),
        ),
      ),
      if (years.isNotEmpty) ...[
        _title('按年份', detail: '点年份查看全年'),
        _panel([for (final year in years) _year(data, year)]),
      ],
      if (data.albums.isNotEmpty) ...[
        _title('按相簿', detail: '点盾牌保护相簿'),
        _albumSearch(),
        if (albums.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 28),
            child: Text(
              '没找到这个相簿，换个名字试试',
              textAlign: TextAlign.center,
              style: AppText.sub(c),
            ),
          ),
      ],
    ];
    return RefreshIndicator(
      onRefresh: _load,
      child: CustomScrollView(
        key: const PageStorageKey('efficient'),
        physics: const AlwaysScrollableScrollPhysics(),
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        slivers: [
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 42),
            sliver: SliverMainAxisGroup(
              slivers: [
                SliverList.list(children: sections),
                SliverList.builder(
                  itemCount: albums.length,
                  itemBuilder: (context, index) {
                    final entry = albums[index];
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: _panel([
                        _row(
                          entry.value,
                          Icons.folder_outlined,
                          album: entry.key,
                        ),
                      ]),
                    );
                  },
                ),
                if (albums.isNotEmpty)
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(6, 2, 6, 12),
                      child: Text(
                        '点盾牌保护相簿。翻篇收藏和受保护的相簿会跳过专项整理与相似推荐。',
                        style: AppText.sub(c),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_smart || widget.startSmart,
    onPopInvokedWithResult: (didPop, _) {
      if (!didPop && _smart && !widget.startSmart) {
        setState(() => _smart = false);
      }
    },
    child: Scaffold(
      backgroundColor: context.c.paper,
      appBar: AppBar(
        title: Text(
          _smart ? '智能建议' : '高效整理',
          style: AppText.h1Small(context.c),
        ),
        leading: _smart && !widget.startSmart
            ? BackButton(onPressed: () => setState(() => _smart = false))
            : null,
        actions: [
          if (!_smart)
            TextButton.icon(
              icon: const Icon(Icons.auto_awesome_rounded, size: 17),
              label: const Text('智能建议'),
              onPressed: _data == null
                  ? null
                  : () => setState(() => _smart = true),
            ),
          IconButton(
            onPressed: _data == null ? null : _bin,
            tooltip: '待删箱',
            icon: Badge(
              isLabelVisible: ctrl.trash.count > 0,
              label: Text('${ctrl.trash.count}'),
              child: const Icon(Icons.delete_outline_rounded),
            ),
          ),
          const SizedBox(width: 10),
        ],
      ),
      body: SafeArea(
        top: false,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 660),
            child: _error
                ? TextButton(onPressed: _load, child: const Text('读取失败，点此重试'))
                : _data == null
                ? Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const CircularProgressIndicator(),
                      const SizedBox(height: 16),
                      Text('正在读取相册 · $_read 项'),
                    ],
                  )
                : _smart
                ? SmartPanel(data: _data!, open: _suggestion, refresh: _load)
                : _overview(_data!),
          ),
        ),
      ),
    ),
  );
}

class _ScanSheet extends StatefulWidget {
  const _ScanSheet({required this.data, required this.duplicate});
  final ReviewCatalog data;
  final bool duplicate;
  @override
  State<_ScanSheet> createState() => _ScanSheetState();
}

class _ScanSheetState extends State<_ScanSheet> {
  final scan = CatalogScan();
  int _done = 0, _total = 0;
  bool _failed = false, _finished = false;
  final _clock = Stopwatch()..start();
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _run();
    });
  }

  bool _leaving = false;
  int _found = 0;
  void _progress(int done, int total) {
    if (!mounted || _leaving) return;
    final firstMatch = _found == 0 && scan.result.entries.isNotEmpty;
    if (!firstMatch &&
        _total > 0 &&
        _clock.elapsedMilliseconds < 120 &&
        done < total) {
      return;
    }
    _clock.reset();
    setState(() {
      _found = scan.result.entries.length;
      _done = done;
      _total = total;
    });
  }

  void _showPartial() {
    if (_leaving || _finished || scan.result.entries.isEmpty) return;
    _leaving = true;
    scan.result.partial = true;
    unawaited(scan.cancel());
    Navigator.pop(context, scan.result);
  }

  Future<void> _run() async {
    try {
      await (widget.duplicate ? scan.copies : scan.blur)(
        widget.data,
        _progress,
      );
      if (_leaving || scan.cancelled) return;
      _finished = true;
      if (mounted && ModalRoute.isCurrentOf(context) == true) {
        Navigator.pop(context, scan.result);
      }
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  @override
  void dispose() {
    if (!_finished) unawaited(scan.cancel());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SafeArea(
    child: SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            _failed
                ? '检查未完成'
                : widget.duplicate
                ? '核对重复文件'
                : '检查照片清晰度',
            style: AppText.h1Small(context.c),
          ),
          const SizedBox(height: 14),
          if (!_failed)
            LinearProgressIndicator(value: _total == 0 ? null : _done / _total),
          const SizedBox(height: 12),
          Text(
            _failed
                ? '请检查相册权限后重试。'
                : '${_total == 0 ? "正在读取候选文件" : "已检查 $_done / $_total 项"} · 仅本机处理，不会删除原件。',
            style: AppText.sub(context.c),
          ),
          const SizedBox(height: 14),
          if (!widget.duplicate && scan.reused > 0)
            Text('其中 ${scan.reused} 张沿用上次结果', style: AppText.sub(context.c)),
          if (!widget.duplicate && _found > 0) ...[
            const SizedBox(height: 12),
            FilledButton(
              onPressed: _showPartial,
              child: Text('先看已找到的 $_found 张'),
            ),
            const SizedBox(height: 6),
            Text('本次检查会暂停，下次接着查。', style: AppText.sub(context.c)),
          ],
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(_failed ? '关闭' : '取消检查'),
          ),
        ],
      ),
    ),
  );
}
