import '../repositories/review_catalog.dart';

enum CleanupGoal {
  space('释放 1 GB'),
  timed('整理 3 分钟'),
  recent('最近 30 天');

  const CleanupGoal(this.title);
  final String title;
}

/// 只使用目录中的待整理项，保留用户选择权，不自动勾选或删除。
class CleanupPlan {
  static const targetBytes = 1 << 30;
  final CleanupGoal goal;
  final entries = <CatalogEntry>[];
  final reasons = <String, String>{};
  int bytes = 0;

  CleanupPlan(
    this.goal,
    ReviewCatalog catalog, {
    required DateTime now,
    MatchResult? copies,
  }) {
    final start = now.subtract(const Duration(days: 30));
    // 短时整理按优先级取前 60 项，大相册也无需全量排序。
    if (goal == CleanupGoal.timed) {
      final buckets = List.generate(4, (_) => <CatalogEntry>[]);
      for (final e in catalog.all.entries) {
        final priority = _category(e).$1 - 1;
        if (buckets[priority].length < 60) buckets[priority].add(e);
        if (buckets.first.length == 60) break;
      }
      entries.addAll(buckets.expand((group) => group).take(60));
      bytes = entries.fold(0, (sum, e) => sum + e.bytes);
      return;
    }
    final ranks = <String, int>{};
    for (final e in catalog.all.entries) {
      if (copies?.keep.contains(e.id) == true || reasons.containsKey(e.id)) {
        continue;
      }
      if (goal == CleanupGoal.recent) {
        final added = e.added > 0
            ? e.added * 1000
            : e.item.createdAt.millisecondsSinceEpoch;
        if (added < start.millisecondsSinceEpoch ||
            added > now.millisecondsSinceEpoch) {
          continue;
        }
      }
      final copy = copies?.group.containsKey(e.id) == true;
      final (rank, reason) = copy ? (0, '重复副本') : _category(e);
      if (goal == CleanupGoal.space) {
        // 只推荐已核实的副本、较大的媒体和过往的截图/录屏。
        if (e.bytes <= 0) continue;
        if (!copy &&
            e.bytes < 10 * 1024 * 1024 &&
            !(e.item.createdAt.isBefore(start) &&
                (e.kind == 'screenshot' || e.kind == 'recording'))) {
          continue;
        }
      }
      entries.add(e);
      ranks[e.id] = rank;
      reasons[e.id] = reason;
      bytes += e.bytes;
    }
    entries.sort((a, b) {
      if (goal == CleanupGoal.space) {
        // 优先核实过的副本，再按体积排序。
        final copyOrder = (ranks[a.id] == 0 ? 0 : 1).compareTo(
          ranks[b.id] == 0 ? 0 : 1,
        );
        if (copyOrder != 0) return copyOrder;
        final size = b.bytes.compareTo(a.bytes);
        if (size != 0) return size;
      }
      final order = ranks[a.id]!.compareTo(ranks[b.id]!);
      return order != 0 ? order : b.item.createdAt.compareTo(a.item.createdAt);
    });
  }

  static (int, String) _category(CatalogEntry e) => switch (e.kind) {
    'recording' => (1, '录屏'),
    'screenshot' => (2, '截图'),
    _ when e.item.isVideo && e.bytes > 200 * 1024 * 1024 => (1, '大视频'),
    _ when e.item.isVideo => (3, '视频'),
    _ => (4, '照片'),
  };
}
