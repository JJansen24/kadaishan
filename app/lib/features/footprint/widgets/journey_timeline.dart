import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../../core/device_profile.dart';
import '../../../core/theme/app_theme.dart';
import '../../../data/models/media_item.dart';
import '../../../data/repositories/footprint_repository.dart';
import '../../../widgets/media_filter_bar.dart';
import '../../../widgets/media_thumb.dart';
import '../../albums/view/album_layout.dart';
import '../../viewer/media_viewer_page.dart';

const _seals = {
  '北京': '京',
  '天津': '津',
  '河北': '冀',
  '山西': '晋',
  '内蒙古': '蒙',
  '辽宁': '辽',
  '吉林': '吉',
  '黑龙江': '黑',
  '上海': '沪',
  '江苏': '苏',
  '浙江': '浙',
  '安徽': '皖',
  '福建': '闽',
  '江西': '赣',
  '山东': '鲁',
  '河南': '豫',
  '湖北': '鄂',
  '湖南': '湘',
  '广东': '粤',
  '广西': '桂',
  '海南': '琼',
  '重庆': '渝',
  '四川': '川',
  '贵州': '黔',
  '云南': '滇',
  '西藏': '藏',
  '陕西': '陕',
  '甘肃': '甘',
  '青海': '青',
  '宁夏': '宁',
  '新疆': '新',
  '台湾': '台',
  '香港': '港',
  '澳门': '澳',
};
const _inks = [
  Color(0xff137864),
  Color(0xffae5037),
  Color(0xff356caa),
  Color(0xff865581),
  Color(0xff8d6625),
];

String _month(DateTime date) =>
    '${date.year}.${date.month.toString().padLeft(2, '0')}';
String _count(FootprintRegion r) => [
  if (r.photos > 0) '${r.photos} 张照片',
  if (r.videos > 0) '${r.videos} 段视频',
].join('  ·  ');

class JourneyTimeline extends StatelessWidget {
  const JourneyTimeline({
    super.key,
    required this.regions,
    required this.onRefresh,
  });
  final List<FootprintRegion> regions;
  final Future<void> Function() onRefresh;
  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return RefreshIndicator(
      onRefresh: onRefresh,
      child: ListView.builder(
        key: const PageStorageKey('footprints'),
        physics: const AlwaysScrollableScrollPhysics(),
        itemCount: regions.length + 1,
        padding: const EdgeInsets.symmetric(vertical: 10),
        itemBuilder: (context, index) {
          if (index == regions.length) {
            return Padding(
              padding: const EdgeInsets.only(bottom: 22),
              child: Center(
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.flight_land_rounded, size: 18, color: c.ink2),
                    const SizedBox(width: 8),
                    Text(
                      '旅程始于 ${_month(regions.last.firstVisit)}',
                      style: AppText.sub(c),
                    ),
                  ],
                ),
              ),
            );
          }
          final region = regions[index];
          return _Stop(
            index: index,
            region: region,
            last: index == regions.length - 1,
          );
        },
      ),
    );
  }
}

