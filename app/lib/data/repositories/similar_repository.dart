import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:photo_manager/photo_manager.dart';

import '../../core/device_profile.dart';
import '../models/media_item.dart';
import '../services/fingerprint_index.dart';
import '../services/similarity.dart';
import 'media_repository.dart';

/// 一组相似的媒体（UI 用）
class SimilarGroupView {
  SimilarGroupView({
    required this.items,
    required this.bestIndex,
    required this.selectedIds,
  });

  final List<MediaItem> items;

  /// 推荐保留的那张（通常是清晰度/尺寸最好或最早的一张）
  final int bestIndex;

  /// 默认勾选删除的 id
  final Set<String> selectedIds;

  bool ignored = false;

  int get count => items.length;
}

Future<Uint8List?> _readSample(MediaItem item) =>
    item.asset.thumbnailDataWithSize(
      const ThumbnailSize.square(DeviceProfile.pHashSample),
      quality: 70,
    );

class SimilarRepository {
  SimilarRepository({
    MediaRepository? repo,
    FingerprintIndex? index,
    this.readSample = _readSample,
    int? concurrency,
  }) : _repo = repo ?? MediaRepository(pageSize: 160),
       _index = index ?? FingerprintIndex(),
       _concurrency = concurrency ?? DeviceProfile.thumbConcurrency;

  final MediaRepository _repo;
  final FingerprintIndex _index;
  final Future<Uint8List?> Function(MediaItem) readSample;
  final int _concurrency;
  final status = ValueNotifier((progress: 0.0, label: '准备中'));
  int _generation = 0;
  int indexed = 0;
  int reused = 0;
  int skipped = 0;

  Future<void> checkpoint() => _index.flush();

  void cancel() {
    _generation++;
    unawaited(_index.flush());
  }

  void dispose() {
    cancel();
    status.dispose();
  }

