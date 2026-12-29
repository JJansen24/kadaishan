import 'dart:async';

import 'package:flutter/services.dart';

import '../models/media_item.dart';
import '../services/blur_scan.dart';
import 'review_protection.dart';

class CatalogEntry {
  CatalogEntry(this.item, {this.album, this.folder, this.kind, this.added = 0});
  final MediaItem item;
  final String? album, folder, kind;
  final int added;
  String get id => item.id;
  int get bytes => item.sizeBytes ?? 0;
  String get source => AlbumItem(
    id: album ?? '',
    name: folder ?? '其他',
    count: 0,
    cover: null,
    lastModified: item.createdAt,
  ).displayName;

  static Stream<List<CatalogEntry>> pages({int? since}) async* {
    String? before;
    while (true) {
      final rows = await catalogChannel.invokeListMethod<Map<Object?, Object?>>(
        'page',
        {'before': before, 'since': ?since},
      );
      if (rows == null) throw StateError('无法读取媒体库');
      if (rows.isEmpty) return;
      final next = rows.last['id'] as String;
      if (next == before) throw StateError('未能继续读取');
      before = next;
      yield [
        for (final row in rows)
          CatalogEntry(
            MediaItem.fromStore(row),
            album: row['album'] as String?,
            folder: row['folder'] as String?,
            kind: row['kind'] as String?,
            added: row['added'] as int,
          ),
      ];
    }
  }
}

class ReviewBucket {
  ReviewBucket(this.key, this.title);
  final String key, title;
  final entries = <CatalogEntry>[];
  int total = 0, bytes = 0;
  int get reviewed => total - entries.length;
  void add(CatalogEntry entry, bool done) {
    total++;
    if (!done) {
      entries.add(entry);
      bytes += entry.bytes;
    }
  }
}

/// 每个已授权的项目只在总数里出现一次；不同的筛选视角可以重叠。
class ReviewCatalog {
  final all = ReviewBucket('all', '全部待整理');
  final videos = ReviewBucket('videos', '大视频');
  final screenshots = ReviewBucket('screens', '旧截图');
  final recordings = ReviewBucket('recordings', '旧录屏');
  final recent = ReviewBucket('recent', '最近 7 天新增');
  final years = <int, ReviewBucket>{};
  final months = <int, Map<int, ReviewBucket>>{};
  final albums = <String, ReviewBucket>{};
  final _folderNames = <String, String>{};

  List<MapEntry<String, ReviewBucket>> findAlbums(String text) {
    final query = text.trim().toLowerCase();
    return albums.entries
        .where(
          (entry) =>
              query.isEmpty ||
              entry.value.title.toLowerCase().contains(query) ||
              (_folderNames[entry.key]?.contains(query) ?? false),
        )
        .toList()
      ..sort((a, b) {
        final size = b.value.bytes.compareTo(a.value.bytes);
        return size == 0 ? a.value.title.compareTo(b.value.title) : size;
      });
  }

  final candidates = <(bool, int), List<CatalogEntry>>{};
  final locked = <String>{};
  final soft = <CatalogEntry>[];

