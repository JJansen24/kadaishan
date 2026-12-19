import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

/// 待删项：记录被标记删除的媒体，用于软删除与还原
class PendingDelete {
  const PendingDelete({
    required this.id,
    required this.addedAt,
    required this.sizeBytes,
    this.title,
  });

  final String id;
  final DateTime addedAt;
  final int sizeBytes;
  final String? title;

  Map<String, dynamic> toJson() => {
    'id': id,
    'at': addedAt.millisecondsSinceEpoch,
    'size': sizeBytes,
    if (title != null) 'title': title,
  };

  factory PendingDelete.fromJson(Map<String, dynamic> j) => PendingDelete(
    id: j['id'] as String,
    addedAt: DateTime.fromMillisecondsSinceEpoch(j['at'] as int),
    sizeBytes: (j['size'] as num?)?.toInt() ?? 0,
    title: j['title'] as String?,
  );
}

/// 待删箱 —— Android 没有 iOS 那种可靠的系统「最近删除」，
/// 所以必须自己兜底：标记 → 保留 N 天 → 用户确认后才物理删除。
///
/// 这是本 App 相对原版**更安全**的地方。
class TrashBin {
  TrashBin({this.retentionDays = 7});

  final int retentionDays;

  static const _key = 'trash_bin_v1';

  final Map<String, PendingDelete> _items = {};
  final List<String> _order = [];

  int _revision = 0;
  int get revision => _revision;
  bool _loaded = false;
  bool get isLoaded => _loaded;

  /// 按加入顺序返回（最新在前）
  List<PendingDelete> get items => _order.reversed
      .map((id) => _items[id]!)
      .whereType<PendingDelete>()
      .toList();

  int get count => _items.length;
  Iterable<String> get ids => _items.keys;

  int get totalBytes => _items.values.fold(0, (s, e) => s + e.sizeBytes);

  bool contains(String id) => _items.containsKey(id);

  /// 剩下的保留天数（用于 UI 提示）
  int daysLeft(PendingDelete it) {
    final expire = it.addedAt.add(Duration(days: retentionDays));
    final d = expire.difference(DateTime.now()).inDays;
    return d < 0 ? 0 : d + 1;
  }

  Future<void> load() async {
    final sp = await SharedPreferences.getInstance();
    final raw = sp.getString(_key);
    if (raw != null && raw.isNotEmpty) {
      try {
        final list = (jsonDecode(raw) as List).cast<Map<String, dynamic>>();
        _items.clear();
        _order.clear();
        for (final j in list) {
          final p = PendingDelete.fromJson(j);
          _items[p.id] = p;
          _order.add(p.id);
        }
      } catch (_) {
        _items.clear();
        _order.clear();
      }
    }
    _pruneExpired();
    _loaded = true;
  }

  /// 加入待删（已存在则忽略）
  Future<void> add(String id, {int sizeBytes = 0, String? title}) async {
    if (_items.containsKey(id)) return;
    final p = PendingDelete(
      id: id,
      addedAt: DateTime.now(),
      sizeBytes: sizeBytes,
      title: title,
    );
    _items[id] = p;
    _order.add(id);
    await _persist();
  }

  Future<void> addAll(Iterable<PendingDelete> list) async {
    for (final p in list) {
      if (_items.containsKey(p.id)) continue;
      _items[p.id] = p;
      _order.add(p.id);
    }
    await _persist();
  }

  /// 还原（仅从待删箱移除，不动文件）
  Future<void> restore(String id) async {
    if (_items.remove(id) == null) return;
    _order.remove(id);
    await _persist();
  }

  /// 物理删除成功后再从待删箱移除
  Future<void> removeDeleted(Iterable<String> ids) async {
    final removed = ids.toSet();
    final before = _items.length;
    _items.removeWhere((id, _) => removed.contains(id));
    if (before == _items.length) return;
    _order.removeWhere(removed.contains);
    await _persist();
  }

  Future<void> clear() async {
    _items.clear();
    _order.clear();
    await _persist();
  }

  /// 清理超过保留期的项（只移出清单，不动文件）
  void _pruneExpired() {
    final now = DateTime.now();
    final expired = _items.values
        .where((e) => now.difference(e.addedAt).inDays > retentionDays)
        .map((e) => e.id)
        .toList();
    for (final id in expired) {
      _items.remove(id);
      _order.remove(id);
    }
    if (expired.isNotEmpty) _persist();
  }

  Future<void> _persist() async {
    _revision++;
    final sp = await SharedPreferences.getInstance();
    final list = _order.map((id) => _items[id]!.toJson()).toList();
    await sp.setString(_key, jsonEncode(list));
  }
}
