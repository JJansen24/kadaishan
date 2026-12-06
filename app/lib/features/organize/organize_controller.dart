import 'package:flutter/foundation.dart';

import '../../data/models/media_item.dart';
import '../../data/repositories/media_repository.dart';
import '../../data/repositories/trash_bin.dart';
import '../../data/services/media_permission_service.dart';

/// 整理会话的运行阶段
enum OrganizeStage { needPermission, loading, swiping, finished, empty, error }

/// 整理页的状态与业务逻辑
///
/// 核心流程（对应技术方案里的"滑动只标记，不动文件"）：
///   滑动 → 标记进待删箱 → 一轮结束 → 战报 → 用户确认后才 deleteByIds
class OrganizeController extends ChangeNotifier {
  OrganizeController({MediaRepository? repo, TrashBin? trash})
      : _repo = repo ?? MediaRepository(),
        _trash = trash ?? TrashBin();

  final MediaRepository _repo;
  final TrashBin _trash;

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
  int _deletedTotal = 0;

  // ---------------- 只读视图 ----------------
  int get total => _queue.length;
  int get seen => _cursor;
  int get deletedThisRound => _marked.length;
  int get favThisRound => _favs.length;
  int get deletedTotal => _deletedTotal;

  MediaItem? get currentItem => _cursor < _queue.length ? _queue[_cursor] : null;
  MediaItem? get nextItem1 => _cursor + 1 < _queue.length ? _queue[_cursor + 1] : null;
  MediaItem? get nextItem2 => _cursor + 2 < _queue.length ? _queue[_cursor + 2] : null;

  bool get hasMore => _cursor < _queue.length;
  double get progress => total == 0 ? 0 : _cursor / total;

  int get markedBytes => _marked.fold(0, (s, e) => s + sizeOf(e));
  double get markedMb => markedBytes / (1024 * 1024);

  /// 本轮耗时（秒）
  DateTime? _roundStart;
  Duration get roundDuration =>
      _roundStart == null ? Duration.zero : DateTime.now().difference(_roundStart!);

  /// 粗估文件大小（photo_manager 拿不到 size 时按类型给默认值）
  static int sizeOf(MediaItem m) => m.isVideo ? 12 * 1024 * 1024 : 3 * 1024 * 1024;

  // ---------------- 生命周期 ----------------

  Future<void> init() async {
    _stage = OrganizeStage.loading;
    _notify();

    await _trash.load();

    _access = await _repo.ensurePermission();
    if (!_access.canRead) {
      _stage = OrganizeStage.needPermission;
      _notify();
      return;
    }

    await _buildRound();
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

  /// 权限被拒后重试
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
          if (_trash.contains(m.id)) continue; // 已在待删箱的跳过
          _queue.add(m);
        }
        page++;
      }

      if (_sort == SortMode.random) _queue.shuffle();

      _roundStart = DateTime.now();
      _stage = _queue.isEmpty ? OrganizeStage.empty : OrganizeStage.swiping;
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
    await _trash.add(m.id, sizeBytes: sizeOf(m), title: m.title);
    _advance();
  }

  void keep() => _advance();

  Future<void> favorite() async {
    final m = currentItem;
    if (m == null) return;
    _favs.add(m);
    _advance();
  }

  /// 撤销上一个决策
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
    if (_stage == OrganizeStage.finished) _stage = OrganizeStage.swiping;
    _notify();
  }

  void _advance() {
    _cursor++;
    if (_cursor >= _queue.length) _stage = OrganizeStage.finished;
    _notify();
  }

  Future<void> nextRound() => _buildRound();

  void setFilter(MediaFilter f) {
    if (_filter == f) return;
    _filter = f;
    _buildRound();
  }

  void setSort(SortMode s) {
    if (_sort == s) return;
    _sort = s;
    _buildRound();
  }

  /// 物理删除待删箱里的这些 id
  Future<int> commitDelete(List<String> ids) async {
    final ok = await _repo.deleteByIds(ids);
    await _trash.removeDeleted(ok);
    _deletedTotal += ok.length;
    await _repo.clearCache();
    _notify();
    return ok.length;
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
