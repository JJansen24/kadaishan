import 'package:flutter/services.dart';

import '../models/media_item.dart';

/// 某一年在指定月日的回忆分组
class YearMemories {
  const YearMemories({required this.year, required this.items});

  final int year;
  final List<MediaItem> items;

  int get total => items.length;
  int get videos => items.where((i) => i.isVideo).length;
  int get photos => total - videos;
}

/// 往年今日（那年今日）回忆查询仓库
class MemoriesRepository {
  const MemoriesRepository({
    MethodChannel? channel,
    this.loader,
  }) : _channel = channel ?? const MethodChannel('cn.fanpian/round');

  final MethodChannel _channel;
  final Future<List<MediaItem>> Function(int month, int day)? loader;

  /// 查询历年在 [month] 月 [day] 日拍摄的所有照片和视频，按年份由近到远分组。
  Future<List<YearMemories>> loadForDay(int month, int day) async {
    final List<MediaItem> items;
    if (loader != null) {
      items = await loader!(month, day);
    } else {
      final raw = await _channel.invokeListMethod<Map<Object?, Object?>>(
        'onThisDay',
        {'month': month, 'day': day},
      );
      items = [
        for (final row in raw ?? const <Map<Object?, Object?>>[])
          MediaItem.fromStore(row),
      ];
    }

    final byYear = <int, List<MediaItem>>{};
    for (final item in items) {
      (byYear[item.createdAt.year] ??= []).add(item);
    }
    final years = byYear.keys.toList()..sort((a, b) => b.compareTo(a));
    return [
      for (final y in years)
        YearMemories(
          year: y,
          items: byYear[y]!
            ..sort((a, b) => b.createdAt.compareTo(a.createdAt)),
        ),
    ];
  }
}
