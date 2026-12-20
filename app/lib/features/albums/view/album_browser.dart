import 'dart:ui' show ImageFilter;

import 'package:material_ui/material_ui.dart';

import '../../../core/device_profile.dart';
import '../../../core/theme/app_theme.dart';
import '../../../data/models/media_item.dart';
import '../../../data/repositories/media_repository.dart';
import '../../../data/repositories/progress_store.dart';
import '../../../widgets/media_thumb.dart';
import '../../viewer/media_viewer_page.dart';
import 'album_layout.dart';

class _Feed {
  final scroll = ScrollController();
  final layout = AlbumLayout();
  final items = <MediaItem>[];
  final seen = <String>{};
  int page = 0;
  int? total;
  bool loading = false, more = true, failed = false;
}

/// 独立浏览页面。切换筛选只保留每个列表的元数据和位置，缩略图共用全局缓存。
class AlbumBrowser extends StatefulWidget {
  const AlbumBrowser({
    super.key,
    required this.repo,
    required this.title,
    this.albumId,
    this.favorites,
    this.initialFilter = MediaFilter.all,
  });
  final MediaRepository repo;
  final String title;
  final String? albumId;
  final List<String>? favorites;
  final MediaFilter initialFilter;

  @override
  State<AlbumBrowser> createState() => _AlbumBrowserState();
}

class _AlbumBrowserState extends State<AlbumBrowser> {
  static const _filters = [
    MediaFilter.all,
    MediaFilter.photo,
    MediaFilter.video,
  ];
  final _feeds = <MediaFilter, _Feed>{};
  final _selected = <String>{};
  final _removed = <String>{};
  bool _selecting = false, _saving = false;
  late MediaFilter _filter;
  _Feed get _feed => _feeds[_filter]!;
  bool get _favorites => widget.favorites != null;

  @override
  void initState() {
    super.initState();
    _activate(widget.initialFilter);
  }

  void _activate(MediaFilter filter) {
    _filter = filter;
    final feed = _feeds.putIfAbsent(filter, () {
      final next = _Feed();
      next.scroll.addListener(() => _prefetch(next));
      return next;
    });
    if (feed.page == 0 && !feed.failed) _load(feed, filter);
    WidgetsBinding.instance.addPostFrameCallback((_) => _prefetch(feed));
  }

  @override
  void dispose() {
    for (final feed in _feeds.values) {
      feed.scroll.dispose();
    }
    super.dispose();
  }

  void _prefetch(_Feed feed) {
    if (!mounted || feed != _feed || feed.failed || !feed.scroll.hasClients) {
      return;
    }
    final p = feed.scroll.position;
    if (p.hasContentDimensions && p.extentAfter < p.viewportDimension * 3) {
      _load(feed, _filter);
    }
  }

  Future<void> _load(_Feed feed, MediaFilter filter) async {
    if (feed.loading || !feed.more) return;
    feed.loading = true;
    feed.failed = false;
    final repo = widget.repo;
    try {
      final ids = widget.favorites;
      List<MediaItem> rows;
      final start = feed.page * repo.pageSize;
      if (ids != null) {
        final batch = ids.skip(start).take(repo.pageSize).toList();
        final entries = await repo.favoritesById(batch);
        rows = entries
            .where(
              (m) =>
                  !_removed.contains(m.id) &&
                  (filter == MediaFilter.all ||
                      (filter == MediaFilter.video) == m.isVideo),
            )
            .toList();
        feed.more = start + batch.length < ids.length;
      } else {
        final page = await repo.browse(
          album: widget.albumId,
          filter: filter,
          pageIndex: feed.page,
        );
        rows = page.items;
        feed.total = page.total;
        feed.more = rows.isNotEmpty && start + rows.length < page.total;
      }
      if (!mounted) return;
      feed.page++;
      for (final item in rows) {
        if (feed.seen.add(item.id)) feed.items.add(item);
      }
      if (!feed.more) feed.total = feed.items.length;
    } catch (_) {
      feed.failed = true;
    } finally {
      feed.loading = false;
      if (mounted && feed == _feed) {
        setState(() {});
        WidgetsBinding.instance.addPostFrameCallback((_) => _prefetch(feed));
      }
    }
  }

  void _toggle(String id) {
    if (_saving) return;
    setState(() {
      if (!_selected.remove(id)) _selected.add(id);
    });
  }

