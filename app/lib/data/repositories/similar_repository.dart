import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:photo_manager/photo_manager.dart';

import '../models/media_item.dart';
import '../services/similarity.dart';
import 'media_repository.dart';

/// 一组相似的媒体（UI 用）
class SimilarGroupView {
  SimilarGroupView({
    required this.items,
    required this.bestIndex,
    required this.selectedIds,
    required this.releasableBytes,
  });

  final List<MediaItem> items;

  /// 推荐保留的那张（通常是清晰度/尺寸最好或最早的一张）
  final int bestIndex;

  /// 默认勾选删除的 id
  final Set<String> selectedIds;

  final int releasableBytes;

  bool ignored = false;

  int get count => items.length;
  double get releasableMb => releasableBytes / (1024 * 1024);
}

/// 相似照片扫描器
class SimilarRepository {
  SimilarRepository({MediaRepository? repo}) : _repo = repo ?? MediaRepository();

  final MediaRepository _repo;

  /// 扫描进度（0~1）与阶段描述
  final ValueNotifier<double> progress = ValueNotifier(0);
  final ValueNotifier<String> stageLabel = ValueNotifier('准备中');

  bool _cancelled = false;

  void cancel() => _cancelled = true;

  /// 扫描全库，返回相似分组
  ///
  /// [scanLimit] 控制最多扫描多少张（避免几十万张相册卡死），
  /// [threshold] 是 pHash 汉明距离阈值，越小越严格。
  Future<List<SimilarGroupView>> scan({
    int scanLimit = 2000,
    int threshold = 10,
  }) async {
    _cancelled = false;
    progress.value = 0;
    stageLabel.value = '读取相册';

    final path = await _repo.resolveAllPath();
    if (path == null) return [];

    // 1. 收集候选（只取图片，视频不参与相似识别）
    stageLabel.value = '收集照片';
    final candidates = <MediaItem>[];
    var page = 0;
    while (candidates.length < scanLimit) {
      final batch = await _repo.page(path: path, page: page);
      if (batch.isEmpty) break;
      for (final m in batch) {
        if (!m.isVideo) candidates.add(m);
        if (candidates.length >= scanLimit) break;
      }
      page++;
    }
    if (_cancelled || candidates.isEmpty) return [];

    progress.value = 0.1;

    // 2. 取缩略图字节 + 算 pHash
    stageLabel.value = '计算指纹';
    final inputs = <({String id, Uint8List bytes})>[];
    var done = 0;
    for (final m in candidates) {
      if (_cancelled) return [];
      try {
        final bytes = await m.asset.thumbnailDataWithSize(
          const ThumbnailSize.square(160),
          quality: 70,
        );
        if (bytes != null) inputs.add((id: m.id, bytes: bytes));
      } catch (_) {
        // 单张失败不影响整体
      }
      done++;
      progress.value = 0.1 + 0.6 * (done / candidates.length);
      stageLabel.value = '计算指纹 $done/${candidates.length}';
      // 每 8 张让出一次事件循环，让 UI 有机会刷新
      if (done % 8 == 0) await Future<void>.delayed(Duration.zero);
    }
    if (_cancelled || inputs.isEmpty) return [];

    final hashes = await const SimilarityCalculator().computeAll(inputs);
    progress.value = 0.8;

    // 3. 分组
    stageLabel.value = '对比分组';
    final groups = groupSimilar(hashes, threshold: threshold);
    progress.value = 0.9;

    // 4. 组装视图
    stageLabel.value = '整理结果';
    final byId = {for (final m in candidates) m.id: m};
    final out = <SimilarGroupView>[];

    for (final g in groups) {
      final items = g.members.map((id) => byId[id]).whereType<MediaItem>().toList();
      if (items.length < 2) continue;
      // 按分辨率降序，最优 = 最大那张
      items.sort((a, b) => (b.width * b.height).compareTo(a.width * a.height));
      final best = items.first;
      final others = items.skip(1).toList();
      final releasable = others.fold<int>(0, (s, e) => s + 3 * 1024 * 1024);
      out.add(SimilarGroupView(
        items: items,
        bestIndex: 0,
        selectedIds: others.map((e) => e.id).toSet(),
        releasableBytes: releasable,
      ));
      // best 仅用于说明保留哪张
      assert(best.id == items[0].id);
    }

    progress.value = 1;
    stageLabel.value = '完成';
    return out;
  }
}
