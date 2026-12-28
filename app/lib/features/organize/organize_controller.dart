import 'dart:collection';
import 'dart:async';

import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter/foundation.dart';
import 'package:photo_manager/photo_manager.dart';

import '../../data/models/media_item.dart';
import '../../data/repositories/media_repository.dart';
import '../../data/repositories/progress_store.dart';
import '../../data/repositories/trash_bin.dart';
import '../../data/repositories/review_protection.dart';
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

  late FavoriteStore _favorites;
  final MediaRepository _repo;
  final TrashBin _trash;
  String _roundBatch = TrashBin.newBatch();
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
  DateTime? selectedDay;
  static const periods = {0: '全部时间', 1: '今天', 7: '近 7 天', 30: '近 30 天'};

  bool rightFavorite = false;
  Timer? _pendingSave;
  Future<void> _writing = Future.value();

  Future<void> configure(
    int limit,
    SortMode sort,
    bool favoriteRight,
    int period, {
    MediaFilter? type,
    DateTime? date,
    bool updateDate = false,
  }) async {
    final reload =
        (type != null && type != _filter) ||
        (updateDate && selectedDay != date) ||
        limit != roundLimit ||
        sort != _sort ||
        period != days;
    if (reload) await flush();
    if (_disposed) return;
    roundLimit = limit;
    if (type != null) _filter = type;
    if (updateDate || days != period) selectedDay = date;
    days = period;
    _sort = sort;
    rightFavorite = favoriteRight;
    final sp = await SharedPreferences.getInstance();
    await Future.wait([
      sp.setInt('round_limit', limit),
      sp.setInt('round_days', period),
      if (selectedDay == null)
        sp.remove('round_date')
      else
        sp.setString('round_date', selectedDay!.toIso8601String()),
      sp.setBool('right_favorite', favoriteRight),
      sp.setString('organize_sort', sort.name),
    ]);
    if (reload && _access.canRead) {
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

  MediaFilter _filter;
  MediaFilter get filter => _filter;

  SortMode _sort = SortMode.newest;
  SortMode get sort => _sort;

  final List<MediaItem> _marked = [];
  final List<MediaItem> _favs = [];
  final _addedFavorites = <String>{};
  final Set<String> _seen = {};
  // 建议整理是临时队列，不改写首页的进度或看过记录。
  final Set<String> reviewedSuggestions = {};
  Iterable<String> get seenIds => _seen;
  bool reviewed(String id) =>
      _seen.contains(id) || reviewedSuggestions.contains(id);

  Future<void> recordSuggestion(String id) async {
    if (!reviewedSuggestions.add(id)) return;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(
      'reviewed_suggestions',
      reviewedSuggestions.toList(),
    );
  }

  // 专项保留不改变本轮已操作部分，也不丢掉原先的恢复提示。
  Future<void> keepOutsideRound(Iterable<String> ids) async {
    await flush();
    _seen.addAll(ids);
    await _progress.saveSeen(_seen);
    reconcileTrash(external: ids.toSet());
  }

  /// 是否跳过已看过的（默认开）
  bool skipSeen = true;

  int _deletedTotal = 0;
  int get deletedTotal => _deletedTotal;

  final _batches = <int, ({int start, List<MediaItem> before})>{};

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
      m.sizeBytes ?? (m.isVideo ? 12 * 1024 * 1024 : 3 * 1024 * 1024);

  String get _signature =>
      '${albumId ?? ""}:${_filter.name}:${_sort.name}:$roundLimit${selectedDay != null
          ? ":${selectedDay!.toIso8601String()}"
          : days == 0
          ? ""
          : ":$days"}';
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
    _favorites = FavoriteStore(sp);
    reviewedSuggestions.addAll(
      sp.getStringList('reviewed_suggestions') ?? const [],
    );
    rightFavorite = sp.getBool('right_favorite') ?? false;
    selectedDay = DateTime.tryParse(sp.getString('round_date') ?? '');
    final period = sp.getInt('round_days');
    if (periods.containsKey(period)) days = period!;
    final limit = sp.getInt('round_limit');
    if (limit != null && limit >= 10 && limit <= 300) roundLimit = limit;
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
        albumId == null &&
        albumName == null &&
        _filter == MediaFilter.all &&
        saved.queueSignature.startsWith(':')) {
      final type = MediaFilter.values
          .where((f) => f.name == saved.filter)
          .firstOrNull;
      if (type != null &&
          saved.queueSignature ==
              _signature.replaceFirst(':all:', ':${type.name}:')) {
        _filter = type;
      }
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

  Future<void> retryPermission({
    bool includeLocation = true,
    bool includeManageMedia = false,
  }) async {
    _access = await _repo.permission.request();
    if (_access.canRead) {
      // 核心相册授权拿到后再按用户选择补申请照片位置权限（分步请求避免部分 MIUI 机型异常）
      if (includeLocation) {
        try {
          await _repo.permission.requestForFootprint();
        } catch (_) {
          // 位置权限拒绝或系统异常不影响核心相册整理
        }
      }
      await _buildRound();
      // 若用户同时勾选了应用内快捷删除，顺势拉起系统「媒体管理」开关页（拨完返回无缝进入首页）
      if (includeManageMedia && !_disposed) {
        try {
          if (await _repo.permission.supportsManageMedia() &&
              !await _repo.permission.canManageMedia()) {
            await _repo.permission.requestManageMedia();
          }
        } catch (_) {
          // 部分定制 ROM 无媒体管理入口时静默跳过
        }
      }
    } else {
      _stage = OrganizeStage.needPermission;
      _notify();
    }
  }

  Future<void> changeFilter(MediaFilter filter) async {
    if (_filter == filter || _stage == OrganizeStage.loading) return;
    _stage = OrganizeStage.loading;
    _notify();
    await flush();
    if (_disposed) return;
    _filter = filter;
    _resumable = null;
    await _buildRound();
  }

  Future<void> reviewAgain() => _buildRound(review: true);

  Future<List<MediaItem>> _readRound(
    int run,
    Set<String> excluded,
    List<String> ids, {
    bool random = false,
  }) async {
    final direct = await _repo.readRound(
      filter: _filter,
      sort: random ? SortMode.random : _sort,
      days: days,
      day: selectedDay,
      limit: roundLimit,
      excluded: excluded,
      ids: ids,
      album: albumId,
    );
    if (direct != null) return direct;
    if (run != _generation) return [];
    final path = await _resolvePath();
    if (path == null) return [];
    final requested = ids.toSet();
    final items = <MediaItem>[];
    final unique = <String>{};
    for (
      var page = 0;
      run == _generation && items.length < roundLimit;
      page++
    ) {
      final batch = await _repo.page(path: path, page: page);
      if (batch.isEmpty) break;
      if (_sort == SortMode.random) batch.shuffle();
      for (final item in batch) {
        if (excluded.contains(item.id) || !unique.add(item.id)) continue;
        if (requested.isNotEmpty && !requested.contains(item.id)) continue;
        items.add(item);
        if (items.length == roundLimit) break;
      }
      if (requested.isNotEmpty && items.length == requested.length) break;
    }
    return items;
  }

  Future<void> shuffleRound() async {
    if (_stage == OrganizeStage.loading) return;
    await flush();
    _resumable = null;
    await _progress.clearProgress();
    await _buildRound(shuffle: true);
  }

  Future<void> _buildRound({
    bool shuffle = false,
    OrganizeProgress? saved,
    bool review = false,
  }) async {
    if (_disposed) return;
    final run = ++_generation;
    _stage = OrganizeStage.loading;
    _notify();
    try {
      final marked = saved?.markedIds.toSet() ?? <String>{};
      final favs = saved?.favIds.toSet() ?? <String>{};
      final excluded = <String>{
        ..._trash.ids.where((id) => !marked.contains(id)),
        if (saved == null && skipSeen && !review) ..._seen,
      };
      final ids = saved?.queueIds ?? const <String>[];
      final previous = shuffle
          ? _queue.skip(_cursor).where((m) => !excluded.contains(m.id)).toList()
          : <MediaItem>[];
      var items = await _readRound(
        run,
        {...excluded, ...previous.map((m) => m.id)},
        ids,
        random: shuffle,
      );
      if (shuffle && items.isEmpty) items = previous;
      if (run != _generation) return;
      _queue.clear();
      _marked.clear();
      _roundBatch = TrashBin.newBatch();
      _favs.clear();
      _addedFavorites
        ..clear()
        ..addAll(saved?.addedFavorites ?? const []);
      _batches.clear();
      _cursor = 0;
      if (ids.isNotEmpty) {
        // 其他入口刚保留过的项不应因恢复旧队列再次出现。
        final done = ids.take(saved!.cursor).toSet();
        final byId = {
          for (final item in items)
            if (done.contains(item.id) || !_seen.contains(item.id))
              item.id: item,
        };
        _queue.addAll(ids.map((id) => byId[id]).whereType<MediaItem>());
        _cursor = ids.take(saved.cursor).where(byId.containsKey).length;
      } else {
        _queue.addAll(items);
        if (shuffle || _sort == SortMode.random) _queue.shuffle();
        if (shuffle &&
            _queue.length > 1 &&
            previous.isNotEmpty &&
            _queue.first == previous.first) {
          _queue.add(_queue.removeAt(0));
        }
        if (saved != null) _cursor = saved.cursor.clamp(0, total);
      }
      _marked.addAll(_queue.take(_cursor).where((m) => marked.contains(m.id)));
      _favs.addAll(_queue.take(_cursor).where((m) => favs.contains(m.id)));
      _roundStart = DateTime.now();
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
  void reconcileTrash({Set<String> external = const {}}) {
    if (_stage != OrganizeStage.swiping) return;
    final remaining = _queue
        .skip(_cursor)
        .where((m) => !_trash.contains(m.id) && !external.contains(m.id))
        .toList();
    if (remaining.length == total - _cursor) return;
    _queue.replaceRange(_cursor, total, remaining);
    if (_cursor > 0) _scheduleProgress();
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
      _trash.add(
        m.id,
        sizeBytes: sizeOf(m),
        title: m.title,
        batch: _roundBatch,
        source: '首页整理',
        reason: '手动滑删',
      ),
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
    final writing = _favorites.add(m.id);
    _favs.add(m);
    _seen.add(m.id);
    if (writing != null) _addedFavorites.add(m.id);
    await _advance();
    await writing;
  }

  /// 只处理选中的项目。未选项目仍留在队首，不隐式标记成保留。
  Future<void> decideBatch(Set<String> ids, {required bool mark}) async {
    if (_stage != OrganizeStage.swiping || ids.isEmpty) return;
    final before = _queue.skip(_cursor).toList();
    final selected = before.where((m) => ids.contains(m.id)).toList();
    if (selected.isEmpty) return;
    final start = _cursor;
    _queue.replaceRange(start, total, [
      ...selected,
      ...before.where((m) => !ids.contains(m.id)),
    ]);
    _cursor += selected.length;
    _batches[_cursor] = (start: start, before: before);
    _seen.addAll(selected.map((m) => m.id));
    _resumable = null;
    if (!hasMore) _stage = OrganizeStage.finished;
    final now = DateTime.now();
    Future<void>? writing;
    if (mark) {
      _marked.addAll(selected);
      writing = _trash.addAll(
        selected.map(
          (m) => PendingDelete(
            id: m.id,
            title: m.title,
            sizeBytes: sizeOf(m),
            addedAt: now,
            source: '首页批量整理',
          ),
        ),
      );
    }
    _notify();
    await _scheduleProgress();
    await writing;
  }

  Future<void> undo() async {
    if (_cursor == 0) return;
    final batch = _batches.remove(_cursor);
    if (batch != null) {
      final selected = _queue
          .getRange(batch.start, _cursor)
          .map((m) => m.id)
          .toSet();
      final marked = _marked
          .where((m) => selected.contains(m.id))
          .map((m) => m.id)
          .toList();
      _marked.removeWhere((m) => selected.contains(m.id));
      _seen.removeAll(selected);
      _cursor = batch.start;
      _queue.replaceRange(
        _cursor,
        total,
        batch.before.where(
          (m) => selected.contains(m.id) || !_trash.contains(m.id),
        ),
      );
      _stage = OrganizeStage.swiping;
      final writing = _trash.removeDeleted(marked);
      _notify();
      await _scheduleProgress();
      await writing;
      return;
    }
    _cursor--;
    final m = _queue[_cursor];
    Future<void>? restoring;
    if (_marked.isNotEmpty && _marked.last.id == m.id) {
      _marked.removeLast();
      restoring = _trash.restore(m.id);
    }
    if (_favs.isNotEmpty && _favs.last.id == m.id) {
      _favs.removeLast();
      if (_addedFavorites.remove(m.id)) {
        restoring = FavoriteStore.remove([m.id]);
      }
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
    final sizes = await _repo.fileSizes(ids);
    // 系统确认和应用内确认共用最后一道复核。读取保护状态失败时不调用删除接口。
    final protected = await ReviewProtection.load();
    final allowed = ids
        .where((id) => _trash.contains(id) && !protected.contains(id))
        .toSet();
    if (allowed.isEmpty) return 0;
    final ok = (await _repo.deleteByIds(allowed.toList()))
        .where(allowed.contains)
        .toList();
    if (ok.isEmpty) return 0;
    await _trash.removeDeleted(ok);
    await FavoriteStore.remove(ok);
    _deletedTotal = await _progress.recordCleanup(ok, sizes);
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
            addedFavorites: _addedFavorites.toList(),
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
