import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../../widgets/action_feedback.dart';

import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/device_profile.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_theme.dart';
import '../../../data/models/media_item.dart';
import '../../../data/repositories/progress_store.dart';
import '../../../data/repositories/review_index.dart';
import '../../../data/services/library_search.dart';
import '../../../data/services/media_permission_service.dart';
import '../../../widgets/app_ui.dart';
import '../../../widgets/glass.dart';
import '../../../widgets/media_thumb.dart';
import '../../viewer/media_viewer_page.dart';

class SmartLibraryPage extends StatefulWidget {
  const SmartLibraryPage({super.key, this.initial = ''});
  final String initial;
  @override
  State<SmartLibraryPage> createState() => _SmartLibraryPageState();
}

class _SmartLibraryPageState extends State<SmartLibraryPage>
    with WidgetsBindingObserver {
  static const _savedKey = 'smart.library.queries';
  static const _topics = {
    '宠物': Icons.pets_rounded,
    '美食': Icons.restaurant_rounded,
    '风景': Icons.landscape_rounded,
    '花草': Icons.local_florist_rounded,
    '截图': Icons.screenshot_rounded,
    '收藏': Icons.favorite_rounded,
  };
  late final _input = TextEditingController(text: widget.initial);
  final _scroll = ScrollController();
  Timer? _timer;
  LibrarySearch? _library;
  List<String> _saved = [];
  List<MediaItem> _results = [];
  final _covers = <String, MediaItem>{};
  final _counts = <String, int>{};
  int _loadId = 0, _request = 0, _done = 0, _total = 0;
  int _photos = 0, _screens = 0;
  bool _loading = true,
      _searching = false,
      _paused = false,
      _background = false;
  bool? _ocr;
  String? _error;
  String get _query => _input.text.trim().replaceAll(RegExp(r'\s+'), ' ');

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    _library?.dispose();
    _scroll.dispose();
    _input.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) {
      _background = true;
      _pause();
    } else if (state == AppLifecycleState.resumed && _background) {
      _background = false;
      _load();
    }
  }

  Future<void> _load() async {
    final id = ++_loadId;
    _request++;
    _timer?.cancel();
    _library?.dispose();
    _library = null;
    setState(() {
      _error = null;
      _loading = true;
      _results = [];
      _ocr = null;
    });
    bool current() => mounted && id == _loadId;
    try {
      final access = await const MediaPermissionService().current();
      if (!current()) return;
      if (!access.canRead) {
        setState(() => _error = '需要相册访问权限才能搜索');
        return;
      }
      final prefs = await SharedPreferences.getInstance();
      final entries = await ReviewIndex().read(
        fullAccess: access == MediaAccess.granted,
        onProgress: (_) => current(),
      );
      if (!current()) return;
      final library = _library = LibrarySearch(entries);
      _saved = prefs.getStringList(_savedKey) ?? [];
      library.favorites.addAll(await FavoriteStore.load());
      if (!current()) return;
      await library.load();
      if (!current()) return;
      await _summarize(library);
      if (!current()) return;
      setState(() => _loading = false);
      _search(immediate: true);
    } catch (_) {
      if (current()) setState(() => _error = '暂时无法读取图库');
    }
  }

  Future<void> _summarize(LibrarySearch library) async {
    final covers = <String, MediaItem>{}, counts = <String, int>{};
    var photos = 0, screens = 0;
    void add(String key, MediaItem item) {
      counts[key] = (counts[key] ?? 0) + 1;
      covers[key] ??= item;
    }

    var i = 0;
    for (final e in library.entries) {
      if (++i % 500 == 0) {
        await Future<void>.delayed(Duration.zero);
        if (!mounted || library != _library) return;
      }
      if (library.needs(e, false)) photos++;
      if (library.needs(e, true)) screens++;
      if (library.favorites.contains(e.id)) add('收藏', e.item);
      if (e.kind == 'screenshot') add('截图', e.item);
      final label = library.label(e).trim().split(' ').first;
      if (label == '猫咪' || label == '狗狗' || label == '宠物') {
        add('宠物', e.item);
      } else if (_topics.containsKey(label)) {
        add(label, e.item);
      }
    }
    _covers
      ..clear()
      ..addAll(covers);
    _counts
      ..clear()
      ..addAll(counts);
    _photos = photos;
    _screens = screens;
  }

  void _search({String? text, bool immediate = false}) {
    if (text != null) {
      _input.text = text;
      FocusScope.of(context).unfocus();
    }
    final id = ++_request;
    _timer?.cancel();
    final q = _query;
    final library = _library;
    if (_scroll.hasClients && _scroll.offset > 0) _scroll.jumpTo(0);
    setState(() {
      if (q.isEmpty) _results = [];
      _searching = q.isNotEmpty;
    });
    if (q.isEmpty || library == null || _loading) return;
    bool current() => mounted && _request == id;
    _timer = Timer(
      immediate ? Duration.zero : const Duration(milliseconds: 200),
      () async {
        try {
          final found = await library.find(q, current);
          if (current()) _results = found;
        } catch (_) {
          if (mounted && current()) {
            _results = [];
            showAppToast(context, '搜索未完成，请重试');
          }
        } finally {
          if (current()) setState(() => _searching = false);
        }
      },
    );
  }

  Future<void> _bookmark() async {
    final q = _query;
    if (q.isEmpty) return;
    final remove = _saved.contains(q);
    final next = remove ? _saved.where((s) => s != q).toList() : [q, ..._saved];
    try {
      if (!await (await SharedPreferences.getInstance()).setStringList(
        _savedKey,
        next,
      )) {
        throw StateError('保存失败');
      }
      if (!mounted) return;
      setState(() => _saved = next);
      showAppToast(context, remove ? '已移除条件，原片保留' : '已存为智能相簿，打开时自动更新');
    } catch (_) {
      if (mounted) showAppToast(context, '保存失败，请重试');
    }
  }

  void _pause() {
    _paused = true;
    _library?.pause();
  }

  Future<void> _start(bool ocr) async {
    final library = _library;
    if (library == null || _ocr != null) return;
    FocusScope.of(context).unfocus();
    if (ocr &&
        await showAppConfirmDialog(
              context: context,
              title: '识别截图里的文字？',
              message:
                  '将在本机识别 $_screens 张截图。文字可能包含个人信息，仅存于应用私有目录，可随时清除。离开此页会暂停。',
              confirmLabel: '开始识别',
            ) !=
            true) {
      return;
    }
    if (!mounted || library != _library || _background || _ocr != null) return;
    setState(() {
      _paused = false;
      _ocr = ocr;
      _total = _done = 0;
    });
    final watch = Stopwatch()..start();
    try {
      final failed = await library.analyze(ocr, (done, total) {
        if (!mounted || library != _library) return;
        if (done > 0 && done != total && watch.elapsedMilliseconds < 250) {
          return;
        }
        watch.reset();
        setState(() {
          _done = done;
          _total = total;
        });
      });
      if (mounted && library == _library && !_paused) {
        showAppToast(
          context,
          failed == 0 ? '识别完成，已更新相簿' : '已跳过 $failed 项，可稍后重试',
        );
      }
    } catch (_) {
      if (mounted && library == _library) showAppToast(context, '识别中断，已保留进度');
    } finally {
      if (mounted && library == _library) {
        await _summarize(library);
        if (mounted && library == _library) {
          setState(() => _ocr = null);
          _search(immediate: true);
        }
      }
    }
  }

  Future<void> _clear() async {
    final library = _library;
    if (library == null ||
        await showAppConfirmDialog(
              context: context,
              title: '清除截图文字？',
              message: '清除本机识别的文字。截图原件和你保存的搜索条件都会保留。',
              confirmLabel: '清除',
              destructive: true,
            ) !=
            true) {
      return;
    }
    if (!mounted || library != _library) return;
    try {
      await library.clearText();
      if (!mounted || library != _library) return;
      await _summarize(library);
      if (mounted && library == _library) _search(immediate: true);
    } catch (_) {
      if (mounted) showAppToast(context, '清除失败，请重试');
    }
  }

  Future<void> _preview(int index) async {
    _pause();
    FocusScope.of(context).unfocus();
    final items = _results;
    await PreviewRoute.show(
      context,
      (_) =>
          MediaPager(items: items, initial: index, heroPrefix: 'smart-library'),
    );
    final library = _library;
    if (!mounted || library == null) return;
    final favorites = await FavoriteStore.load();
    if (!mounted || library != _library) return;
    if (favorites.length == library.favorites.length &&
        library.favorites.containsAll(favorites)) {
      return;
    }
    library.favorites
      ..clear()
      ..addAll(favorites);
    await _summarize(library);
    if (!mounted || library != _library) return;
    if (_query.contains('收藏')) {
      _search(immediate: true);
    } else {
      setState(() {});
    }
  }

  Widget _tools(AppColors c) {
    Widget row(bool ocr, IconData icon, String title, int pending) => ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 14),
      leading: Icon(icon, color: c.accentDeep),
      title: Text(
        title,
        style: TextStyle(
          color: c.ink,
          fontSize: 15,
          fontWeight: FontWeight.w600,
        ),
      ),
      subtitle: Text(
        pending == 0 ? '暂无待识别项目' : '$pending 项待识别',
        style: AppText.sub(c),
      ),
      trailing: pending == 0
          ? Icon(Icons.check_rounded, color: c.accentDeep)
          : TextButton(onPressed: () => _start(ocr), child: const Text('开始')),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        GlassCard(
          child: _ocr != null
              ? Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              "${_ocr! ? '截图文字' : '照片主题'}  $_done / $_total",
                              style: TextStyle(color: c.ink),
                            ),
                          ),
                          TextButton(
                            onPressed: _pause,
                            child: const Text('暂停'),
                          ),
                        ],
                      ),
                      LinearProgressIndicator(
                        value: _total == 0 ? null : _done / _total,
                        color: c.accent,
                      ),
                    ],
                  ),
                )
              : Column(
                  children: [
                    row(false, Icons.auto_awesome_rounded, '识别照片主题', _photos),
                    Divider(height: 1, indent: 52, color: c.rim),
                    row(true, Icons.text_fields_rounded, '识别截图文字', _screens),
                    if (_library!.words.isNotEmpty)
                      TextButton(
                        onPressed: _clear,
                        child: const Text('清除已识别的截图文字'),
                      ),
                  ],
                ),
        ),
        const SizedBox(height: 10),
        Text('仅在本机按需识别，离开即暂停。地点来自「足迹」，主题识别可能有误。', style: AppText.sub(c)),
      ],
    );
  }

  Widget _chip(String text) => ActionChip(
    backgroundColor: context.c.glass,
    side: BorderSide(color: context.c.glassLine),
    labelStyle: TextStyle(color: context.c.ink2, fontWeight: FontWeight.w500),
    shape: const StadiumBorder(),
    label: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis),
    onPressed: () => _search(text: text, immediate: true),
  );

  Widget _browse(AppColors c) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      if (_saved.isNotEmpty) ...[
        Text('我的智能相簿', style: AppText.region(c)),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [for (final query in _saved) _chip(query)],
        ),
        const SizedBox(height: 18),
      ],
      Text('按主题浏览', style: AppText.region(c)),
      const SizedBox(height: 12),
      LayoutBuilder(
        builder: (_, box) => Wrap(
          spacing: 10,
          runSpacing: 10,
          children: [
            for (final entry in _topics.entries)
              SizedBox(
                width: (box.maxWidth - 10) / 2,
                child: GlassCard(
                  radius: 18,
                  padding: const EdgeInsets.all(10),
                  onTap: () => _search(text: entry.key, immediate: true),
                  child: Row(
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(12),
                        child: SizedBox.square(
                          dimension: 46,
                          child: _covers[entry.key] == null
                              ? ColoredBox(
                                  color: c.raised,
                                  child: Icon(entry.value, color: c.accentDeep),
                                )
                              : MediaThumb(
                                  item: _covers[entry.key]!,
                                  size: DeviceProfile.px(46, cap: 160),
                                ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              entry.key,
                              style: TextStyle(
                                fontSize: 15,
                                color: c.ink,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            Text(
                              _counts[entry.key]?.toString() ??
                                  (_photos > 0 &&
                                          !{'收藏', '截图'}.contains(entry.key)
                                      ? '待识别'
                                      : '0'),
                              style: AppText.sub(c),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
      const SizedBox(height: 16),
      Wrap(
        spacing: 8,
        runSpacing: 4,
        children: [
          for (final q in ['去年夏天', '猫咪', '狗狗', '夜景', '聊天截图', '证件', '录屏', 'GIF'])
            _chip(q),
        ],
      ),
      const SizedBox(height: 20),
      Text('本机识别', style: AppText.region(c)),
      const SizedBox(height: 10),
      _tools(c),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final saved = _saved.contains(_query);
    final browse = _query.isEmpty;
    return Scaffold(
      backgroundColor: c.paper,
      appBar: AppBar(
        backgroundColor: c.paper,
        title: Text('智能相簿', style: AppText.h1Small(c)),
      ),
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
              child: TextField(
                controller: _input,
                onChanged: (_) => _search(),
                textInputAction: TextInputAction.search,
                onSubmitted: (_) => _search(immediate: true),
                maxLength: 100,
                decoration: InputDecoration(
                  hintText: '搜时间、地点、主题或截图文字',
                  hintStyle: AppText.sub(c)
                      .copyWith(fontSize: 14, color: c.ink3),
                  counterText: '',
                  filled: true,
                  fillColor: c.glass,
                  prefixIcon: const Icon(Icons.search_rounded),
                  suffixIcon: _input.text.isEmpty
                      ? null
                      : IconButton(
                          tooltip: '清空搜索',
                          onPressed: () => _search(text: ''),
                          icon: const Icon(Icons.cancel_rounded),
                        ),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(18),
                    borderSide: BorderSide.none,
                  ),
                ),
              ),
            ),
            Expanded(
              child: _error != null
                  ? Center(
                      child: TextButton(
                        onPressed: _load,
                        child: Text('$_error，点此重试'),
                      ),
                    )
                  : _loading || (_searching && _results.isEmpty)
                  ? const Center(child: CircularProgressIndicator())
                  : CustomScrollView(
                      controller: _scroll,
                      keyboardDismissBehavior:
                          ScrollViewKeyboardDismissBehavior.onDrag,
                      slivers: [
                        SliverPadding(
                          padding: const EdgeInsets.fromLTRB(16, 6, 16, 14),
                          sliver: SliverToBoxAdapter(
                            child: browse
                                ? _browse(c)
                                : Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Row(
                                        children: [
                                          Expanded(
                                            child: Text(
                                              _results.isEmpty
                                                  ? '未找到匹配的照片或视频'
                                                  : '${_results.length} 项',
                                              style: AppText.region(c),
                                            ),
                                          ),
                                          TextButton.icon(
                                            icon: ActionPulse(
                                              value: saved,
                                              child: Icon(
                                                saved
                                                    ? Icons.bookmark_rounded
                                                    : Icons
                                                          .bookmark_border_rounded,
                                                size: 18,
                                              ),
                                            ),
                                            onPressed: _bookmark,
                                            label: Text(
                                              saved ? '移除条件' : '存为相簿',
                                            ),
                                          ),
                                        ],
                                      ),
                                      if (_results.isEmpty) ...[
                                        Text(
                                          '试试「去年夏天 深圳」或「3月 视频」，也可以先识别照片主题和截图文字。',
                                          style: AppText.sub(c),
                                        ),
                                        const SizedBox(height: 18),
                                      ],
                                      if (_results.isEmpty || _ocr != null)
                                        _tools(c),
                                    ],
                                  ),
                          ),
                        ),
                        if (!browse && _results.isNotEmpty)
                          SliverGrid.builder(
                            gridDelegate:
                                const SliverGridDelegateWithMaxCrossAxisExtent(
                                  maxCrossAxisExtent: 140,
                                  mainAxisSpacing: 2,
                                  crossAxisSpacing: 2,
                                ),
                            itemCount: _results.length,
                            itemBuilder: (_, i) {
                              final item = _results[i];
                              return GestureDetector(
                                onTap: _searching ? null : () => _preview(i),
                                child: MediaThumb(
                                  item: item,
                                  size: DeviceProfile.px(140, cap: 420),
                                  heroTag: 'smart-library-${item.id}',
                                ),
                              );
                            },
                          ),
                        const SliverToBoxAdapter(child: SizedBox(height: 24)),
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
