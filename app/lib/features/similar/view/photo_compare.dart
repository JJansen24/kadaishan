import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_theme.dart';
import '../../../data/models/media_item.dart';
import '../../../data/repositories/review_catalog.dart';
import '../../../data/services/photo_detail.dart';
import '../../../data/services/smart_review.dart';
import '../../../widgets/media_thumb.dart';

/// 只返回保留项。关闭或取消确认都不会改动原先的勾选。
class PhotoCompare extends StatefulWidget {
  const PhotoCompare({super.key, required this.items});
  final List<MediaItem> items;
  @override
  State<PhotoCompare> createState() => _PhotoCompareState();
}

class _PhotoCompareState extends State<PhotoCompare> {
  SmartScan? _scan;
  String? _advice;

  Future<void> _pickBest() async {
    if (_scan != null) return;
    final scan = SmartScan();
    setState(() {
      _scan = scan;
      _advice = null;
    });
    try {
      final rows = widget.items.map((m) => CatalogEntry(m)).toList();
      final values = <String, String>{};
      await scan.read(rows, values, cached: true, progress: (_, _) {});
      if (!mounted) return;
      final missing = rows.where((e) => !values.containsKey(e.id)).toList();
      if (missing.isNotEmpty) {
        await scan.read(
          missing,
          values,
          cached: false,
          qualityOnly: true,
          progress: (_, _) {},
        );
      }
      if (!mounted) return;
      final best = PhotoAssessment.bestOf(widget.items, values);
      if (best != null) {
        _zoom.value = Matrix4.identity();
        _pick(best.index);
        _advice =
            '第 ${best.index + 1} 张 · 画质参考 ${best.score} 分 · ${best.reason}';
      }
    } catch (_) {
      // 读取失败时仍可以手动比较。
    } finally {
      if (mounted) {
        setState(() {
          _scan = null;
          _advice ??= '部分照片未能读取，请手动对比。';
        });
      }
    }
  }

  final _zoom = TransformationController();
  final _pair = [0, 1];
  int _active = 1;
  int _run = 0;
  final _scores = <int, double?>{};

  @override
  void initState() {
    super.initState();
    _measure();
  }

  Future<void> _measure() async {
    final run = ++_run;
    final ids = _pair.where((i) => !_scores.containsKey(i)).toList();
    if (ids.isEmpty) return;
    final scores = await measureDetails([for (final i in ids) widget.items[i]]);
    if (!mounted || run != _run) return;
    setState(() => _scores.addAll(Map.fromIterables(ids, scores)));
  }

  @override
  void dispose() {
    unawaited(_scan?.stop());
    _zoom.dispose();
    super.dispose();
  }

  void _pick(int index) {
    final side = _pair.indexOf(index);
    if (side >= 0) {
      setState(() => _active = side);
    } else {
      setState(() => _pair[_active] = index);
      _measure();
    }
  }

  String _reason(int index, int other) {
    final a = widget.items[index], b = widget.items[other];
    final x = _scores[index], y = _scores[other];
    if (x != null && y != null && x > y * 1.45 + 15) return '细节更清晰';
    if (a.width * a.height > b.width * b.height) return '分辨率更高';
    return '${a.width} × ${a.height}';
  }

  Widget _pane(int side) {
    final index = _pair[side];
    final item = widget.items[index];
    final active = _active == side;
    final accent = context.c.accent;
    return Expanded(
      child: GestureDetector(
        onTap: () => setState(() => _active = side),
        child: Container(
          clipBehavior: Clip.antiAlias,
          foregroundDecoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
              color: active ? accent : Colors.white24,
              width: active ? 1.8 : 1,
            ),
          ),
          decoration: BoxDecoration(
            color: const Color(0xff151515),
            borderRadius: BorderRadius.circular(18),
          ),
          child: Stack(
            fit: StackFit.expand,
            children: [
              InteractiveViewer(
                transformationController: _zoom,
                maxScale: 6,
                child: MediaThumb(
                  key: ValueKey(item.id),
                  item: item,
                  size: MediaViewSize.fullscreen(context),
                  fit: BoxFit.contain,
                ),
              ),
              Positioned(
                left: 10,
                top: 10,
                child: IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: const Color(0xa6000000),
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 5,
                      ),
                      child: Text(
                        '${index + 1}  ·  ${_reason(index, _pair[1 - side])}',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              Positioned(
                right: 10,
                bottom: 8,
                child: FilledButton.icon(
                  style: FilledButton.styleFrom(
                    backgroundColor: Colors.white,
                    foregroundColor: Colors.black,
                  ),
                  onPressed: () => Navigator.pop(context, item.id),
                  icon: const Icon(Icons.check_rounded, size: 17),
                  label: const Text('就留这张'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final multiple = widget.items.length > 2;
    final landscape = context.sw > context.sh;
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        centerTitle: true,
        title: const Text(
          '对比细节',
          style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
        ),
        actions: [
          TextButton(
            onPressed: _scan == null ? _pickBest : null,
            style: TextButton.styleFrom(
              foregroundColor: c.accent,
              disabledForegroundColor: Colors.white70,
              minimumSize: const Size(44, 44),
              padding: const EdgeInsets.symmetric(horizontal: 4),
            ),
            child: Text(_scan == null ? '帮我挑' : '分析中'),
          ),
          IconButton(
            tooltip: '还原缩放',
            icon: const Icon(Icons.fit_screen_rounded),
            onPressed: () => _zoom.value = Matrix4.identity(),
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Column(
            children: [
              if (_advice != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Text(
                    _advice!,
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: Colors.white70, fontSize: 13),
                  ),
                ),
              Expanded(
                child: Flex(
                  direction: landscape ? Axis.horizontal : Axis.vertical,
                  children: [
                    _pane(0),
                    const SizedBox(width: 8, height: 8),
                    _pane(1),
                  ],
                ),
              ),
              if (multiple)
                SizedBox(
                  height: 66,
                  child: ListView.separated(
                    padding: const EdgeInsets.symmetric(vertical: 9),
                    scrollDirection: Axis.horizontal,
                    itemCount: widget.items.length,
                    separatorBuilder: (_, _) => const SizedBox(width: 7),
                    itemBuilder: (_, i) => GestureDetector(
                      onTap: () => _pick(i),
                      child: Container(
                        width: 48,
                        clipBehavior: Clip.antiAlias,
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(10),
                        ),
                        foregroundDecoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            width: 2,
                            color: _pair[_active] == i
                                ? c.accent
                                : _pair.contains(i)
                                ? Colors.white
                                : Colors.transparent,
                          ),
                        ),
                        child: MediaThumb(item: widget.items[i], size: 160),
                      ),
                    ),
                  ),
                ),
              if (context.sh > 360)
                Padding(
                  padding: EdgeInsets.symmetric(vertical: multiple ? 5 : 14),
                  child: Text(
                    multiple ? '双指同步缩放 · 点缩略图替换高亮画面' : '双指同步缩放，拖动画面对比细节',
                    style: const TextStyle(color: Colors.white70, fontSize: 12),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
