import 'package:photo_manager/photo_manager.dart';

import '../models/media_item.dart';
import '../services/media_permission_service.dart';

/// 相册仓库 —— 所有 MediaStore 访问都收在这里
///
/// photo_manager 3.12 的关键约束（实测 API，非文档猜测）：
/// - [AssetPathEntity.getAssetListPaged] **不接受** filterOption，
///   筛选条件必须在创建 AssetPathEntity 时通过 getAssetPathList 传入，
///   或用 AssetPathEntity.fromId(id, filterOption: ...) 重建。
/// - 因此本仓库对每种筛选组合都缓存一条"带 filter 的 path"。
///
/// 设计约束（来自技术方案）：
/// - 分页拉取，pageSize 50~80，绝不一次性载入全库
/// - 只取缩略图，不读原图
/// - 结束整理后调用 clearFileCache() 释放缓存
class MediaRepository {
  MediaRepository({this.pageSize = 60, MediaPermissionService? perm})
      : _perm = perm ?? const MediaPermissionService();

  final int pageSize;
  final MediaPermissionService _perm;

  MediaPermissionService get permission => _perm;

  /// 所有照片这条 path 的 id（用于按不同 filter 重建）
  String? _allPathId;

  /// 缓存：(filter, sort) → 带 filter 的 path
  final Map<String, AssetPathEntity> _pathCache = {};

  static String _key(MediaFilter f, SortMode s) => '${f.name}_${s.name}';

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
    final paths = await PhotoManager.getAssetPathList(
      type: type,
      onlyAll: false,
      filterOption: FilterOptionGroup(
        orders: [const OrderOption(type: OrderOptionType.createDate, asc: false)],
      ),
    );

    final allPath = paths.where((e) => e.isAll).firstOrNull;
    if (allPath != null) {
      _allPathId = allPath.id;
      // 默认 filter/sort 的 path 直接复用
      _pathCache[_key(MediaFilter.all, SortMode.newest)] = allPath;
    }

    final out = <AlbumItem>[];
    for (final p in paths) {
      if (p.isAll) continue; // 单独处理
      final count = await p.assetCountAsync;
      if (count == 0) continue;
      final first = await p.getAssetListPaged(page: 0, size: 1);
      out.add(AlbumItem(
        id: p.id,
        name: p.name,
        count: count,
        cover: first.isEmpty ? null : MediaItem.fromAsset(first.first),
        lastModified: first.isEmpty ? null : first.first.createDateTime,
      ));
    }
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
  }) async {
    final k = _key(filter, sort);
    final cached = _pathCache[k];
    if (cached != null) return cached;

    // 首次：先拿到 all path id
    _allPathId ??= await _resolveAllPathId();
    final id = _allPathId;
    if (id == null) return null;

    final rebuilt = await AssetPathEntity.fromId(
      id,
      filterOption: buildFilter(filter, sort),
    );
    _pathCache[k] = rebuilt;
    return rebuilt;
  }

  Future<String?> _resolveAllPathId() async {
    final paths = await PhotoManager.getAssetPathList(
      type: RequestType.common,
      onlyAll: true,
    );
    return paths.firstOrNull?.id;
  }

  /// 按相簿 id 取 path（相簿页用）
  Future<AssetPathEntity?> resolveAlbumPath(
    String albumId, {
    MediaFilter filter = MediaFilter.all,
    SortMode sort = SortMode.newest,
  }) async {
    try {
      return await AssetPathEntity.fromId(
        albumId,
        filterOption: buildFilter(filter, sort),
      );
    } catch (_) {
      return null;
    }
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
  static FilterOptionGroup buildFilter(MediaFilter f, SortMode s) {
    final orders = [
      OrderOption(
        type: OrderOptionType.createDate,
        asc: s == SortMode.oldest,
      ),
    ];

    switch (f) {
      case MediaFilter.all:
        return FilterOptionGroup(orders: orders);
      case MediaFilter.photo:
        return FilterOptionGroup(
          orders: orders,
          videoOption: const FilterOption(
            durationConstraint: DurationConstraint(max: Duration.zero),
          ),
        );
      case MediaFilter.video:
        return FilterOptionGroup(
          orders: orders,
          imageOption: const FilterOption(
            sizeConstraint: SizeConstraint(maxWidth: 0, maxHeight: 0),
          ),
        );
      case MediaFilter.screenshot:
      case MediaFilter.selfie:
        // 截图/自拍没有跨 ROM 通用的 MediaStore 字段，
        // 用"类型=图片 + 相簿名过滤"在上层处理（见 album_hint）。
        return FilterOptionGroup(orders: orders);
    }
  }

  // ---------------- 删除 ----------------

  /// 批量物理删除。调用前必须经过待删箱确认。
  Future<List<String>> deleteByIds(List<String> ids) async {
    if (ids.isEmpty) return const [];
    return PhotoManager.editor.deleteWithIds(ids);
  }

  /// 释放缩略图/文件缓存
  Future<void> clearCache() => PhotoManager.clearFileCache();

  /// 判断是否已授予 MANAGE_MEDIA（批量删除免逐条确认）
  Future<bool> canManageMedia() => PhotoManager.canManageMedia();
}

extension _FirstOrNull<T> on Iterable<T> {
  T? get firstOrNull => isEmpty ? null : first;
}
