import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_theme.dart';
import '../../../data/models/media_item.dart';
import '../../../data/repositories/footprint_repository.dart';
import '../../../data/services/region_lookup.dart';
import '../../../widgets/media_thumb.dart';
import '../../viewer/media_viewer_page.dart';
import 'journey_map.dart';

/// 按当地日历日划分；跨午夜或夏令时不拆开同一段旅程。
List<List<List<MediaItem>>> splitTrips(Iterable<MediaItem> source) {
  final sorted = source.toList()
    ..sort((a, b) => a.createdAt.compareTo(b.createdAt));
  final trips = <List<List<MediaItem>>>[];
  DateTime? last;
  for (final item in sorted) {
    final d = item.createdAt.toLocal();
    final day = DateTime.utc(d.year, d.month, d.day);
    if (last == null || day.difference(last).inDays > 1) trips.add([]);
    if (day != last) trips.last.add([]);
    trips.last.last.add(item);
    last = day;
  }
  return trips.reversed.toList();
}

String _date(DateTime d) =>
    '${d.year}.${d.month.toString().padLeft(2, '0')}.${d.day.toString().padLeft(2, '0')}';

class TripStories extends StatefulWidget {
  const TripStories({
    super.key,
    required this.region,
    required this.items,
    required this.name,
  });
  final FootprintRegion region;
  final List<MediaItem> items;
  final String name;
  @override
  State<TripStories> createState() => _TripStoriesState();
}

class _TripStoriesState extends State<TripStories> {
  late final trips = splitTrips(widget.items);

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text('${widget.name} · 旅程')),
    body: SafeArea(
      child: ListView.separated(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 30),
        itemCount: trips.length,
        separatorBuilder: (_, _) => const SizedBox(height: 14),
        itemBuilder: (context, i) {
          final days = trips[i];
          final items = days.expand((day) => day);
          final first = days.first.first.createdAt;
          final last = days.last.last.createdAt;
          final places = items
              .map((m) => widget.region.captions[m.id])
              .whereType<String>()
              .where((p) => p != '旅途' && p != '其他地点')
              .toSet();
          final title = places.isEmpty
              ? widget.name
              : places.take(3).join(' · ');
          final range = days.length == 1
              ? _date(first)
              : '${_date(first)} — ${_date(last)}';
          final cover =
              items.where((m) => !m.isVideo && m.isWide).firstOrNull ??
              items.first;
          return GestureDetector(
            onTap: () => Navigator.push<void>(
              context,
              MaterialPageRoute(
                builder: (_) => _TripDetails(
                  days: days,
                  region: widget.region,
                  title: title,
                ),
              ),
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(23),
              child: SizedBox(
                height: 220,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    MediaThumb(
                      item: cover,
                      size: MediaViewSize.fullscreen(context),
                      showVideoBadge: false,
                    ),
                    const DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [
                            Colors.transparent,
                            Color(0x30000000),
                            Color(0xda000000),
                          ],
                        ),
                      ),
                    ),
                    Positioned(
                      left: 18,
                      right: 18,
                      bottom: 18,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            range,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 13,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                          const SizedBox(height: 5),
                          Text(
                            title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.w800,
                              fontSize: 25,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  [
                                    '${days.length} 天',
                                    if (places.isNotEmpty)
                                      '${places.length} 个地点',
                                    '${items.length} 条回忆',
                                  ].join('   ·   '),
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 13,
                                  ),
                                ),
                              ),
                              const Icon(
                                Icons.arrow_forward_rounded,
                                color: Colors.white,
                                size: 20,
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    ),
  );
}

class _TripDetails extends StatelessWidget {
  const _TripDetails({
    required this.days,
    required this.region,
    required this.title,
  });
  final List<List<MediaItem>> days;
  final FootprintRegion region;
  final String title;

  @override
  Widget build(BuildContext context) {
    final stops = <(int, GeoPoint)>[];
    for (final (i, day) in days.indexed) {
      final point = day
          .map((item) => region.coordinates[item.id])
          .whereType<GeoPoint>()
          .firstOrNull;
      if (point != null) stops.add((i + 1, point));
    }
    final c = context.c;
    return Scaffold(
      appBar: AppBar(title: Text(title)),
      body: SafeArea(
        child: ListView.builder(
          padding: const EdgeInsets.only(bottom: 24),
          itemCount: days.length + 1,
          itemBuilder: (context, i) {
            if (i == 0) {
              return stops.isEmpty
                  ? const SizedBox.shrink()
                  : Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 6,
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          ClipRRect(
                            borderRadius: BorderRadius.circular(22),
                            child: SizedBox(
                              height: 212,
                              child: TripRouteMap(stops: stops),
                            ),
                          ),
                          const SizedBox(height: 8),
                          Text('按每天首个拍摄位置标记，数字代表第几天', style: AppText.sub(c)),
                        ],
                      ),
                    );
            }
            final day = days[i - 1];
            final labels = day
                .map((m) => region.captions[m.id])
                .whereType<String>()
                .where((p) => p != '旅途')
                .toSet();
            return Padding(
              padding: const EdgeInsets.only(top: 22),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 18),
                    child: Text(
                      '第 $i 天  ·  ${_date(day.first.createdAt)}',
                      style: TextStyle(
                        color: c.ink,
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  if (labels.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(18, 4, 18, 0),
                      child: Text(labels.join(' · '), style: AppText.sub(c)),
                    ),
                  const SizedBox(height: 10),
                  SizedBox(
                    height: 150,
                    child: ListView.separated(
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      itemCount: day.length,
                      separatorBuilder: (_, _) => const SizedBox(width: 6),
                      itemBuilder: (_, j) => GestureDetector(
                        onTap: () => Navigator.push<void>(
                          context,
                          PreviewRoute(
                            builder: (_) => MediaPager(
                              items: day,
                              initial: j,
                              heroPrefix: 'trip',
                            ),
                          ),
                        ),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(14),
                          child: SizedBox(
                            width: 150 * day[j].aspectRatio.clamp(.72, 1.6),
                            child: MediaThumb(
                              item: day[j],
                              size: 600,
                              heroTag: 'trip-${day[j].id}',
                            ),
                          ),
                        ),
                      ),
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