  Future<List<SimilarGroupView>> scan({
    int? scanLimit,
    bool Function(String)? exclude,
    void Function(List<SimilarGroupView>)? onSnapshot,
  }) async {
    final clock = Stopwatch()..start();
    final run = ++_generation;
    bool active() => run == _generation;
    indexed = reused = skipped = 0;
    status.value = (progress: 0.0, label: '读取照片');
    final path = await _repo.resolveAllPath(filter: MediaFilter.photo);
    if (!active() || path == null) return [];
    await _index.open();
    final candidates = <String, MediaItem>{};
    final pending = <MediaItem>[];
    final hashes = <String, Fingerprint>{};
    for (
      var page = 0;
      active() && (scanLimit == null || candidates.length < scanLimit);
      page++
    ) {
      final batch = await _repo.page(path: path, page: page);
      if (!active()) return [];
      if (batch.isEmpty) break;
      status.value = (
        progress: 0.0,
        label: '读取照片  ${candidates.length + batch.length}',
      );
      for (final item in batch) {
        if (item.isVideo || candidates.containsKey(item.id)) continue;
        candidates[item.id] = item;
        final hash = _index.lookup(item);
        if (hash == null) {
          pending.add(item);
        } else {
          hashes[item.id] = hash;
        }
        if (candidates.length == scanLimit) break;
      }
    }
    if (!active()) return [];
    reused = hashes.length;
    final total = candidates.length;
    const calculator = SimilarityCalculator();
    void report(int done) {
      status.value = (
        progress: total == 0 ? 0.0 : 0.92 * done / total,
        label: '建立指纹  $done / $total',
      );
    }

    report(reused);
    final preview = Stopwatch()..start();
    var nextPreview = 512;
    Future<void> publish() async {
      if (onSnapshot == null || hashes.length < 2) return;
      final current = await _match(candidates, hashes, exclude);
      if (active() && current.isNotEmpty) onSnapshot(current);
      preview.reset();
    }

    if (pending.isNotEmpty && reused > 1) await publish();
    if (!active()) return [];

    // 上一批在 isolate 内解码时读取下一批，不在内存中堆积全库 JPEG。
    Future<List<HashInput>>? reading;
    for (var start = 0; start < pending.length; start += calculator.batchSize) {
      final slice =
          await (reading ??
              _read(pending, start, calculator.batchSize, active));
      if (!active()) return [];
      final next = start + calculator.batchSize;
      if (next < pending.length) {
        reading = _read(pending, next, calculator.batchSize, active);
      }
      final computed = await calculator.computePairs(slice);
      if (!active()) return [];
      for (final entry in computed.entries) {
        _index.put(candidates[entry.key]!, entry.value);
      }
      hashes.addAll(computed);
      report(reused + next.clamp(0, pending.length));
      if (next < pending.length) {
        // 索引为整体快照，避免每 32 张就反复重写整库或比对全部指纹。
        if (start == 0 || next % 1024 == 0) await checkpoint();
        if (!active()) return [];
        // 大图库逐渐拉开中间结果的间隔，避免反复比对同一批照片。
        if ((start == 0 && reused < 2) ||
            (next >= nextPreview && preview.elapsedMilliseconds >= 4000)) {
          await publish();
          nextPreview = next + (hashes.length ~/ 2).clamp(512, 8192);
        }
        if (!active()) return [];
      }
    }
    if (scanLimit == null) _index.retain(candidates.values);
    final writing = _index.flush();
    indexed = hashes.length;
    skipped = total - indexed;
    status.value = (progress: 0.94, label: '比对相似照片');
    final result = await _match(candidates, hashes, exclude);
    await writing;
    if (!active()) return [];
    // 仅补齐最终相似组的大小，避免每张照片都发起文件请求。
    final sizes = await _repo.fileSizes([
      for (final group in result)
        for (final m in group.items)
          if (m.sizeBytes == null) m.id,
    ]);
    if (!active()) return [];
    for (final group in result) {
      for (final (i, item) in group.items.indexed) {
        final bytes = sizes[item.id];
        if (bytes != null) {
          group.items[i] = MediaItem.fromAsset(item.asset, sizeBytes: bytes);
        }
      }
    }
    if (kDebugMode) {
      debugPrint(
        'FanPian scan indexed=$indexed reused=$reused skipped=$skipped elapsedMs=${clock.elapsedMilliseconds}',
      );
    }
    status.value = (progress: 1.0, label: '完成');
    return result;
  }

  Future<List<SimilarGroupView>> _match(
    Map<String, MediaItem> candidates,
    Map<String, Fingerprint> hashes,
    bool Function(String)? exclude,
  ) async {
    // 保持相册顺序，避免并行完成顺序、缓存命中影响推荐保留项。
    final ordered = <PhotoSignature>[
      for (final item in candidates.values)
        if (hashes.containsKey(item.id) && !(exclude?.call(item.id) ?? false))
          (
            id: item.id,
            hash: hashes[item.id]!,
            ratio: item.width > 0 && item.height > 0 ? item.aspectRatio : null,
            time: item.createdAt.millisecondsSinceEpoch,
          ),
    ];
    final groups = await compute(matchPhotos, ordered);
    return groups.map((group) {
      final items = group.members.map((id) => candidates[id]!).toList();
      items.sort((a, b) {
        final area = (b.width * b.height).compareTo(a.width * a.height);
        return area != 0 ? area : a.id.compareTo(b.id);
      });
      return SimilarGroupView(
        items: items,
        bestIndex: 0,
        selectedIds: items.skip(1).map((item) => item.id).toSet(),
      );
    }).toList();
  }

  Future<List<HashInput>> _read(
    List<MediaItem> items,
    int start,
    int size,
    bool Function() active,
  ) async {
    final result = <HashInput>[];
    final end = (start + size).clamp(0, items.length);
    var cursor = start;
    Future<void> worker() async {
      while (active() && cursor < end) {
        final item = items[cursor++];
        try {
          final bytes = await readSample(item);
          if (bytes != null) result.add((id: item.id, bytes: bytes));
        } catch (_) {
          // 文件可能被移动或授权已变化，留给下次扫描重试。
        }
      }
    }

    await Future.wait(List.generate(_concurrency, (_) => worker()));
    return result;
  }
}
