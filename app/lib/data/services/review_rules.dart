import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../models/media_item.dart';
import '../repositories/review_catalog.dart';

/// 用入库时间追踪新内容，避免把刚导入的老照片漏掉。只有处理完才推进起点。
class Arrivals {
  static const _key = 'review_since_seconds_v1';
  static int since(SharedPreferences prefs, DateTime now) {
    final seconds = now.millisecondsSinceEpoch ~/ 1000;
    final saved = prefs.getInt(_key);
    if (saved != null && saved <= seconds) return saved;
    prefs.setInt(_key, seconds);
    return seconds;
  }

  static Future<void> completed(SharedPreferences prefs, int snapshot) async {
    if (snapshot > (prefs.getInt(_key) ?? 0)) {
      await prefs.setInt(_key, snapshot);
    }
  }

  final bucket = ReviewBucket('arrivals', '上次以来新增');
  int videos = 0, screens = 0;
  final int sinceSeconds;
  Arrivals(ReviewCatalog data, this.sinceSeconds, int until) {
    for (final e in data.all.entries) {
      if (e.added < sinceSeconds || e.added > until) continue;
      bucket.add(e, false);
      if (e.item.isVideo) videos++;
      if (e.kind == 'screenshot') screens++;
    }
  }

  String get summary => [
    if (bucket.total > videos) '${bucket.total - videos} 张照片',
    if (screens > 0) '含 $screens 张截图',
    if (videos > 0) '$videos 个视频',
  ].join(' · ');
}

enum RulePeriod {
  any('不限', 0),
  week('近 7 天', 7),
  month('近 30 天', 30),
  older30('30 天前', -30),
  older90('90 天前', -90),
  older180('180 天前', -180),
  older365('365 天前', -365);

  const RulePeriod(this.label, this.days);
  final String label;
  final int days;
}

class ReviewRule {
  static const types = [
    MediaFilter.photo,
    MediaFilter.video,
    MediaFilter.screenshot,
    MediaFilter.recording,
    MediaFilter.gif,
    MediaFilter.selfie,
  ];
  const ReviewRule({
    required this.id,
    this.name = '',
    this.album,
    this.filters = const {},
    this.period = RulePeriod.any,
    this.overMB = 0,
  });
  final String id, name;
  final String? album;
  final Set<MediaFilter> filters;
  final RulePeriod period;
  final int overMB;

  String describe(ReviewCatalog data) {
    final parts = [
      if (album != null) data.albums[album]?.title ?? '相簿不可用',
      if (filters.isNotEmpty)
        types.where(filters.contains).map((f) => f.label).join('、'),
      if (period != RulePeriod.any) period.label,
      if (overMB > 0) '超过 $overMB MB',
    ];
    return parts.isEmpty ? '全部待整理' : parts.join(' · ');
  }

  ReviewBucket match(
    ReviewCatalog data,
    DateTime now, {
    bool temporary = false,
  }) {
    final label = name.isEmpty ? describe(data) : name;
    final bucket = ReviewBucket(temporary ? 'temporary' : 'rule:$id', label);
    final cutoff = now.subtract(Duration(days: period.days.abs()));
    final rows = album == null ? data.all.entries : data.albums[album]?.entries;
    if (rows == null) return bucket;
    for (final e in rows) {
      if (overMB > 0 && e.bytes <= overMB * 1024 * 1024) continue;
      final created = e.item.createdAt;
      if (period.days != 0 &&
          (created.millisecondsSinceEpoch <= 0 ||
              (period.days < 0
                  ? !created.isBefore(cutoff)
                  : created.isBefore(cutoff) || created.isAfter(now)))) {
        continue;
      }
      if (filters.isNotEmpty &&
          !filters.contains(
            e.item.isVideo ? MediaFilter.video : MediaFilter.photo,
          ) &&
          !filters.any((f) => f.name == e.kind)) {
        continue;
      }
      bucket.add(e, false);
    }
    return bucket;
  }

  static const _key = 'saved_review_rules_v1';
  static List<ReviewRule> load(SharedPreferences prefs) {
    final rules = <ReviewRule>[];
    for (final row in prefs.getStringList(_key) ?? const <String>[]) {
      try {
        final obj = jsonDecode(row) as Map<String, dynamic>;
        final mb = obj['size'] as int;
        if (mb < 0 || mb > 999999) continue;
        rules.add(
          ReviewRule(
            id: obj['id'] as String,
            name: obj['name'] as String,
            album: obj['album'] as String?,
            period: RulePeriod.values.byName(obj['period'] as String),
            overMB: mb,
            filters: {
              for (final key in obj['types'] as List)
                types.firstWhere((t) => t.name == key),
            },
          ),
        );
      } catch (_) {
        /* 单条规则不可读时保留其余规则。 */
      }
    }
    return rules;
  }

  static Future<bool> save(SharedPreferences prefs, List<ReviewRule> rules) =>
      prefs.setStringList(_key, [
        for (final r in rules)
          jsonEncode({
            'id': r.id,
            'name': r.name,
            'album': r.album,
            'period': r.period.name,
            'size': r.overMB,
            'types': [for (final f in r.filters) f.name],
          }),
      ]);
}
