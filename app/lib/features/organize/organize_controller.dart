import 'dart:collection';
import 'dart:async';

import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter/foundation.dart';
import 'package:photo_manager/photo_manager.dart';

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
    this._filter = MediaFilter.all,
    this.albumId,
    this.albumName,
  }) : _repo = repo ?? MediaRepository(),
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

  int roundLimit = 16;
  int days = 0;
  static const periods = {0: '全部时间', 1: '今天', 7: '近 7 天', 30: '近 30 天'};

  bool rightFavorite = false;
  Timer? _pendingSave;
  Future<void> _writing = Future.value();

  Future<void> configure(
    int limit,
    SortMode sort,
    bool favoriteRight,
    int period,
  ) async {
    final reload = limit != roundLimit || sort != _sort || period != days;
    if (reload) await flush();
    if (_disposed) return;
    roundLimit = limit;
    days = period;
    _sort = sort;
    rightFavorite = favoriteRight;
    final sp = await SharedPreferences.getInstance();
    await Future.wait([
      sp.setInt('round_limit', limit),
      sp.setInt('round_days', period),
      sp.setBool('right_favorite', favoriteRight),
      sp.setString('organize_sort', sort.name),
    ]);
    if (reload) {
      _resumable = null;
      await nextRound();
    } else {
      _notify();
    }
  }

  /// 限定只整理某个相簿；为 null 表示「所有照片」
  final String? albumId;
  final String? albumName;

  /// 供 UI 显示的整理范围标题
  String get scopeLabel => albumName ?? '所有照片';

  final MediaFilter _filter;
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

  /// 本轮是否因为"看过的都已筛完"而自动重置了 seen
  bool _autoResetSeen = false;
  bool get autoResetSeen => _autoResetSeen;

  /// 上次是否有可恢复的进度
  OrganizeProgress? _resumable;
  OrganizeProgress? get resumable => _resumable;

  // ---------------- 只读视图 ----------------
  int get total => _queue.length;
  int get seen => _cursor;
  int get deletedThisRound => _marked.length;
  int get favThisRound => _favs.length;

  /// 供预加载器读取的队列快照（只读）
  late final List<MediaItem> queueSnapshot = UnmodifiableListView(_queue);

  MediaItem? get currentItem =>
      _cursor < _queue.length ? _queue[_cursor] : null;
  MediaItem? get nextItem1 =>
      _cursor + 1 < _queue.length ? _queue[_cursor + 1] : null;
  MediaItem? get nextItem2 =>
      _cursor + 2 < _queue.length ? _queue[_cursor + 2] : null;

  bool get hasMore => _cursor < _queue.length;
  double get progress => total == 0 ? 0 : _cursor / total;

  int get markedBytes => _marked.fold(0, (s, e) => s + sizeOf(e));
  double get markedMb => markedBytes / (1024 * 1024);

  DateTime? _roundStart;
  Duration get roundDuration => _roundStart == null
      ? Duration.zero
      : DateTime.now().difference(_roundStart!);

  static int sizeOf(MediaItem m) =>
      m.isVideo ? 12 * 1024 * 1024 : 3 * 1024 * 1024;

  String get _signature =>
      '${albumId ?? ""}:${_filter.name}:${_sort.name}:$roundLimit${days == 0 ? "" : ":$days"}';
  int _generation = 0;

  // ---------------- 生命周期 ----------------

  Future<void> init() async {
    try {
      await _initialize();
    } catch (error) {
      _error = error.toString();
      _stage = OrganizeStage.error;
      _notify();
    }
  }

  Future<void> _initialize() async {
    _stage = OrganizeStage.loading;
    _notify();

    final sp = await SharedPreferences.getInstance();
    rightFavorite = sp.getBool('right_favorite') ?? false;
    final period = sp.getInt('round_days');
    if (periods.containsKey(period)) days = period!;
    final limit = sp.getInt('round_limit');
    if (const [16, 50, 300].contains(limit)) roundLimit = limit!;
    _sort =
        SortMode.values
            .where((s) => s.name == sp.getString('organize_sort'))
            .firstOrNull ??
        SortMode.newest;
    if (!_trash.isLoaded) await _trash.load();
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
    if (saved != null &&
        saved.cursor > 0 &&
        albumId == null &&
        saved.queueSignature == 'all:newest:300' &&
        !sp.containsKey('round_limit')) {
      roundLimit = 300;
      await sp.setInt('round_limit', roundLimit);
    }
    if (saved != null &&
        saved.cursor > 0 &&
        saved.cursor < roundLimit &&
        (saved.queueSignature == _signature ||
            (albumId == null && ':${saved.queueSignature}' == _signature))) {
      _resumable = saved;
    }

    await _buildRound();
  }

  Future<void> resume() async {
    final saved = _resumable;
    _resumable = null;
    if (saved != null) await _buildRound(saved: saved);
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

  Future<void> _buildRound({OrganizeProgress? saved}) async {
    if (_disposed) return;
    final run = ++_generation;
    _stage = OrganizeStage.loading;
    _notify();
    try {
      final path = await _resolvePath();
      if (run != _generation) return;
      _queue.clear();
      _marked.clear();
      _favs.clear();
      _cursor = 0;
      _autoResetSeen = false;
      if (path == null) {
        _stage = OrganizeStage.empty;
        _notify();
        return;
      }

      final skipped = <MediaItem>[];
      final marked = saved?.markedIds.toSet() ?? <String>{};
      final favs = saved?.favIds.toSet() ?? <String>{};
      final ids = <String>{};
      final restoreIds = saved?.queueIds.toSet() ?? <String>{};
      final restoring = restoreIds.isNotEmpty;
      final restored = <String, MediaItem>{};
      final missing = restoreIds
          .where((id) => _trash.contains(id) && !marked.contains(id))
          .toSet();
      restoreIds.removeAll(missing);
      for (var page = 0; _queue.length < roundLimit; page++) {
        final batch = await _repo.page(path: path, page: page);
        if (run != _generation) return;
        if (_stage == OrganizeStage.finished) return;
        if (batch.isEmpty) break;
        if (_sort == SortMode.random && !restoring) batch.shuffle();
        for (final m in batch) {
          if (restoring) {
            if (restoreIds.contains(m.id) &&
                (!_trash.contains(m.id) || marked.contains(m.id))) {
              restored[m.id] = m;
            }
            continue;
          }
          if (!ids.add(m.id)) continue;
          if (_trash.contains(m.id) && !marked.contains(m.id)) continue;
          if (saved == null && skipSeen && _seen.contains(m.id)) {
            if (skipped.length < roundLimit) skipped.add(m);
            continue;
          }
          _queue.add(m);
          if (_queue.length == roundLimit) break;
        }
        if (restoring && restored.length == restoreIds.length) break;
        // 首屏可用就展示。后台补满本轮，用户已滑到末尾则保留战报。
        if (_queue.isNotEmpty &&
            saved == null &&
            _sort != SortMode.random &&
            _stage == OrganizeStage.loading) {
          _roundStart = DateTime.now();
          _stage = OrganizeStage.swiping;
          _notify();
        }
      }
      if (_queue.isEmpty && skipped.isNotEmpty) {
        // 局部范围耗尽时只重置该范围，保留其它相簿与日期的进度。
        _seen.removeAll(ids);
        await _progress.saveSeen(_seen);
        if (run != _generation) return;
        _queue.addAll(skipped);
        _autoResetSeen = true;
      }
      if (restoring) {
        _queue.addAll(
          saved!.queueIds.map((id) => restored[id]).whereType<MediaItem>(),
        );
        _cursor = saved.queueIds
            .take(saved.cursor)
            .where(restored.containsKey)
            .length;
      } else if (_sort == SortMode.random) {
        _queue.shuffle();
      }
      if (saved != null) {
        if (!restoring) _cursor = saved.cursor.clamp(0, total);
        _marked.addAll(
          _queue.take(_cursor).where((m) => marked.contains(m.id)),
        );
        _favs.addAll(_queue.take(_cursor).where((m) => favs.contains(m.id)));
      }
      if (_stage == OrganizeStage.loading) _roundStart = DateTime.now();
      _stage = _queue.isEmpty
          ? OrganizeStage.empty
          : hasMore
          ? OrganizeStage.swiping
          : OrganizeStage.finished;
    } catch (e) {
      if (run != _generation) return;
      _error = e.toString();
      _stage = OrganizeStage.error;
    }
    _notify();
  }

  /// 从相似页返回时，剔除已放进待删箱的未处理照片。
  void reconcileTrash() {
    if (_stage != OrganizeStage.swiping) return;
    final remaining = _queue
        .skip(_cursor)
        .where((m) => !_trash.contains(m.id))
        .toList();
    _queue.replaceRange(_cursor, total, remaining);
    if (!hasMore) {
      _stage = _cursor == 0 ? OrganizeStage.empty : OrganizeStage.finished;
    }
    _notify();
  }

  /// 按当前范围解析 AssetPathEntity：
  /// 指定了相簿就取该相簿，否则取「所有照片」
  Future<AssetPathEntity?> _resolvePath() async {
    final id = albumId;
    if (id != null && id.isNotEmpty) {
      final p = await _repo.resolveAlbumPath(
        id,
        filter: _filter,
        sort: _sort,
        days: days,
      );
      return p;
    }
    return _repo.resolveAllPath(filter: _filter, sort: _sort, days: days);
  }

  // ---------------- 交互 ----------------

  Future<void> markDelete() async {
    final m = currentItem;
    if (m == null) return;
    _marked.add(m);
    _seen.add(m.id);
    await Future.wait([
      _trash.add(m.id, sizeBytes: sizeOf(m), title: m.title),
      _advance(),
    ]);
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
    Future<void>? restoring;
    if (_marked.isNotEmpty && _marked.last.id == m.id) {
      _marked.removeLast();
      restoring = _trash.restore(m.id);
    }
    if (_favs.isNotEmpty && _favs.last.id == m.id) {
      _favs.removeLast();
    }
    _seen.remove(m.id);
    if (_stage == OrganizeStage.finished) _stage = OrganizeStage.swiping;
    _notify();
    await _scheduleProgress();
    await restoring;
  }

  Future<void> _advance() async {
    _resumable = null;
    _cursor++;
    if (_cursor >= _queue.length) _stage = OrganizeStage.finished;
    _notify();
    await _scheduleProgress();
  }

  Future<void> nextRound() async {
    await flush();
    _resumable = null;
    await _progress.clearProgress();
    await _buildRound();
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

  // 连续翻页合并短时间内的写入，离开页面、切换轮次或切后台立即提交。
  Future<void> _scheduleProgress() async {
    _pendingSave?.cancel();
    _pendingSave = Timer(const Duration(milliseconds: 650), flush);
    if (_stage == OrganizeStage.finished || _cursor % 16 == 0) await flush();
  }

  Future<void> flush() {
    if (_pendingSave == null) return _writing;
    _pendingSave!.cancel();
    _pendingSave = null;
    return _writing = _persistProgress();
  }

  Future<void> _persistProgress() async {
    if (_queue.isEmpty) return;
    await Future.wait([
      _progress.saveSeen(_seen),
      if (_stage == OrganizeStage.finished || _cursor == 0)
        _progress.clearProgress()
      else
        _progress.save(
          OrganizeProgress(
            queueSignature: _signature,
            cursor: _cursor,
            queueIds: _queue.map((item) => item.id).toList(),
            markedIds: _marked.map((e) => e.id).toList(),
            favIds: _favs.map((e) => e.id).toList(),
            seenIds: _seen,
            filter: _filter.name,
            sort: _sort.name,
            updatedAt: DateTime.now(),
          ),
          includeSeen: false,
        ),
    ]);
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  bool _disposed = false;

  @override
  void dispose() {
    unawaited(flush());
    _disposed = true;
    _generation++;
    super.dispose();
  }
}
