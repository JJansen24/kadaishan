import 'package:flutter/foundation.dart';

import '../../data/models/media_item.dart';
import '../../data/repositories/media_repository.dart';
import '../../data/repositories/progress_store.dart';
import '../../data/repositories/trash_bin.dart';
import '../../data/services/media_permission_service.dart';

/// 整理会话的运行阶段
enum OrganizeStage { needPermission, loading, swiping, finished, empty, error }

/// 整理页的状态与业务逻辑
///
/// 核心流程（对应技术方案"滑动只标记，不动文件"）：
///   滑动 → 标记进待删箱 → 一轮结束 → 战报 → 确认后才 deleteByIds
///
/// 进度持久化：
///   - 记录 cursor + marked + seen，退出再进来能接着删
///   - seen 集合让"看过的照片不再出现"（用户最高频需求之一）
class OrganizeController extends ChangeNotifier {
  OrganizeController({
    MediaRepository? repo,
    TrashBin? trash,
    ProgressStore? progress,
  })  : _repo = repo ?? MediaRepository(),
        _trash = trash ?? TrashBin(),
        _progress = progress ?? const ProgressStore();

  final MediaRepository _repo;
  final TrashBin _trash;
  final ProgressStore _progress;

  MediaRepository get repo => _repo;
  TrashBin get trash => _trash;

  // ---------------- 状态 ----------------
  OrganizeStage _stage = OrganizeStage.loading;
  OrganizeStage get stage => _stage;

  MediaAccess _access = MediaAccess.notDetermined;
  MediaAccess get access => _access;

  String? _error;
  String? get error => _error;

  final List<MediaItem> _queue = [];
  int _cursor = 0;

  int roundLimit = 300;

  MediaFilter _filter = MediaFilter.all;
  MediaFilter get filter => _filter;

  SortMode _sort = SortMode.newest;
  SortMode get sort => _sort;

  final List<MediaItem> _marked = [];
  final List<MediaItem> _favs = [];
  final Set<String> _seen = {};

  /// 是否跳过已看过的（默认开）
  bool skipSeen = true;

  int _deletedTotal = 0;
  int get deletedTotal => _deletedTotal;

  /// 上次是否有可恢复的进度
  OrganizeProgress? _resumable;
  OrganizeProgress? get resumable => _resumable;

  // ---------------- 只读视图 ----------------
  int get total => _queue.length;
  int get seen => _cursor;
  int get deletedThisRound => _marked.length;
  int get favThisRound => _favs.length;

  /// 供预加载器读取的队列快照（只读）
  List<MediaItem> get queueSnapshot => List.unmodifiable(_queue);

  MediaItem? get currentItem => _cursor < _queue.length ? _queue[_cursor] : null;
  MediaItem? get nextItem1 => _cursor + 1 < _queue.length ? _queue[_cursor + 1] : null;
  MediaItem? get nextItem2 => _cursor + 2 < _queue.length ? _queue[_cursor + 2] : null;

  bool get hasMore => _cursor < _queue.length;
  double get progress => total == 0 ? 0 : _cursor / total;

  int get markedBytes => _marked.fold(0, (s, e) => s + sizeOf(e));
  double get markedMb => markedBytes / (1024 * 1024);

  DateTime? _roundStart;
  Duration get roundDuration =>
      _roundStart == null ? Duration.zero : DateTime.now().difference(_roundStart!);

  static int sizeOf(MediaItem m) => m.isVideo ? 12 * 1024 * 1024 : 3 * 1024 * 1024;

  String get _signature => '${_filter.name}:${_sort.name}:$roundLimit';

  // ---------------- 生命周期 ----------------

  Future<void> init() async {
    _stage = OrganizeStage.loading;
    _notify();

    await _trash.load();
    _seen.addAll(await _progress.loadSeen());
    _deletedTotal = await _progress.loadDeletedTotal();

    _access = await _repo.ensurePermission();
    if (!_access.canRead) {
      _stage = OrganizeStage.needPermission;
      _notify();
      return;
    }

    // 检查是否有可恢复进度
    final saved = await _progress.load();
    if (saved != null && saved.queueSignature == _signature) {
      _resumable = saved;
    }

    await _buildRound();
  }

  /// 恢复上次进度
  Future<void> resume() async {
    final saved = _resumable;
    if (saved == null) return;
    _resumable = null;
    _stage = OrganizeStage.loading;
    _notify();

    try {
      final path = await _repo.resolveAllPath(filter: _filter, sort: _sort);
      if (path == null) {
        _stage = OrganizeStage.empty;
        _notify();
        return;
      }

      _queue.clear();
      _marked.clear();
      _favs.clear();

      var page = 0;
      while (_queue.length < roundLimit) {
        final batch = await _repo.page(path: path, page: page);
        if (batch.isEmpty) break;
        for (final m in batch) {
          if (_queue.length >= roundLimit) break;
          if (_trash.contains(m.id)) continue;
          _queue.add(m);
        }
        page++;
      }

      if (_sort == SortMode.random) _queue.shuffle();

      // 恢复标记与游标
      final markedSet = saved.markedIds.toSet();
      final favSet = saved.favIds.toSet();
      _cursor = saved.cursor.clamp(0, _queue.length);
      for (var i = 0; i < _cursor && i < _queue.length; i++) {
        final m = _queue[i];
        if (markedSet.contains(m.id)) _marked.add(m);
        if (favSet.contains(m.id)) _favs.add(m);
      }

      _roundStart = DateTime.now();
      _stage = _queue.isEmpty ? OrganizeStage.empty : OrganizeStage.swiping;
    } catch (e) {
      _error = e.toString();
      _stage = OrganizeStage.error;
    }
    _notify();
  }