  ReviewCatalog(
    Iterable<CatalogEntry> entries, {
    required Set<String> favorites,
    required Set<String> protectedAlbums,
    required bool Function(String) reviewed,
    required bool Function(String) pending,
    required DateTime now,
  }) {
    final lastWeek =
        now.subtract(const Duration(days: 7)).millisecondsSinceEpoch ~/ 1000;
    final oldScreen = now.subtract(const Duration(days: 30));
    final oldRecording = now.subtract(const Duration(days: 90));
    for (final e in entries) {
      final m = e.item;
      final trash = pending(e.id);
      final done =
          trash ||
          reviewed(e.id) ||
          favorites.contains(e.id) ||
          protectedAlbums.contains(e.album);
      if (done) locked.add(e.id);
      all.add(e, done);
      if (e.added >= lastWeek) recent.add(e, done);
      final year = m.createdAt.year;
      years
          .putIfAbsent(
            year,
            () => ReviewBucket('year:$year', year <= 1970 ? '日期未知' : '$year 年'),
          )
          .add(e, done);
      if (year > 1970) {
        final month = m.createdAt.month;
        (months[year] ??= {})
            .putIfAbsent(
              month,
              () => ReviewBucket('month:${m.monthKey}', m.monthLabel),
            )
            .add(e, done);
      }
      if (e.album != null) {
        _folderNames.putIfAbsent(e.album!, () => e.folder?.toLowerCase() ?? '');
        albums
            .putIfAbsent(
              e.album!,
              () => ReviewBucket('album:${e.album}', e.source),
            )
            .add(e, done);
      }
      if (m.isVideo && e.bytes > 200 * 1024 * 1024) videos.add(e, done);
      if (e.kind == 'screenshot' && m.createdAt.isBefore(oldScreen)) {
        screenshots.add(e, done);
      }
      if (e.kind == 'recording' && m.createdAt.isBefore(oldRecording)) {
        recordings.add(e, done);
      }
      if (!done &&
          !m.isVideo &&
          e.kind != 'screenshot' &&
          e.kind != 'gif' &&
          m.width >= 480 &&
          m.height >= 480) {
        soft.add(e);
      }
      if (!trash && e.bytes > 0) {
        (candidates[(m.isVideo, e.bytes)] ??= []).add(e);
      }
    }
    candidates.removeWhere(
      (_, group) =>
          group.length < 2 || group.every((e) => locked.contains(e.id)),
    );
  }

  Iterable<ReviewBucket> get buckets => [
    all,
    recent,
    videos,
    screenshots,
    recordings,
    ...years.values,
    for (final year in months.values) ...year.values,
    ...albums.values,
  ];
}

class MatchResult {
  final entries = <CatalogEntry>[];
  final keep = <String>{};
  final group = <String, int>{};
  int skipped = 0;
  int groups = 0;
  bool partial = false;

  void addCopies(List<CatalogEntry> same, Set<String> locked) {
    if (same.length < 2 || same.every((e) => locked.contains(e.id))) return;
    same.sort((a, b) {
      if (locked.contains(a.id) != locked.contains(b.id)) {
        return locked.contains(a.id) ? -1 : 1;
      }
      return a.item.createdAt.compareTo(b.item.createdAt);
    });
    groups++;
    keep.add(same.first.id);
    for (final e in same) {
      entries.add(e);
      group[e.id] = groups;
      if (locked.contains(e.id)) keep.add(e.id);
    }
  }
}

/// 每次核对都读取当前版本，不凭文件名或长度判定重复。
class CatalogScan {
  final run = DateTime.now().microsecondsSinceEpoch.toString();
  bool cancelled = false;
  BlurScan? _blur;
  int get reused => _blur?.reused ?? 0;
  final result = MatchResult();
  Future<void> cancel() async {
    cancelled = true;
    final checking = _blur;
    if (checking != null) {
      await checking.cancel();
      return;
    }
    try {
      await const MethodChannel('cn.fanpian/review')
          .invokeMethod<void>('cancel', run);
    } on PlatformException {
      /* Dart 端也会停止派发下一项。 */
    }
  }

  Future<void> copies(
    ReviewCatalog data,
    void Function(int, int) progress,
  ) async {
    final total = data.candidates.values.fold<int>(0, (s, e) => s + e.length);
    var done = 0;
    for (final bucket in data.candidates.values) {
      final groups = <String, List<CatalogEntry>>{};
      for (final e in bucket) {
        if (cancelled) return;
        final digest = await catalogChannel.invokeMethod<String>('digest', {
          'run': run,
          'id': e.id,
          'bytes': e.bytes,
        });
        if (cancelled) return;
        if (digest == null) {
          result.skipped++;
        } else {
          (groups[digest] ??= []).add(e);
        }
        progress(++done, total);
      }
      for (final group in groups.values) {
        result.addCopies(group, data.locked);
      }
    }
  }

  Future<void> blur(
    ReviewCatalog data,
    void Function(int, int) progress,
  ) async {
    final checking = _blur = BlurScan();
    final pool = data.soft;
    final byId = {for (final e in pool) e.id: e};
    await checking.scan(
      [for (final e in pool) e.item],
      onBatch: (matches) {
        result.entries.addAll(matches.map((item) => byId[item.id]!));
        result.skipped = checking.skipped;
        progress(checking.checked, pool.length);
      },
    );
  }
}
