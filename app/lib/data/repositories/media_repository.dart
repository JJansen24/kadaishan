import 'dart:io';

import 'package:flutter/services.dart';
import 'package:photo_manager/photo_manager.dart';

import '../models/media_item.dart';
import '../services/media_permission_service.dart';

/// 相册仓库 —— 所有 MediaStore 访问都收在这里
///
/// 在创建路径时传入媒体类型和排序，刷新时重新解析时间范围，确保新照片可见。
class MediaRepository {
  MediaRepository({this.pageSize = 60, MediaPermissionService? perm})
    : _perm = perm ?? const MediaPermissionService();

  final int pageSize;
  final MediaPermissionService _perm;

  MediaPermissionService get permission => _perm;

  // ---------------- 权限 ----------------

  Future<MediaAccess> ensurePermission() async {
    var st = await _perm.current();
    if (st == MediaAccess.notDetermined || st == MediaAccess.denied) {
      st = await _perm.request();
    }
    return st;
  }

  // ---------------- 相簿 ----------------

  /// 拉取相簿列表（"所有照片"由调用方决定是否展示）
  Future<List<AlbumItem>> loadAlbums({
    RequestType type = RequestType.common,
  }) async {
    if (Platform.isAndroid && type == RequestType.common) {
      try {
        final rows = await const MethodChannel('cn.fanpian/round')
            .invokeListMethod<Map<Object?, Object?>>('albums');
        if (rows != null) {
          final albums = rows.map((r) {
            final cover = MediaItem.fromStore(
              r['cover'] as Map<Object?, Object?>,
            );
            return AlbumItem(
              id: r['id'] as String,
              name: r['name'] as String,
              count: r['count'] as int,
              cover: cover,
              lastModified: cover.createdAt,
            );
          }).toList();
          return albums..sort((a, b) => b.count.compareTo(a.count));
        }
      } on PlatformException {
        // 兼容不提供 bucket_display_name 等字段的系统。
      } on MissingPluginException {
        // 使用 photo_manager。
      }
    }
    final paths = await PhotoManager.getAssetPathList(
      type: type,
      onlyAll: false,
      filterOption: FilterOptionGroup(
        orders: [
          const OrderOption(type: OrderOptionType.createDate, asc: false),
        ],
      ),
    );

    final out = <AlbumItem>[];
    // 相簿之间有限并发。避免一个慢封面串行阻塞后续所有查询。
    final albums = paths.where((p) => !p.isAll).iterator;
    Future<void> readAlbum() async {
      while (albums.moveNext()) {
        final p = albums.current;
        final count = await p.assetCountAsync;
        if (count == 0) continue;
        final first = await p.getAssetListPaged(page: 0, size: 1);
        out.add(
          AlbumItem(
            id: p.id,
            name: p.name,
            count: count,
            cover: first.isEmpty ? null : MediaItem.fromAsset(first.first),
            lastModified: first.firstOrNull?.createDateTime,
          ),
        );
      }
    }

    await Future.wait(List.generate(3, (_) => readAlbum()));
    out.sort((a, b) => b.count.compareTo(a.count));
    return out;
  }

  /// 全库总数量
  Future<int> totalCount({RequestType type = RequestType.common}) async {
    return PhotoManager.getAssetCount(type: type);
  }

  /// 拿到"所有照片"在指定筛选/排序下的 path
  Future<AssetPathEntity?> resolveAllPath({
    MediaFilter filter = MediaFilter.all,
    SortMode sort = SortMode.newest,
    int days = 0,
  }) async {
    final paths = await PhotoManager.getAssetPathList(
      type: _type(filter),
      onlyAll: true,
      filterOption: buildFilter(sort, days: days),
    );
    return paths.firstOrNull;
  }

  static RequestType _type(MediaFilter filter) => switch (filter) {
    MediaFilter.all => RequestType.common,
    MediaFilter.video => RequestType.video,
    _ => RequestType.image,
  };

  /// 按相簿 id 取 path（相簿页用）
  Future<AssetPathEntity?> resolveAlbumPath(
    String albumId, {
    MediaFilter filter = MediaFilter.all,
    SortMode sort = SortMode.newest,
    int days = 0,
  }) async {
    try {
      return await AssetPathEntity.fromId(
        albumId,
        type: _type(filter),
        filterOption: buildFilter(sort, days: days),
      );
    } catch (_) {
      return null;
    }
  }

