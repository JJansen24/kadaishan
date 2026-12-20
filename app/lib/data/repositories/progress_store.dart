import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

/// 整理进度 —— 支持断点续删
///
/// 记录：本轮看到了第几个、已标记删除的 id 列表、筛选与排序、
/// 以及"已看过"的集合（用户明确要求：看过的照片不要重复出现）。
class OrganizeProgress {
  OrganizeProgress({
    required this.queueSignature,
    required this.cursor,
    this.queueIds = const [],
    required this.markedIds,
    required this.favIds,
    this.addedFavorites = const [],
    required this.seenIds,
    required this.filter,
    required this.sort,
    required this.updatedAt,
  });

  /// 队列指纹（相簿 id + 筛选 + 排序），变了就作废旧进度
  final String queueSignature;
  final int cursor;
  final List<String> queueIds;
  final List<String> markedIds;
  final List<String> favIds;
  final List<String> addedFavorites;

  /// 已经滑过的 id（即使用户选了"保留"也记住）
  final Set<String> seenIds;

  final String filter;
  final String sort;
  final DateTime updatedAt;

  Map<String, dynamic> toJson({bool includeSeen = true}) => {
    'sig': queueSignature,
    'cursor': cursor,
    'queue': queueIds,
    'marked': markedIds,
    'fav': favIds,
    'addedFavorites': addedFavorites,
    if (includeSeen) 'seen': seenIds.toList(),
    'filter': filter,
    'sort': sort,
    'at': updatedAt.millisecondsSinceEpoch,
  };

  factory OrganizeProgress.fromJson(Map<String, dynamic> j) => OrganizeProgress(
    queueSignature: j['sig'] as String,
    cursor: (j['cursor'] as num).toInt(),
    queueIds: (j['queue'] as List?)?.cast<String>() ?? const [],
    markedIds: (j['marked'] as List).cast<String>(),
    favIds: (j['fav'] as List).cast<String>(),
    addedFavorites: (j['addedFavorites'] as List?)?.cast<String>() ?? const [],
    seenIds: (j['seen'] as List).cast<String>().toSet(),
    filter: j['filter'] as String,
    sort: j['sort'] as String,
    updatedAt: DateTime.fromMillisecondsSinceEpoch((j['at'] as num).toInt()),
  );

  int get markedCount => markedIds.length;
  int get seenCount => seenIds.length;
}

/// 日历用本地年月日计算，不受夏令时影响。只保存每日计数，不留媒体 ID。
class CleanupStats {
  const CleanupStats({
    required this.total,
    this.bytes = 0,
    this.measured = 0,
    this.days = const {},
  });
  final int total, bytes, measured;
  final Map<int, int> days;
  static const weeks = 18;

  static int day(DateTime date) =>
      DateTime.utc(date.year, date.month, date.day).millisecondsSinceEpoch ~/
      Duration.millisecondsPerDay;

  static int firstDay(DateTime today) =>
      day(today) - (today.weekday - 1) - 7 * (weeks - 1);

  Map<String, Object> toJson() => {
    'total': total,
    'bytes': bytes,
    'measured': measured,
    'days': days.map((key, value) => MapEntry(key.toString(), value)),
  };
}

/// 进度存储 —— 用 SharedPreferences 存，轻量够用
class ProgressStore {
  const ProgressStore();

  static const _progressKey = 'organize_progress_v1';
  static const _seenKey = 'seen_ids_v1';
  static const _deletedTotalKey = 'deleted_total_v1';

  static const _statsKey = 'cleanup_stats_v1';

  CleanupStats cleanup(SharedPreferences sp) {
    final raw = sp.getString(_statsKey);
    if (raw != null) {
      try {
        final data = jsonDecode(raw) as Map<String, dynamic>;
        return CleanupStats(
          total: data['total'] as int,
          bytes: data['bytes'] as int,
          measured: data['measured'] as int,
          days: (data['days'] as Map<String, dynamic>).map(
            (key, value) => MapEntry(int.parse(key), value as int),
          ),
        );
      } on FormatException {
        // 无法解析时保留旧版累计值。
      } on TypeError {
        // 数据字段残缺。
      }
    }
    return CleanupStats(total: sp.getInt(_deletedTotalKey) ?? 0);
  }

  Future<int> loadDeletedTotal() async =>
      cleanup(await SharedPreferences.getInstance()).total;

