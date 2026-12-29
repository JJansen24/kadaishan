import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:path_provider/path_provider.dart';

import '../models/media_item.dart';
import 'review_catalog.dart';
import 'review_protection.dart';

typedef _Stamp = ({String version, int generation});
typedef _Snapshot = ({_Stamp stamp, List<CatalogEntry> entries});

/// 只缓存可重建的媒体元数据。已看、收藏、保护与待删状态每次重新判断。
class ReviewIndex {
  ReviewIndex({this.cacheFile});
  final File? cacheFile;

  Future<_Stamp?> _stamp() async {
    final raw = await catalogChannel.invokeMapMethod<String, dynamic>(
      'catalogStamp',
    );
    if (raw == null) return null;
    return (
      version: raw['version'] as String,
      generation: raw['generation'] as int,
    );
  }

  Future<List<CatalogEntry>> read({
    required bool fullAccess,
    required bool Function(int) onProgress,
  }) async {
    Future<List<CatalogEntry>> pages([int? since]) async {
      final entries = <CatalogEntry>[];
      await for (final batch in CatalogEntry.pages(since: since)) {
        entries.addAll(batch);
        if (!onProgress(entries.length)) break;
      }
      return entries;
    }

    if (!fullAccess) return pages();
    File file;
    _Stamp? stamp;
    try {
      stamp = await _stamp();
      if (stamp == null) return await pages();
      file =
          cacheFile ??
          File('${(await getTemporaryDirectory()).path}/review-index-v1.json');
    } catch (_) {
      return pages();
    }
    final cached = await _readSnapshot(file.path);
    if (!onProgress(0)) return [];
    if (cached?.stamp == stamp) {
      // 读取大索引时可能切换了媒体库或授权，返回前重新核实。
      try {
        if (await _stamp() == stamp) return cached!.entries;
      } catch (_) {
        // 系统不支持版本核对时，沿用原有的授权分页。
      }
      return pages();
    }
    List<CatalogEntry>? next;
    if (cached != null &&
        cached.stamp.version == stamp.version &&
        cached.stamp.generation < stamp.generation) {
      try {
        final changes = await pages(cached.stamp.generation);
        if (!onProgress(changes.length)) return [];
        final ids = await catalogChannel.invokeListMethod<int>('catalogIds');
        if (ids != null) {
          final byId = {
            for (final e in cached.entries) e.id: e,
            for (final e in changes) e.id: e,
          };
          // 系统重新暴露了一个旧 ID 时，增量可能缺行，回退至完整读取。
          next = [for (final id in ids) byId[id.toString()]!];
        }
      } catch (_) {
        next = null;
      }
    }
    next ??= await pages();
    if (!onProgress(next.length)) return [];
    _Stamp? end;
    try {
      end = await _stamp();
    } catch (_) {
      return pages();
    }
    // 读取跨越了系统变更时，不给这个快照打上已同步的标记。
    if (end != stamp) return pages();
    try {
      await _writeSnapshot(file.path, stamp, next);
    } catch (_) {
      // 临时存储不可用不影响本次整理。
    }
    return next;
  }
}

// 编解码在后台进行，避免大相册的 JSON 分配阻塞界面。
Future<_Snapshot?> _readSnapshot(String path) async {
  if (!await File(path).exists()) return null;
  try {
    return await Isolate.run(() {
      final raw = jsonDecode(File(path).readAsStringSync()) as List;
      final rows = raw[2] as List;
      final entries = <CatalogEntry>[];
      for (final List r in rows) {
        final item = MediaItem.fromStore({
          'id': r[0],
          'video': r[1],
          'width': r[2],
          'height': r[3],
          'duration': r[4],
          'created': r[5],
          'modified': r[6],
          'bytes': r[7],
          'title': r[8],
          'orientation': r[9],
        });
        entries.add(
          CatalogEntry(
            item,
            album: r[10] as String?,
            folder: r[11] as String?,
            kind: r[12] as String?,
            added: r[13] as int,
          ),
        );
      }
      return (
        stamp: (version: raw[0] as String, generation: raw[1] as int),
        entries: entries,
      );
    });
  } catch (_) {
    return null;
  }
}

Future<void> _writeSnapshot(
  String path,
  _Stamp stamp,
  List<CatalogEntry> entries,
) => Isolate.run(() {
  final temp = File('$path.${DateTime.now().microsecondsSinceEpoch}.tmp');
  try {
    temp.writeAsStringSync(
      jsonEncode([
        stamp.version,
        stamp.generation,
        [
          for (final e in entries)
            [
              e.id,
              e.item.isVideo,
              e.item.asset.width,
              e.item.asset.height,
              e.item.durationMs,
              e.item.createdAt.millisecondsSinceEpoch,
              e.item.asset.modifiedDateSecond,
              e.bytes,
              e.item.title,
              e.item.asset.orientation,
              e.album,
              e.folder,
              e.kind,
              e.added,
            ],
        ],
      ]),
    );
    temp.renameSync(path);
  } finally {
    if (temp.existsSync()) temp.deleteSync();
  }
});
