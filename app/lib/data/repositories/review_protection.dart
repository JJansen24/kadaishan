import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'progress_store.dart';

const catalogChannel = MethodChannel('cn.fanpian/catalog');

/// 推荐和批量清理跳过保护项。手动待删后，永久删除前仍须复核。
class ReviewProtection {
  static const _key = 'protected_albums';
  static Future<Set<String>> albums() async =>
      (await SharedPreferences.getInstance()).getStringList(_key)?.toSet() ??
      {};

  static Future<void> saveAlbums(Set<String> albums) async {
    final saved = await (await SharedPreferences.getInstance()).setStringList(
      _key,
      albums.toList(),
    );
    if (!saved) throw StateError('未能保存相簿保护');
  }

  static Future<Set<String>> load() async {
    final protected = (await FavoriteStore.load()).toSet();
    final folders = await albums();
    if (folders.isNotEmpty) {
      final ids = await catalogChannel.invokeListMethod<String>('protected', {
        'albums': folders.toList(),
      });
      if (ids == null) throw StateError('无法核对相簿保护');
      protected.addAll(ids);
    }
    return protected;
  }
}
