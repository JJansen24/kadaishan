import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../widgets/drag_dismiss.dart';
import '../../../core/theme/app_theme.dart';
import '../../../data/models/media_item.dart';
import '../../../data/repositories/review_catalog.dart';
import '../../../data/services/smart_review.dart';
import '../../../widgets/media_thumb.dart';

class SmartPanel extends StatefulWidget {
  const SmartPanel({
    super.key,
    required this.data,
    required this.open,
    required this.refresh,
  });
  final ReviewCatalog data;
  final Future<void> Function(ReviewBucket, SmartPlan, SuggestionKind?) open;
  final Future<void> Function() refresh;
  @override
  State<SmartPanel> createState() => _SmartPanelState();
}

class _SmartPanelState extends State<SmartPanel> with WidgetsBindingObserver {
  final _values = <String, String>{};
  SmartScan? _scan;
  SmartPlan? _plan;
  ReviewPreferences? _prefs;
  bool _loading = true, _failed = false, _unknown = false;
  int _total = 0, _checked = 0, _skipped = 0;
  List<CatalogEntry> _pool = [];
  bool get _busy => _scan != null && !_loading;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
  }

  @override
  void didUpdateWidget(SmartPanel old) {
    super.didUpdateWidget(old);
    if (old.data != widget.data) {
      _stop();
      _values.clear();
      _load();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused && _busy) _pause();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _stop();
    super.dispose();
  }

  void _stop() {
    unawaited(_scan?.stop());
    _scan = null;
  }

  void _compose() {
    _unknown = _values.values.any((s) => s.endsWith('|unknown'));
    _plan = SmartPlan(widget.data, _values, _prefs!, DateTime.now());
    _checked = _values.length;
  }

  Future<void> _load() async {
    final scan = _scan = SmartScan();
    _loading = true;
    _plan = null;
    _failed = false;
    _skipped = 0;
    _pool = widget.data.all.entries.where(SmartScan.eligible).toList();
    _total = _pool.length;
    final prefs = await SharedPreferences.getInstance();
    if (!mounted || scan != _scan) return;
    _prefs = ReviewPreferences(prefs);
    try {
      await scan.read(_pool, _values, cached: true, progress: (_, _) {});
    } catch (_) {
      if (scan == _scan) _failed = true;
    }
    if (!mounted || scan != _scan) return;
    _scan = null;
    _loading = false;
    setState(_compose);
  }

  Future<void> _start() async {
    if (_scan != null) return;
    final todo = _pool.where((e) => !_values.containsKey(e.id)).toList();
    if (todo.isEmpty) return;
    final scan = _scan = SmartScan();
    final before = _values.length;
    final clock = Stopwatch()..start();
    var nextPlan = 3;
    setState(() {
      _failed = false;
      _skipped = 0;
    });
    try {
      await scan.read(
        todo,
        _values,
        cached: false,
        progress: (done, skipped) {
          if (!mounted || scan != _scan) return;
          if (ModalRoute.isCurrentOf(context) != true) {
            _pause();
            return;
          }
          if (clock.elapsedMilliseconds < 200 && done > 3) return;
          clock.reset();
          setState(() {
            _skipped = skipped;
            if (done >= nextPlan) {
              _compose();
              nextPlan = done + (done ~/ 2).clamp(120, 5000);
            }
            _checked = before + done;
          });
        },
      );
    } catch (_) {
      if (scan == _scan) _failed = true;
    }
    if (!mounted || scan != _scan) return;
    _scan = null;
    _skipped = todo.length - (_values.length - before);
    setState(_compose);
  }

  void _pause() {
    if (!_busy) return;
    _stop();
    setState(_compose);
  }

  void _open(SuggestionKind? kind) {
    if (_loading) return;
    _pause();
    final plan = _plan!;
    final bucket = kind == null ? plan.daily : plan.buckets[kind];
    if (bucket != null && bucket.entries.isNotEmpty) {
      widget.open(bucket, plan, kind);
    }
  }

  Future<void> _feedback(SuggestionKind kind) async {
    _pause();
    final prefs = _prefs!;
    final quiet = prefs.quiet(kind, DateTime.now());
    final option = await showAppSheet<bool>(
      context: context,
      shape: context.c.sheetShape(24),
      isScrollControlled: true,
      useSafeArea: true,
      builder: (context) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(22),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(kind.title, style: AppText.h1Small(context.c)),
              const SizedBox(height: 12),
              Text(
                kind.reason,
                style: TextStyle(
                  color: context.c.ink2,
                  fontSize: 16,
                  height: 1.5,
                ),
              ),
              const SizedBox(height: 20),
              if (!kind.manual) ...[
                Text(
                  quiet ? '恢复后会重新参与每日排序。' : '七天内不放进今日建议，仍可手动查看。',
                  style: AppText.sub(context.c),
                ),
                const SizedBox(height: 12),
                FilledButton(
                  onPressed: () => Navigator.pop(context, true),
                  child: Text(quiet ? '恢复推荐' : '少推荐这类'),
                ),
              ] else
                Text('这类内容只供你主动查看，不放进今日建议。', style: AppText.sub(context.c)),
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('知道了'),
              ),
            ],
          ),
        ),
      ),
    );
    if (option != true) return;
    await prefs.snooze(kind, quiet ? null : DateTime.now());
    if (mounted) setState(_compose);
  }

  Future<void> _settings() async {
    _pause();
    final prefs = _prefs!;
    await showAppSheet<void>(
      context: context,
      shape: context.c.sheetShape(24),
      isScrollControlled: true,
      useSafeArea: true,
      builder: (context) => StatefulBuilder(
        builder: (context, update) => SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(22),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('推荐偏好', style: AppText.h1Small(context.c)),
                SwitchListTile.adaptive(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('根据我的选择调整顺序'),
                  value: prefs.learning,
                  onChanged: (v) async {
                    await prefs.enable(v);
                    if (context.mounted) update(() {});
                  },
                ),
                Text(
                  '在智能建议里常保留的类别会往后排，常选入待删的会提前。只在手机上记录类别偏好，不自动勾选。关闭后按默认顺序展示。',
                  style: AppText.sub(context.c),
                ),
                const SizedBox(height: 16),
                Text(
                  '最近 7 天的照片和视频不会放进今日建议。翻篇收藏、已处理项目和受保护的相簿会跳过分析。',
                  style: AppText.sub(context.c),
                ),
                const SizedBox(height: 16),
                TextButton(
                  onPressed: () async {
                    await prefs.reset();
                    if (context.mounted) Navigator.pop(context);
                  },
                  child: const Text('重置排序和少推荐记录'),
                ),
                FilledButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('完成'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (mounted) setState(_compose);
  }

  Widget _today(SmartPlan plan) {
    final c = context.c;
    final items = plan.daily.entries;
    final n = items.length;
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(24),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Color.alphaBlend(c.accent.withValues(alpha: .22), c.glass),
            c.glass,
          ],
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(Icons.auto_awesome_rounded, color: c.accentDeep, size: 19),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  plan.handled > 0 ? '今天已整理 ${plan.handled} 项' : '今日建议',
                  style: TextStyle(color: c.ink, fontWeight: FontWeight.w600),
                ),
              ),
              IconButton(
                onPressed: _settings,
                icon: const Icon(Icons.tune_rounded),
                tooltip: '推荐偏好',
              ),
            ],
          ),
          Text(n > 0 ? '先看看这 $n 项' : '今天先到这里', style: AppText.h1Small(c)),
          const SizedBox(height: 6),
          Text(
            n > 0
                ? '共 ${formatBytes(plan.daily.bytes)} · 只看一周前的内容，去留由你决定。'
                : plan.handled >= plan.goal
                ? '今日建议已完成。想继续的话，可以按分类慢慢挑。'
                : '暂时没有需要优先查看的内容。',
            style: AppText.sub(c),
          ),
          if (n > 0) ...[
            const SizedBox(height: 16),
            Row(
              children: [
                for (final (i, e) in items.take(4).indexed) ...[
                  if (i > 0) const SizedBox(width: 6),
                  Expanded(
                    child: GestureDetector(
                      onTap: () => _open(null),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(13),
                        child: AspectRatio(
                          aspectRatio: n == 1
                              ? 2.6
                              : n == 2
                              ? 1.4
                              : 1,
                          child: MediaThumb(
                            item: e.item,
                            size: n == 1 ? 600 : 245,
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: () => _open(null),
              child: const Text('开始挑选'),
            ),
          ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final plan = _plan;
    if (plan == null) {
      return const Center(child: CircularProgressIndicator());
    }
    final c = context.c;
    final complete = !_loading && !_busy && _checked >= _total;
    return RefreshIndicator(
      onRefresh: () async {
        _stop();
        await widget.refresh();
      },
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 40),
        children: [
          _today(plan),
          if (_total > 0) ...[
            const SizedBox(height: 14),
            Container(
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(
                color: c.glass,
                borderRadius: BorderRadius.circular(20),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    _failed
                        ? '检查中断，已保留进度'
                        : complete
                        ? '本机检查完成'
                        : _busy
                        ? '正在检查 · $_checked / $_total'
                        : '检查照片和视频',
                    style: TextStyle(
                      color: c.ink,
                      fontWeight: FontWeight.w700,
                      fontSize: 17,
                    ),
                  ),
                  const SizedBox(height: 8),
                  if (_busy) ...[
                    LinearProgressIndicator(
                      value: _checked / _total,
                      color: c.accentDeep,
                      borderRadius: BorderRadius.circular(5),
                    ),
                    const SizedBox(height: 8),
                  ],
                  Text(
                    _busy
                        ? '随时可以暂停，点开已有结果也会暂停。'
                        : complete
                        ? '已检查 $_total 项。下次只需检查新增和有变化的文件。'
                        : '已检查 $_checked / $_total 项。查找过暗画面、二维码和相似视频，也会把猫狗照片单独放好。全部在本机完成。',
                    style: AppText.sub(c),
                  ),
                  if (_skipped > 0)
                    Text('$_skipped 项暂时读不到，稍后可以重试。', style: AppText.sub(c)),
                  if (_unknown) Text('本次有照片未能完成猫狗识别。', style: AppText.sub(c)),
                  if (!complete) ...[
                    const SizedBox(height: 12),
                    OutlinedButton(
                      onPressed: _busy ? _pause : _start,
                      child: Text(
                        _busy
                            ? '暂停检查'
                            : _checked > 0
                            ? '继续检查'
                            : '开始本机检查',
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
          if (plan.order.isNotEmpty) ...[
            const SizedBox(height: 26),
            Row(
              children: [
                Expanded(
                  child: Text(
                    '分类查看',
                    style: TextStyle(
                      color: c.ink,
                      fontSize: 20,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                Text('点 ⓘ 了解原因', style: AppText.sub(c)),
              ],
            ),
            const SizedBox(height: 12),
            Material(
              color: c.glass,
              clipBehavior: Clip.antiAlias,
              borderRadius: BorderRadius.circular(20),
              child: Column(
                children: [
                  for (final (i, k) in plan.order.indexed) ...[
                    if (i > 0)
                      Divider(height: 1, color: c.glassLine, indent: 72),
                    _category(k, plan.buckets[k]!),
                  ],
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(10),
              child: Text(
                '分类可能有误，尤其是聊天与付款截图。请预览核对。显示的容量是文件总大小。',
                style: AppText.sub(c),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _category(SuggestionKind kind, ReviewBucket bucket) {
    final c = context.c;
    final quiet = _prefs!.quiet(kind, DateTime.now());
    return ListTile(
      contentPadding: const EdgeInsets.fromLTRB(14, 4, 6, 4),
      leading: ClipRRect(
        borderRadius: BorderRadius.circular(11),
        child: SizedBox.square(
          dimension: 46,
          child: MediaThumb(item: bucket.entries.first.item, size: 144),
        ),
      ),
      title: Text(
        kind.title,
        style: TextStyle(color: c.ink, fontWeight: FontWeight.w600),
      ),
      subtitle: Text(
        '${bucket.entries.length} 项 · ${formatBytes(bucket.bytes)}${quiet
            ? " · 已暂停"
            : kind.manual
            ? " · 仅查看分类"
            : ""}',
        style: AppText.sub(c),
      ),
      onTap: () => _open(kind),
      trailing: IconButton(
        tooltip: '${kind.title}的推荐原因',
        onPressed: () => _feedback(kind),
        icon: Icon(Icons.info_outline_rounded, color: c.ink3, size: 21),
      ),
    );
  }
}