class _Stop extends StatelessWidget {
  const _Stop({required this.index, required this.region, required this.last});
  final int index;
  final FootprintRegion region;
  final bool last;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final right = index.isOdd;
    final ink = context.isDark
        ? Color.lerp(_inks[index % _inks.length], Colors.white, .55)!
        : _inks[index % _inks.length];
    final covers = region.coverItems;
    final single = covers.length == 1;
    final first = _month(region.firstVisit);
    final lastMonth = _month(region.lastVisit);
    final period = first == lastMonth ? first : '$first — $lastMonth';
    void open() => Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => _VisitPage(region: region)),
    );
    return Semantics(
      button: true,
      label: '查看${region.name}的全部回忆',
      child: GestureDetector(
        onTap: open,
        behavior: HitTestBehavior.opaque,
        child: LayoutBuilder(
          builder: (context, box) {
            final w = box.maxWidth;
            final scale = (w / 400).clamp(.78, 1.24);
            final seal = 99 * scale;
            final h = scale * 345;
            final primaryWidth = w * (single ? .65 : .56);
            final primaryHeight = h * .49;
            final inset = .083 * w;
            return SizedBox(
              height: h,
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  if (!last)
                    Positioned.fill(
                      child: CustomPaint(painter: _Thread(ink, right)),
                    ),
                  Positioned(
                    left: right ? w * .45 : inset,
                    right: right ? inset : w * .45,
                    top: 13 * scale,
                    height: h * .345,
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: right
                          ? Alignment.centerRight
                          : Alignment.centerLeft,
                      child: Column(
                        crossAxisAlignment: right
                            ? CrossAxisAlignment.end
                            : CrossAxisAlignment.start,
                        children: [
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.place_rounded,
                                color: ink,
                                size: 14 * scale,
                              ),
                              const SizedBox(width: 3),
                              Text(
                                '第 ${(index + 1).toString().padLeft(2, '0')} 站',
                                style: TextStyle(
                                  color: ink,
                                  fontWeight: FontWeight.w700,
                                  fontSize: 12 * scale,
                                  letterSpacing: 1,
                                ),
                              ),
                            ],
                          ),
                          SizedBox(height: 3 * scale),
                          Text(
                            region.name,
                            style: TextStyle(
                              color: c.ink,
                              fontSize:
                                  (region.name.length > 4 ? 21 : 36) * scale,
                              height: 1.19,
                              fontWeight: FontWeight.w900,
                              letterSpacing: 1,
                            ),
                          ),
                          SizedBox(height: 5 * scale),
                          Text(
                            _count(region),
                            style: TextStyle(
                              fontSize: 14 * scale,
                              fontWeight: FontWeight.w700,
                              color: c.ink2,
                            ),
                          ),
                          SizedBox(height: 3 * scale),
                          Text(
                            period,
                            style: TextStyle(
                              color: ink,
                              fontSize: 12 * scale,
                              fontWeight: FontWeight.w600,
                              fontFeatures: AppText.tnum,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  Positioned(
                    top: 18 * scale,
                    left: right ? inset * 1.3 : null,
                    right: right ? null : inset * 1.3,
                    child: Transform.rotate(
                      angle: right ? -.18 : .16,
                      child: SizedBox.square(
                        dimension: seal,
                        child: CustomPaint(
                          painter: _SealPainter(ink),
                          child: Center(
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    _seals[region.name] ?? '游',
                                    style: TextStyle(
                                      color: ink,
                                      fontSize: 37 * scale,
                                      height: 1.15,
                                      fontWeight: FontWeight.w900,
                                    ),
                                  ),
                                  Text(
                                    '${region.lastVisit.year}',
                                    style: TextStyle(
                                      color: ink,
                                      fontSize: 10 * scale,
                                      height: 1.2,
                                      fontWeight: FontWeight.w800,
                                      letterSpacing: 2,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  Positioned(
                    top: h * .422,
                    left: right ? inset : null,
                    right: right ? null : inset,
                    width: primaryWidth,
                    height: primaryHeight,
                    child: _Print(
                      item: covers.first,
                      caption: region.captions[covers.first.id]!,
                      angle: right ? -.068 : .068,
                      logicalWidth: primaryWidth,
                    ),
                  ),
                  if (!single)
                    Positioned(
                      top: h * .407,
                      left: right ? null : inset,
                      right: right ? inset : null,
                      width: w * .33,
                      height: h * .384,
                      child: _Print(
                        item: covers[1],
                        caption: region.captions[covers[1].id]!,
                        angle: right ? .10 : -.10,
                        logicalWidth: w * .33,
                      ),
                    ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}

class _Print extends StatelessWidget {
  const _Print({
    required this.item,
    required this.caption,
    required this.angle,
    required this.logicalWidth,
  });
  final MediaItem item;
  final String caption;
  final double angle, logicalWidth;

  @override
  Widget build(BuildContext context) => Transform.rotate(
    angle: angle,
    child: DecoratedBox(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        boxShadow: const [
          BoxShadow(
            color: Color(0x22052E32),
            blurRadius: 16,
            offset: Offset(1, 7),
          ),
          BoxShadow(color: Color(0x12052E32), blurRadius: 2),
        ],
      ),
      child: Padding(
        padding: const EdgeInsets.all(5),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(15),
          child: Stack(
            fit: StackFit.expand,
            children: [
              MediaThumb(
                item: item,
                size: DeviceProfile.px(logicalWidth, cap: 780),
                showVideoBadge: false,
              ),
              if (item.isVideo)
                const Center(
                  child: CircleAvatar(
                    radius: 18,
                    backgroundColor: Colors.black45,
                    child: Icon(Icons.play_arrow_rounded, color: Colors.white),
                  ),
                ),
              Positioned(
                left: 8,
                bottom: 8,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: Colors.black54,
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 9,
                      vertical: 4,
                    ),
                    child: Text(
                      caption,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

class _SealPainter extends CustomPainter {
  _SealPainter(this.color);
  final Color color;
  @override
  void paint(Canvas canvas, Size size) {
    final r = size.width / 2;
    canvas.translate(r, r);
    final paint = Paint()..color = color.withValues(alpha: .055);
    canvas.drawCircle(Offset.zero, r, paint);
    paint
      ..color = color.withValues(alpha: .78)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2;
    canvas.drawCircle(Offset.zero, r - 1, paint);
    paint.strokeWidth = 1;
    canvas.drawCircle(Offset.zero, r * .79, paint);
    for (var i = 0; i < 48; i++) {
      canvas.drawLine(
        Offset(0, r * .85),
        Offset(0, r * (i % 4 == 0 ? .94 : .89)),
        paint,
      );
      canvas.rotate(math.pi / 24);
    }
    for (final side in [-1, 1]) {
      canvas.drawCircle(
        Offset(side * r * .59, 0),
        1.7,
        paint..style = PaintingStyle.fill,
      );
    }
    paint
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5;
    for (final y in [-7.0, 0.0, 7.0]) {
      final path = Path()
        ..moveTo(.64 * r, .59 * r + y)
        ..relativeCubicTo(.36 * r, -16, .56 * r, 10, .95 * r, -4);
      canvas.drawPath(path, paint);
    }
  }

  @override
  bool shouldRepaint(_SealPainter oldDelegate) => oldDelegate.color != color;
}

class _Thread extends CustomPainter {
  _Thread(this.color, this.right);
  final Color color;
  final bool right;
  @override
  void paint(Canvas canvas, Size size) {
    if (right) {
      canvas.translate(size.width, 0);
      canvas.scale(-1, 1);
    }
    final w = size.width, h = size.height;
    final path = Path()
      ..moveTo(.80 * w, .24 * h)
      ..cubicTo(1.13 * w, .66 * h, .82 * w, .86 * h, .4 * w, .93 * h)
      ..quadraticBezierTo(.24 * w, .94 * h, .20 * w, h * 1.058);
    final line = Paint()
      ..strokeWidth = 1.6
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke
      ..color = color.withValues(alpha: .36);
    final metric = path.computeMetrics().first;
    for (var at = 0.0; at < metric.length; at += 10) {
      canvas.drawPath(metric.extractPath(at, at + 4), line);
    }
  }

  @override
  bool shouldRepaint(_Thread oldDelegate) =>
      oldDelegate.color != color || oldDelegate.right != right;
}

class _VisitPage extends StatefulWidget {
  const _VisitPage({required this.region});
  final FootprintRegion region;

  @override
  State<_VisitPage> createState() => _VisitPageState();
}

class _VisitPageState extends State<_VisitPage> {
  final _layouts = <MediaFilter, AlbumLayout>{};
  final _scrolls = <MediaFilter, ScrollController>{};
  MediaFilter _filter = MediaFilter.all;

  @override
  void dispose() {
    for (final controller in _scrolls.values) {
      controller.dispose();
    }
    super.dispose();
  }

  @override
  void didUpdateWidget(_VisitPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.region != widget.region) {
      _filtered.clear();
      _layouts.clear();
    }
  }

  final _filtered = <MediaFilter, List<MediaItem>>{};
  List<MediaItem> _items(MediaFilter filter) =>
      _filtered.putIfAbsent(filter, () {
        final items = widget.region.items;
        return switch (filter) {
          MediaFilter.video =>
            items.where((m) => m.isVideo).toList(growable: false),
          MediaFilter.photo =>
            items.where((m) => !m.isVideo).toList(growable: false),
          _ => items,
        };
      });

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final region = widget.region;
    final items = _items(_filter);
    final layout = _layouts.putIfAbsent(_filter, AlbumLayout.new);
    final scroll = _scrolls.putIfAbsent(_filter, ScrollController.new);
    final bottom = MediaQuery.paddingOf(context).bottom;

    return Scaffold(
      appBar: AppBar(title: Text(region.name), centerTitle: false),
      body: SafeArea(
        top: false,
        child: Stack(
          children: [
            Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(18, 4, 18, 12),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Text(_count(region), style: AppText.sub(c)),
                  ),
                ),
                Expanded(
                  child: LayoutBuilder(
                    builder: (context, box) {
                      const margin = 15.0;
                      final width =
                          (box.maxWidth - margin * 2 - AlbumLayout.gap) / 2;
                      return CustomScrollView(
                        key: PageStorageKey('journey-${_filter.name}'),
                        controller: scroll,
                        scrollCacheExtent: ScrollCacheExtent.viewport(
                          DeviceProfile.lowEnd ? .75 : 1.25,
                        ),
                        slivers: [
                          if (items.isEmpty)
                            SliverFillRemaining(
                              hasScrollBody: false,
                              child: Center(
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      _filter == MediaFilter.video
                                          ? Icons.videocam_outlined
                                          : Icons.photo_outlined,
                                      color: c.ink3,
                                      size: 40,
                                    ),
                                    const SizedBox(height: 14),
                                    Text(
                                      _filter == MediaFilter.video
                                          ? '这个地区没有视频'
                                          : '这个地区没有图片',
                                      style: AppText.sub(c),
                                    ),
                                    const SizedBox(height: 80),
                                  ],
                                ),
                              ),
                            )
                          else
                            SliverPadding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: margin,
                              ),
                              sliver: SliverGrid.builder(
                                gridDelegate: AlbumGridDelegate(layout, items),
                                itemCount: items.length,
                                addAutomaticKeepAlives: false,
                                itemBuilder: (context, index) {
                                  final item = items[index];
                                  final tag = 'journey-${item.id}';
                                  return Semantics(
                                    label:
                                        '${item.isVideo ? "视频" : "照片"} ${index + 1}',
                                    button: true,
                                    child: GestureDetector(
                                      onTap: () => openMediaViewer(
                                        context,
                                        item,
                                        heroTag: tag,
                                      ),
                                      child: ClipRRect(
                                        borderRadius: BorderRadius.circular(16),
                                        child: MediaThumb(
                                          item: item,
                                          size: DeviceProfile.px(
                                            width,
                                            cap: 720,
                                          ),
                                          heroTag: tag,
                                          priority: () =>
                                              layout.priority(index),
                                        ),
                                      ),
                                    ),
                                  );
                                },
                              ),
                            ),
                          SliverToBoxAdapter(
                            child: SizedBox(height: bottom + 96),
                          ),
                        ],
                      );
                    },
                  ),
                ),
              ],
            ),
            Positioned(
              bottom: bottom + 16,
              left: 16,
              right: 16,
              child: Center(
                child: MediaFilterBar(
                  value: _filter,
                  onChanged: (filter) {
                    if (_filter != filter) {
                      setState(() => _filter = filter);
                    }
                  },
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