  /// 卡片走原生批量查询，避免每一轮都从第 0 页开始解包已看过的媒体。
  /// 不支持此通道的环境沿用 photo_manager 分页查询。
  Future<List<MediaItem>?> readRound({
    required MediaFilter filter,
    required SortMode sort,
    required int days,
    DateTime? day,
    required int limit,
    required Set<String> excluded,
    required List<String> ids,
    String? album,
  }) async {
    if (!Platform.isAndroid) return null;
    final live = filter == MediaFilter.motion;
    final channel = live
        ? const MethodChannel('cn.fanpian/types')
        : const MethodChannel('cn.fanpian/round');
    final now = DateTime.now();
    try {
      final rows = await channel.invokeListMethod<Map<Object?, Object?>>(
        live ? 'motion' : 'read',
        {
          'filter': filter.name,
          'sort': sort.name,
          'limit': limit,
          'excluded': excluded.toList(),
          'album': album,
          'ids': ids,
          if (day != null) ...{
            'since': day.millisecondsSinceEpoch,
            'until': DateTime(
              day.year,
              day.month,
              day.day + 1,
            ).millisecondsSinceEpoch,
          },
          if (days > 0 && day == null)
            'since': DateTime(
              now.year,
              now.month,
              now.day - days + 1,
            ).millisecondsSinceEpoch,
        },
      );
      return rows?.map(MediaItem.fromStore).toList();
    } on MissingPluginException {
      return null;
    } on PlatformException {
      if (sort == SortMode.largest ||
          day != null ||
          ![
            MediaFilter.all,
            MediaFilter.photo,
            MediaFilter.video,
          ].contains(filter)) {
        rethrow;
      }
      return null;
    }
  }

  /// 相簿只读分页，不查询整理记录、待删箱或时间范围。
  Future<({List<MediaItem> items, int total})> browse({
    String? album,
    required MediaFilter filter,
    required int pageIndex,
  }) async {
    if (Platform.isAndroid) {
      try {
        final result = await const MethodChannel('cn.fanpian/round')
            .invokeMapMethod<String, Object?>('browse', {
              'album': album,
              'filter': filter.name,
              'offset': pageIndex * pageSize,
              'limit': pageSize,
            });
        if (result != null) {
          final rows = (result['items'] as List).cast<Map<Object?, Object?>>();
          return (
            items: rows.map(MediaItem.fromStore).toList(),
            total: result['total'] as int,
          );
        }
      } on MissingPluginException {
        // 兼容无批量读取通道的设备。
      } on PlatformException {
        // 个别媒体库不支持通道查询的字段或排序方式。
      }
    }
    final path = album == null
        ? await resolveAllPath(filter: filter)
        : await resolveAlbumPath(album, filter: filter);
    if (path == null) return (items: <MediaItem>[], total: 0);
    final total = await path.assetCountAsync;
    final items = await page(path: path, page: pageIndex);
    return (items: items, total: total);
  }

  /// 保留收藏顺序，跳过已失效的 ID，读取失败不修改收藏。
  Future<List<MediaItem>> favoritesById(List<String> ids) async {
    if (ids.isEmpty) return [];
    final rows = await readRound(
      filter: MediaFilter.all,
      sort: SortMode.newest,
      days: 0,
      limit: ids.length,
      excluded: const {},
      ids: ids,
    );
    final byId = <String, MediaItem>{};
    if (rows == null) {
      for (final id in ids) {
        final item = await MediaItem.byId(id);
        if (item != null) byId[id] = item;
      }
    } else {
      for (final item in rows) {
        byId[item.id] = item;
      }
    }
    return ids.map((id) => byId[id]).whereType<MediaItem>().toList();
  }

  // ---------------- 分页取图 ----------------

  Future<List<MediaItem>> page({
    required AssetPathEntity path,
    required int page,
  }) async {
    final entities = await path.getAssetListPaged(page: page, size: pageSize);
    return entities.map(MediaItem.fromAsset).toList();
  }

  /// 取某个 path 下全部 id（分页聚合，用于"已看过"判断）
  Future<List<String>> allIds({required AssetPathEntity path}) async {
    final ids = <String>[];
    var page = 0;
    while (true) {
      final batch = await path.getAssetListPaged(page: page, size: 200);
      if (batch.isEmpty) break;
      ids.addAll(batch.map((e) => e.id));
      if (batch.length < 200) break;
      page++;
    }
    return ids;
  }

  /// 构造 filter —— 这是唯一决定排序/类型的地方
  static FilterOptionGroup buildFilter(SortMode s, {int days = 0}) {
    final orders = [
      OrderOption(type: OrderOptionType.createDate, asc: s == SortMode.oldest),
    ];

    final now = DateTime.now();
    return FilterOptionGroup(
      orders: orders,
      createTimeCond: days <= 0
          ? null
          : DateTimeCond(
              min: DateTime(now.year, now.month, now.day - days + 1),
              max: now,
            ),
    );
  }

  // ---------------- 删除 ----------------

  Future<Map<String, int>> fileSizes(List<String> ids) async {
    if (!Platform.isAndroid || ids.isEmpty) return const {};
    try {
      return await const MethodChannel('cn.fanpian/round')
              .invokeMapMethod<String, int>('sizes', {'ids': ids}) ??
          const {};
    } on PlatformException {
      return const {};
    } on MissingPluginException {
      return const {};
    }
  }

  /// 仅由待删箱发起。按系统版本与媒体管理权限选择系统或应用内确认。
  Future<List<String>> deleteByIds(List<String> ids) async {
    if (ids.isEmpty) return const [];
    return PhotoManager.editor.deleteWithIds(ids);
  }

  /// 释放缩略图/文件缓存
  Future<void> clearCache() => PhotoManager.clearFileCache();
}

extension _FirstOrNull<T> on Iterable<T> {
  T? get firstOrNull => isEmpty ? null : first;
}