  Future<void> saveDeletedTotal(int v) async {
    final sp = await SharedPreferences.getInstance();
    final stats = cleanup(sp);
    await sp.setString(_statsKey, jsonEncode({...stats.toJson(), 'total': v}));
  }

  Future<int> recordCleanup(
    Iterable<String> deleted,
    Map<String, int> sizes, {
    DateTime? now,
  }) async {
    final sp = await SharedPreferences.getInstance();
    final previous = cleanup(sp);
    final ids = deleted.toSet();
    if (ids.isEmpty) return previous.total;
    final date = now ?? DateTime.now();
    final start = CleanupStats.firstDay(date);
    final day = CleanupStats.day(date);
    final days = {...previous.days}..removeWhere((key, _) => key < start);
    days[day] = (days[day] ?? 0) + ids.length;
    final known = ids.map((id) => sizes[id] ?? 0).where((size) => size > 0);
    final stats = CleanupStats(
      total: previous.total + ids.length,
      bytes: known.fold<int>(previous.bytes, (sum, size) => sum + size),
      measured: previous.measured + known.length,
      days: days,
    );
    await sp.setString(_statsKey, jsonEncode(stats.toJson()));
    return stats.total;
  }

  // ---------------- 本轮进度 ----------------

  Future<OrganizeProgress?> load() async {
    final sp = await SharedPreferences.getInstance();
    final raw = sp.getString(_progressKey);
    if (raw == null || raw.isEmpty) return null;
    try {
      final data = jsonDecode(raw) as Map<String, dynamic>;
      data['seen'] ??= sp.getStringList(_seenKey) ?? const <String>[];
      return OrganizeProgress.fromJson(data);
    } catch (_) {
      return null;
    }
  }

  Future<void> save(OrganizeProgress p, {bool includeSeen = true}) async {
    final sp = await SharedPreferences.getInstance();
    await sp.setString(
      _progressKey,
      jsonEncode(p.toJson(includeSeen: includeSeen)),
    );
  }

  Future<void> clearProgress() async {
    final sp = await SharedPreferences.getInstance();
    await sp.remove(_progressKey);
  }

  // ---------------- 已看过集合 ----------------

  Future<Set<String>> loadSeen() async {
    final sp = await SharedPreferences.getInstance();
    final list = sp.getStringList(_seenKey);
    return (list ?? const <String>[]).toSet();
  }

  Future<void> saveSeen(Set<String> ids) async {
    final sp = await SharedPreferences.getInstance();
    // 只保留最近 5000 条，避免无限膨胀
    final list = ids.toList();
    final trimmed = list.length > 5000
        ? list.sublist(list.length - 5000)
        : list;
    await sp.setStringList(_seenKey, trimmed);
  }

  Future<void> addSeen(Iterable<String> ids) async {
    final cur = await loadSeen();
    cur.addAll(ids);
    await saveSeen(cur);
  }

  Future<void> clearSeen() async {
    final sp = await SharedPreferences.getInstance();
    await sp.remove(_seenKey);
  }
}

/// 本地收藏独立于轮次，只保存媒体 ID，不修改系统相册。
class FavoriteStore {
  static const _key = 'organize_favorites_v1';
  static Future<List<String>> load() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getStringList(_key) ?? const [];
  }

  FavoriteStore(this._prefs);
  final SharedPreferences _prefs;

  /// 已经收藏过的项目无需写入，撤销本轮操作也应保留其收藏状态。
  Future<void>? add(String id) {
    final ids = _prefs.getStringList(_key) ?? const <String>[];
    if (ids.contains(id)) return null;
    return _prefs.setStringList(_key, [...ids, id]);
  }

  static Future<void> addAll(Iterable<String> ids) async {
    final prefs = await SharedPreferences.getInstance();
    final existing = prefs.getStringList(_key) ?? const <String>[];
    final updated = {...existing, ...ids};
    if (updated.length != existing.length) {
      await prefs.setStringList(_key, updated.toList());
    }
  }

  static Future<void> remove(Iterable<String> ids) async {
    if (ids.isEmpty) return;
    final prefs = await SharedPreferences.getInstance();
    final before = prefs.getStringList(_key) ?? const [];
    final removed = ids.toSet();
    final after = before.where((id) => !removed.contains(id)).toList();
    if (after.length != before.length) await prefs.setStringList(_key, after);
  }
}
