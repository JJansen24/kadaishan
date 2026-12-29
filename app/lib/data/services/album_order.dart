import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../models/media_item.dart';

enum AlbumSort { recent, count, manual }

/// 仅保存顺序和未写入的相簿名，系统媒体权限变化不会清空偏好。
class AlbumOrder {
  AlbumOrder._(this._store);
  final SharedPreferences _store;
  static int revision = 0;
  static const _key = 'albums.layout.1';
  List<String> pins = [], manual = [], drafts = [];
  AlbumSort sort = AlbumSort.recent;

  static Future<AlbumOrder> load() async {
    final prefs = await SharedPreferences.getInstance();
    final order = AlbumOrder._(prefs);
    final raw = prefs.getString(_key);
    if (raw != null) {
      final map = jsonDecode(raw) as Map;
      order.pins = List<String>.from(map['pins']);
      order.manual = List<String>.from(map['manual']);
      order.drafts = List<String>.from(map['drafts']);
      order.sort = AlbumSort.values.byName(map['sort']);
    }
    return order;
  }

  Future<void> save() async {
    if (!await _store.setString(
      _key,
      jsonEncode({
        'pins': pins,
        'manual': manual,
        'drafts': drafts,
        'sort': sort.name,
      }),
    )) {
      throw StateError('相簿设置未保存');
    }
    revision++;
  }

  static String draftId(String name) => 'new:$name';
  static bool pending(AlbumItem a) => a.id.startsWith('new:');
  static String? validate(String value, Iterable<AlbumItem> albums) {
    final name = value.trim();
    if (name.isEmpty) return '请输入相簿名';
    if (name.startsWith('.') ||
        name.endsWith('.') ||
        name.length > 48 ||
        RegExp(r'[\\/:*?"<>|\x00-\x1f]').hasMatch(name)) {
      return '请换一个不含特殊符号的名称';
    }
    if (albums.any(
      (a) => [
        a.name,
        a.displayName,
      ].any((n) => n.toLowerCase() == name.toLowerCase()),
    )) {
      return '已有同名相簿';
    }
    return null;
  }

  void removeDraft(String name) {
    drafts.remove(name);
    pins.remove(draftId(name));
    manual.remove(draftId(name));
  }

  /// 首次归档后，用系统返回的实际目录匹配新相簿，避免同名目录混淆。
  Future<List<AlbumItem>> merge(List<AlbumItem> rows) async {
    final result = [...rows];
    final paths = {
      for (final a in rows)
        if (a.path != null) a.path!.toLowerCase(): a.id,
    };
    final matched = <String, String>{};
    for (final name in drafts) {
      final id = paths['pictures/${name.toLowerCase()}/'];
      if (id != null) {
        matched[draftId(name)] = id;
      } else {
        result.add(
          AlbumItem(
            id: draftId(name),
            name: name,
            count: 0,
            cover: null,
            lastModified: null,
          ),
        );
      }
    }
    if (matched.isNotEmpty) {
      List<String> convert(List<String> ids) =>
          ids.map((id) => matched[id] ?? id).toSet().toList();
      pins = convert(pins);
      manual = convert(manual);
      drafts.removeWhere((name) => matched.containsKey(draftId(name)));
      await save();
    }
    return result;
  }

  List<AlbumItem> ordered(Iterable<AlbumItem> rows, {bool tray = false}) {
    final rank = {for (final (i, id) in manual.indexed) id: i};
    final pinned = {for (final (i, id) in pins.indexed) id: i};
    return rows.toList()..sort((a, b) {
      final pin = (pinned[a.id] ?? pins.length).compareTo(
        pinned[b.id] ?? pins.length,
      );
      if (pin != 0) return pin;
      if (pending(a) != pending(b) && sort != AlbumSort.manual) {
        return pending(a) ? -1 : 1;
      }
      final choice = tray && sort != AlbumSort.manual ? AlbumSort.count : sort;
      final cmp = switch (choice) {
        AlbumSort.count => b.count.compareTo(a.count),
        AlbumSort.recent =>
          (b.lastModified?.millisecondsSinceEpoch ?? 0).compareTo(
            a.lastModified?.millisecondsSinceEpoch ?? 0,
          ),
        AlbumSort.manual => (rank[a.id] ?? manual.length).compareTo(
          rank[b.id] ?? manual.length,
        ),
      };
      return cmp != 0 ? cmp : a.displayName.compareTo(b.displayName);
    });
  }
}