  Future<void> _save() async {
    if (_saving || _selected.isEmpty) return;
    setState(() => _saving = true);
    try {
      if (_favorites) {
        await FavoriteStore.remove(_selected);
        if (!mounted) return;
        _removed.addAll(_selected);
        for (final feed in _feeds.values) {
          feed.items.removeWhere((m) => _selected.contains(m.id));
          feed.layout.reset();
          if (!feed.more) feed.total = feed.items.length;
        }
      } else {
        await FavoriteStore.addAll(_selected);
      }
      if (!mounted) return;
      setState(() {
        _selecting = false;
        _selected.clear();
      });
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _prefetch(_feed);
      });
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('未能更新收藏，请重试')));
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final feed = _feed;
    final count = feed.total;
    final subtitle = _selecting
        ? '已选择 ${_selected.length} 项'
        : count != null
        ? '$count 项'
        : _favorites && _filter == MediaFilter.all
        ? '${widget.favorites!.length - _removed.length} 项'
        : feed.items.isNotEmpty
        ? '已显示 ${feed.items.length} 项'
        : feed.failed
        ? '读取失败'
        : '正在读取';
    final bottom = MediaQuery.paddingOf(context).bottom;
    return FractionallySizedBox(
      heightFactor: .975,
      child: Material(
        color: c.paper,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(32)),
        clipBehavior: Clip.antiAlias,
        child: Column(
          children: [
            const SizedBox(height: 9),
            Container(
              width: 42,
              height: 4,
              decoration: BoxDecoration(
                color: c.ink.withValues(alpha: .2),
                borderRadius: BorderRadius.circular(8),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 13, 12, 15),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          widget.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppText.h1Small(
                            c,
                          ).copyWith(fontSize: 26, fontWeight: FontWeight.w900),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          subtitle,
                          style: AppText.sub(c)
                              .copyWith(fontFeatures: AppText.tnum),
                        ),
                      ],
                    ),
                  ),
                  if (feed.items.isNotEmpty || _selecting)
                    TextButton(
                      style: TextButton.styleFrom(
                        backgroundColor: c.glass,
                        foregroundColor: c.ink,
                        side: BorderSide(color: c.glassLine),
                        padding: const EdgeInsets.symmetric(horizontal: 17),
                      ),
                      onPressed: _saving
                          ? null
                          : () => setState(() {
                              _selecting = !_selecting;
                              _selected.clear();
                            }),
                      child: Text(
                        _selecting ? '取消' : '选择',
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                    ),
                  IconButton(
                    tooltip: '关闭相簿',
                    icon: const Icon(Icons.close_rounded),
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
            ),
            Expanded(
              child: LayoutBuilder(
                builder: (context, box) {
                  const margin = 15.0;
                  final width =
                      (box.maxWidth - margin * 2 - AlbumLayout.gap) / 2;
                  return Stack(
                    fit: StackFit.expand,
                    children: [
                      CustomScrollView(
                        key: PageStorageKey(_filter),
                        controller: feed.scroll,
                        scrollCacheExtent: ScrollCacheExtent.viewport(
                          DeviceProfile.lowEnd ? .75 : 1.25,
                        ),
                        slivers: [
                          if (feed.items.isNotEmpty)
                            SliverPadding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: margin,
                              ),
                              sliver: SliverGrid.builder(
                                gridDelegate: AlbumGridDelegate(
                                  feed.layout,
                                  feed.items,
                                ),
                                itemCount: feed.items.length,
                                addAutomaticKeepAlives: false,
                                itemBuilder: (context, index) {
                                  final item = feed.items[index];
                                  final tag = 'album-${item.id}';
                                  final selected = _selected.contains(item.id);
                                  return Semantics(
                                    label:
                                        '${item.isVideo ? "视频" : "照片"} ${index + 1}',
                                    selected: _selecting ? selected : null,
                                    button: true,
                                    child: GestureDetector(
                                      onTap: () => _selecting
                                          ? _toggle(item.id)
                                          : openMediaViewer(
                                              context,
                                              item,
                                              heroTag: tag,
                                            ),
                                      child: ClipRRect(
                                        borderRadius: BorderRadius.circular(16),
                                        child: Stack(
                                          fit: StackFit.expand,
                                          children: [
                                            MediaThumb(
                                              item: item,
                                              size: DeviceProfile.px(
                                                width,
                                                cap: 720,
                                              ),
                                              heroTag: tag,
                                              priority: () =>
                                                  feed.layout.priority(index),
                                            ),
                                            if (_selecting) ...[
                                              if (selected)
                                                ColoredBox(
                                                  color: c.accentDeep
                                                      .withValues(alpha: .22),
                                                ),
                                              Positioned(
                                                right: 9,
                                                top: 9,
                                                child: Container(
                                                  width: 24,
                                                  height: 24,
                                                  decoration: BoxDecoration(
                                                    color: selected
                                                        ? c.accent
                                                        : Colors.black26,
                                                    shape: BoxShape.circle,
                                                    border: Border.all(
                                                      color: Colors.white,
                                                      width: 1.7,
                                                    ),
                                                  ),
                                                  child: selected
                                                      ? Icon(
                                                          Icons.check_rounded,
                                                          size: 16,
                                                          color: c.accentText,
                                                        )
                                                      : null,
                                                ),
                                              ),
                                            ],
                                          ],
                                        ),
                                      ),
                                    ),
                                  );
                                },
                              ),
                            ),
                          if (feed.failed)
                            SliverToBoxAdapter(
                              child: Center(
                                child: TextButton(
                                  onPressed: () => setState(() {
                                    _load(feed, _filter);
                                  }),
                                  child: const Text('读取失败，点此重试'),
                                ),
                              ),
                            )
                          else if (feed.items.isEmpty && feed.more)
                            SliverPadding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: margin,
                              ),
                              sliver: SliverGrid.count(
                                crossAxisCount: 2,
                                crossAxisSpacing: 9,
                                mainAxisSpacing: 9,
                                children: List.generate(
                                  6,
                                  (_) => DecoratedBox(
                                    decoration: BoxDecoration(
                                      color: c.ink.withValues(alpha: .05),
                                      borderRadius: BorderRadius.circular(16),
                                    ),
                                  ),
                                ),
                              ),
                            )
                          else if (feed.items.isEmpty)
                            SliverFillRemaining(
                              hasScrollBody: false,
                              child: Center(
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      _filter == MediaFilter.video
                                          ? Icons.videocam_outlined
                                          : _favorites
                                          ? Icons.favorite_border_rounded
                                          : Icons.photo_outlined,
                                      color: c.ink3,
                                      size: 40,
                                    ),
                                    const SizedBox(height: 14),
                                    Text(
                                      _filter == MediaFilter.video
                                          ? '这个相簿里没有视频'
                                          : _filter == MediaFilter.photo
                                          ? '这个相簿里没有图片'
                                          : _favorites
                                          ? '还没有可查看的收藏'
                                          : '暂无可浏览的内容',
                                      style: AppText.sub(c),
                                    ),
                                    const SizedBox(height: 80),
                                  ],
                                ),
                              ),
                            ),
                          SliverToBoxAdapter(
                            child: SizedBox(height: bottom + 96),
                          ),
                        ],
                      ),
                      Positioned(
                        bottom: bottom + 16,
                        left: 16,
                        right: 16,
                        child: Center(
                          child: _selecting
                              ? FilledButton.icon(
                                  onPressed: _selected.isEmpty || _saving
                                      ? null
                                      : _save,
                                  icon: Icon(
                                    _favorites
                                        ? Icons.heart_broken_outlined
                                        : Icons.favorite_rounded,
                                  ),
                                  label: Text(_favorites ? '取消收藏' : '加入收藏'),
                                )
                              : _filterBar(context),
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _filterBar(BuildContext context) {
    final c = context.c;
    const labels = ['全部', '图片', '视频'];
    final bar = Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: c.paper.withValues(alpha: DeviceProfile.lowEnd ? .97 : .84),
        borderRadius: BorderRadius.circular(32),
        border: Border.all(color: c.glassLine),
      ),
      child: Stack(
        children: [
          AnimatedAlign(
            duration: const Duration(milliseconds: 180),
            curve: Curves.easeOutCubic,
            alignment: Alignment((_filters.indexOf(_filter) - 1).toDouble(), 0),
            child: FractionallySizedBox(
              widthFactor: 1 / 3,
              child: Container(
                height: 42,
                decoration: BoxDecoration(
                  color: c.ink,
                  borderRadius: BorderRadius.circular(26),
                ),
              ),
            ),
          ),
          Row(
            children: [
              for (var i = 0; i < _filters.length; i++)
                Expanded(
                  child: Semantics(
                    button: true,
                    selected: _filters[i] == _filter,
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () {
                        if (_filter != _filters[i]) {
                          setState(() => _activate(_filters[i]));
                        }
                      },
                      child: SizedBox(
                        height: 42,
                        child: Center(
                          child: Text(
                            labels[i],
                            style: TextStyle(
                              color: _filters[i] == _filter ? c.paper : c.ink2,
                              fontWeight: FontWeight.w700,
                              fontSize: 15,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
    return Container(
      width: 250,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(32),
        boxShadow: [
          BoxShadow(
            color: c.shadow.withValues(alpha: .16),
            blurRadius: 18,
            offset: const Offset(0, 5),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(32),
        child: DeviceProfile.lowEnd
            ? bar
            : BackdropFilter(
                filter: ImageFilter.blur(sigmaX: 12, sigmaY: 12),
                child: bar,
              ),
      ),
    );
  }
}