  /// 放弃恢复，重新开始
  Future<void> discardResume() async {
    _resumable = null;
    await _progress.clearProgress();
    _notify();
  }

  Future<void> refreshPermission() async {
    _access = await _repo.permission.current();
    if (_access.canRead) {
      await _buildRound();
    } else {
      _stage = OrganizeStage.needPermission;
      _notify();
    }
  }

  Future<void> retryPermission() async {
    _access = await _repo.permission.request();
    if (_access.canRead) {
      await _buildRound();
    } else {
      _stage = OrganizeStage.needPermission;
      _notify();
    }
  }

  Future<void> _buildRound() async {
    _stage = OrganizeStage.loading;
    _notify();

    try {
      final path = await _repo.resolveAllPath(filter: _filter, sort: _sort);
      if (path == null) {
        _stage = OrganizeStage.empty;
        _notify();
        return;
      }

      _queue.clear();
      _marked.clear();
      _favs.clear();
      _cursor = 0;

      var page = 0;
      while (_queue.length < roundLimit) {
        final batch = await _repo.page(path: path, page: page);
        if (batch.isEmpty) break;
        for (final m in batch) {
          if (_queue.length >= roundLimit) break;
          if (_trash.contains(m.id)) continue;
          if (skipSeen && _seen.contains(m.id)) continue; // 看过的不再出现
          _queue.add(m);
        }
        page++;
      }

      if (_sort == SortMode.random) _queue.shuffle();

      _roundStart = DateTime.now();
      _stage = _queue.isEmpty ? OrganizeStage.empty : OrganizeStage.swiping;
      await _persistProgress();
    } catch (e) {
      _error = e.toString();
      _stage = OrganizeStage.error;
    }
    _notify();
  }

  // ---------------- 交互 ----------------

  Future<void> markDelete() async {
    final m = currentItem;
    if (m == null) return;
    _marked.add(m);
    _seen.add(m.id);
    await _trash.add(m.id, sizeBytes: sizeOf(m), title: m.title);
    await _advance();
  }

  Future<void> keep() async {
    final m = currentItem;
    if (m == null) return;
    _seen.add(m.id);
    await _advance();
  }

  Future<void> favorite() async {
    final m = currentItem;
    if (m == null) return;
    _favs.add(m);
    _seen.add(m.id);
    await _advance();
  }

  Future<void> undo() async {
    if (_cursor == 0) return;
    _cursor--;
    final m = _queue[_cursor];
    if (_marked.isNotEmpty && _marked.last.id == m.id) {
      _marked.removeLast();
      await _trash.restore(m.id);
    }
    if (_favs.isNotEmpty && _favs.last.id == m.id) {
      _favs.removeLast();
    }
    _seen.remove(m.id);
    if (_stage == OrganizeStage.finished) _stage = OrganizeStage.swiping;
    await _persistProgress();
    _notify();
  }

  Future<void> _advance() async {
    _cursor++;
    if (_cursor >= _queue.length) _stage = OrganizeStage.finished;
    await _persistProgress();
    _notify();
  }

  Future<void> nextRound() async {
    await _progress.clearProgress();
    await _buildRound();
  }

  void setFilter(MediaFilter f) {
    if (_filter == f) return;
    _filter = f;
    _progress.clearProgress();
    _buildRound();
  }

  void setSort(SortMode s) {
    if (_sort == s) return;
    _sort = s;
    _progress.clearProgress();
    _buildRound();
  }

  void setSkipSeen(bool v) {
    if (skipSeen == v) return;
    skipSeen = v;
    _notify();
  }

  /// 物理删除
  Future<int> commitDelete(List<String> ids) async {
    final ok = await _repo.deleteByIds(ids);
    await _trash.removeDeleted(ok);
    _deletedTotal += ok.length;
    await _progress.saveDeletedTotal(_deletedTotal);
    await _repo.clearCache();
    _notify();
    return ok.length;
  }

  /// 清空"看过"记录
  Future<void> resetSeen() async {
    _seen.clear();
    await _progress.clearSeen();
    _notify();
  }

  int get seenCount => _seen.length;

  Future<void> _persistProgress() async {
    await _progress.saveSeen(_seen);
    if (_queue.isEmpty) return;
    await _progress.save(OrganizeProgress(
      queueSignature: _signature,
      cursor: _cursor,
      markedIds: _marked.map((e) => e.id).toList(),
      favIds: _favs.map((e) => e.id).toList(),
      seenIds: _seen,
      filter: _filter.name,
      sort: _sort.name,
      updatedAt: DateTime.now(),
    ));
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  bool _disposed = false;

  @override
  void dispose() {
    _disposed = true;
    _repo.clearCache();
    super.dispose();
  }
}
