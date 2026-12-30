import 'create_album.dart';
import '../../../widgets/drag_dismiss.dart';
import '../../../core/theme/app_colors.dart';
import '../../../data/services/album_order.dart';

import 'package:material_ui/material_ui.dart';

import '../../../widgets/press_feedback.dart';

import 'smart_library_page.dart';

import '../../../core/device_profile.dart';
import '../../../core/theme/app_theme.dart';
import '../../../data/models/media_item.dart';
import '../../../data/repositories/media_repository.dart';
import '../../../data/repositories/progress_store.dart';
import '../../../widgets/app_ui.dart';
import '../../../widgets/glass.dart';
import '../../../widgets/media_thumb.dart';
import 'album_browser.dart';

class AlbumsPage extends StatefulWidget {
  const AlbumsPage({
    super.key,
    this.onStartOrganize,
    this.visible = true,
    this.repository,
  });
  final void Function(String albumId, String albumName, MediaFilter filter)?
  onStartOrganize;
  final bool visible;
  final MediaRepository? repository;

  @override
  State<AlbumsPage> createState() => _AlbumsPageState();
}

class _AlbumsPageState extends State<AlbumsPage> with WidgetsBindingObserver {
  late final _repo = widget.repository ?? MediaRepository();
  final _search = TextEditingController();
  List<AlbumItem> _albums = [];
  List<String> _favorites = const [];
  MediaItem? _favoriteCover;
  bool _loading = true, _failed = false, _searching = false;
  AlbumOrder? _order;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _search.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(AlbumsPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.visible && !oldWidget.visible) _load();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (widget.visible && state == AppLifecycleState.resumed) _load();
  }

  Future<void> _load() async {
    final run = ++_generation;
    try {
      final rows = await _repo.loadAlbums();
      final order = await AlbumOrder.load();
      final albums = await order.merge(rows);
      final favorites = (await FavoriteStore.load()).reversed.toList();
      if (!mounted || run != _generation) return;
      setState(() {
        _albums = albums;
        _order = order;
        _favorites = favorites;
        _loading = false;
        _failed = false;
      });
      _loadCover(run);
    } catch (_) {
      if (!mounted || run != _generation) return;
      setState(() {
        _failed = true;
        _loading = false;
      });
    }
  }

  Future<void> _loadCover(int run) async {
    MediaItem? cover;
    try {
      if (_favorites.isNotEmpty) {
        final items = await _repo.favoritesById(_favorites.take(12).toList());
        cover = items.firstOrNull;
      }
    } catch (_) {
      // 单个封面读取失败不应影响文件夹列表。
    }
    if (mounted && run == _generation) setState(() => _favoriteCover = cover);
  }

  Future<void> _browse({
    AlbumItem? album,
    bool favorites = false,
    MediaFilter filter = MediaFilter.all,
  }) async {
    FocusScope.of(context).unfocus();
    await showAppSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      useSafeArea: true,
      constraints: const BoxConstraints(maxWidth: 720),
      builder: (_) => AlbumBrowser(
        repo: _repo,
        albumId: album?.id,
        initialFilter: filter,
        favorites: favorites ? _favorites : null,
        title: favorites ? '我的收藏' : album?.displayName ?? '全部项目',
      ),
    );
    if (!mounted) return;
    final ids = await FavoriteStore.load();
    if (!mounted) return;
    setState(() => _favorites = ids.reversed.toList());
    _loadCover(_generation);
  }

  Future<void> _save() async {
    try {
      await _order!.save();
      if (mounted) setState(() {});
    } catch (_) {
      if (mounted) {
        showAppToast(context, '未能保存相簿设置', tone: AppToastTone.error);
        await _load();
      }
    }
  }

  Future<void> _create() async {
    final album = await createAlbum(context, _albums);
    if (album != null && mounted) {
      _search.clear();
      _searching = false;
      await _load();
      if (mounted) showAppToast(context, '已新建「${album.name}」，下拉照片即可归档');
    }
  }

  Future<void> _arrange() async {
    final order = _order!;
    final mode = await showAppActionSheet<AlbumSort>(
      context: context,
      title: '相簿顺序',
      subtitle: '置顶相簿也会排在首页归档栏的最前面',
      options: [
        AppMenuOption(
          value: AlbumSort.recent,
          label: '最近拍摄',
          selected: order.sort == AlbumSort.recent,
          icon: Icons.schedule_rounded,
        ),
        AppMenuOption(
          value: AlbumSort.count,
          label: '按数量排序',
          selected: order.sort == AlbumSort.count,
          icon: Icons.format_list_numbered_rounded,
        ),
        AppMenuOption(
          value: AlbumSort.manual,
          label: '自定义顺序',
          subtitle: '拖动调整，最多置顶 4 个',
          selected: order.sort == AlbumSort.manual,
          icon: Icons.drag_indicator_rounded,
          enabled: _albums.isNotEmpty,
        ),
      ],
    );
    if (!mounted || mode == null) return;
    if (mode == AlbumSort.manual) {
      final rows = order.ordered(_albums);
      final pins = order.pins
          .where(rows.map((a) => a.id).toSet().contains)
          .toSet();
      final saved = await showAppSheet<bool>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        backgroundColor: context.c.sheet,
        shape: context.c.sheetShape(32),
        showDragHandle: true,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, update) {
            final c = ctx.c;
            return FractionallySizedBox(
              heightFactor: .85,
              child: SafeArea(
                top: false,
                child: Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 18),
                      child: Row(
                        children: [
                          GlassIconButton(
                            tooltip: '取消排序',
                            icon: Icons.close_rounded,
                            onTap: () => Navigator.pop(ctx),
                          ),
                          Expanded(
                            child: Text(
                              '调整相簿',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                color: c.ink,
                                fontSize: 18,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          TextButton(
                            onPressed: () => Navigator.pop(ctx, true),
                            child: const Text('保存'),
                          ),
                        ],
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 14, 20, 16),
                      child: Text(
                        '拖动右侧手柄排序，点图钉置顶到首页归档栏。仅影响翻篇。',
                        style: AppText.sub(c),
                      ),
                    ),
                    Expanded(
                      child: ReorderableListView.builder(
                        padding: const EdgeInsets.fromLTRB(14, 0, 14, 16),
                        buildDefaultDragHandles: false,
                        itemCount: rows.length,
                        onReorderItem: (from, to) => update(() {
                          final row = rows.removeAt(from);
                          rows.insert(
                            pins.contains(row.id)
                                ? to.clamp(0, pins.length - 1)
                                : to.clamp(pins.length, rows.length),
                            row,
                          );
                        }),
                        itemBuilder: (ctx, i) {
                          final row = rows[i];
                          final pinned = pins.contains(row.id);
                          return ListTile(
                            key: ValueKey(row.id),
                            tileColor: c.popover,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14),
                            ),
                            leading: IconButton(
                              tooltip: pinned ? '取消置顶' : '置顶到首页',
                              onPressed: () {
                                if (!pinned && pins.length >= 4) {
                                  showAppToast(ctx, '最多置顶 4 个，请先取消一个');
                                  return;
                                }
                                update(() {
                                  if (pinned) {
                                    pins.remove(row.id);
                                  } else {
                                    pins.add(row.id);
                                  }
                                  rows.removeAt(i);
                                  rows.insert(0, row);
                                  final sorted = [
                                    ...rows.where((r) => pins.contains(r.id)),
                                    ...rows.where((r) => !pins.contains(r.id)),
                                  ];
                                  rows
                                    ..clear()
                                    ..addAll(sorted);
                                });
                              },
                              icon: Icon(
                                pinned
                                    ? Icons.push_pin_rounded
                                    : Icons.push_pin_outlined,
                                color: pinned ? c.accentDeep : c.ink3,
                                size: 20,
                              ),
                            ),
                            title: Text(
                              row.displayName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            trailing: ReorderableDragStartListener(
                              index: i,
                              child: Padding(
                                padding: const EdgeInsets.all(10),
                                child: Icon(
                                  Icons.drag_handle_rounded,
                                  color: c.ink3,
                                ),
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      );
      if (!mounted || saved != true) return;
      final ids = rows.map((row) => row.id).toList();
      order.manual = ids;
      order.pins = ids.where(pins.contains).toList();
    }
    order.sort = mode;
    await _save();
  }

  Future<void> _folderActions(AlbumItem album) async {
    final order = _order!;
    final pinned = order.pins.contains(album.id);
    final pending = AlbumOrder.pending(album);
    final action = await showAppActionSheet<String>(
      context: context,
      title: album.displayName,
      subtitle: pending ? '首次归档后会出现在系统相册，原件保留在原处' : '${album.count} 项',
      options: [
        if (!pending)
          const AppMenuOption(
            value: 'browse',
            label: '浏览相簿',
            icon: Icons.photo_library_outlined,
          ),
        if (!pending && widget.onStartOrganize != null)
          const AppMenuOption(
            value: 'organize',
            label: '整理此相簿',
            icon: Icons.style_outlined,
          ),
        AppMenuOption(
          value: 'pin',
          label: pinned ? '取消置顶' : '置顶到首页',
          subtitle: '首页下拉归档时优先显示，最多 4 个',
          icon: pinned ? Icons.push_pin_rounded : Icons.push_pin_outlined,
        ),
        if (pending)
          const AppMenuOption(
            value: 'remove',
            label: '移除空相簿',
            subtitle: '仅移除翻篇内的空相簿记录',
            destructive: true,
            icon: Icons.remove_circle_outline,
          ),
      ],
    );
    if (!mounted || action == null) return;
    switch (action) {
      case 'browse':
        await _browse(album: album);
      case 'organize':
        widget.onStartOrganize?.call(
          album.id,
          album.displayName,
          MediaFilter.all,
        );
      case 'pin':
        order.pins.removeWhere((id) => !_albums.any((a) => a.id == id));
        if (!pinned && order.pins.length >= 4) {
          showAppToast(context, '最多置顶 4 个，请先取消一个');
          return;
        }
        if (pinned) {
          order.pins.remove(album.id);
        } else {
          order.pins.insert(0, album.id);
        }
        await _save();
      case 'remove':
        if (!pending) return;
        order.removeDraft(album.name);
        _albums.removeWhere((row) => row.id == album.id);
        await _save();
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final query = _search.text.trim().toLowerCase();
    final albums =
        _order?.ordered(
          _albums.where(
            (a) =>
                a.displayName.toLowerCase().contains(query) ||
                a.name.toLowerCase().contains(query),
          ),
        ) ??
        <AlbumItem>[];
    final count = _albums.fold<int>(0, (sum, a) => sum + a.count);
    final showFavorites = query.isEmpty || '我的收藏'.contains(query);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 12, 18, 14),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    AppTitleDropdown<MediaFilter>(
                      tooltip: '浏览所有媒体',
                      title: '相簿',
                      fontSize: 30,
                      onSelected: (filter) => _browse(filter: filter),
                      options: [
                        for (final filter in [
                          MediaFilter.all,
                          MediaFilter.photo,
                          MediaFilter.video,
                        ])
                          AppMenuOption(
                            value: filter,
                            label: filter == MediaFilter.all
                                ? '全部项目'
                                : filter.label,
                            icon: switch (filter) {
                              MediaFilter.photo => Icons.photo_outlined,
                              MediaFilter.video => Icons.videocam_outlined,
                              _ => Icons.photo_library_outlined,
                            },
                          ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      _loading
                          ? '正在读取相簿'
                          : '${_albums.length} 个文件夹  ·  $count 项',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppText.sub(c),
                    ),
                  ],
                ),
              ),
              GlassIconButton(
                size: 38,
                icon: Icons.add_rounded,
                tooltip: '新建相簿',
                onTap: _order == null ? null : _create,
              ),
              const SizedBox(width: 6),
              GlassIconButton(
                size: 38,
                icon: Icons.swap_vert_rounded,
                tooltip: '相簿顺序',
                onTap: _order == null ? null : _arrange,
              ),
              const SizedBox(width: 6),
              GlassIconButton(
                icon: _searching ? Icons.close_rounded : Icons.search_rounded,
                tooltip: _searching ? '关闭搜索' : '搜索相簿',
                onTap: () => setState(() {
                  _searching = !_searching;
                  _search.clear();
                }),
              ),
            ],
          ),
        ),
        if (_searching)
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 0, 18, 14),
            child: TextField(
              controller: _search,
              autofocus: true,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                hintText: '搜索文件夹名称',
                filled: true,
                fillColor: c.glass,
                prefixIcon: const Icon(Icons.search_rounded),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(16),
                  borderSide: BorderSide.none,
                ),
              ),
            ),
          ),
        Expanded(
          child: RefreshIndicator(
            onRefresh: _load,
            child: CustomScrollView(
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              physics: const AlwaysScrollableScrollPhysics(),
              slivers: [
                if (!_loading && !_failed)
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(15, 0, 15, 12),
                      child: GlassCard(
                        radius: 18,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 15,
                        ),
                        onTap: () async {
                          FocusScope.of(context).unfocus();
                          await Navigator.of(context).push<void>(
                            MaterialPageRoute(
                              builder: (_) =>
                                  SmartLibraryPage(initial: _search.text),
                            ),
                          );
                          if (mounted) _load();
                        },
                        child: Row(
                          children: [
                            Icon(
                              Icons.auto_awesome_rounded,
                              color: c.accentDeep,
                              size: 21,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                query.isEmpty ? '智能搜索与相簿' : '在照片中搜索「$query」',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: c.ink,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            Icon(Icons.chevron_right_rounded, color: c.ink3),
                          ],
                        ),
                      ),
                    ),
                  ),

                if (_loading || _failed || (albums.isEmpty && !showFavorites))
                  SliverFillRemaining(
                    hasScrollBody: false,
                    child: Center(
                      child: _loading
                          ? const CircularProgressIndicator()
                          : _failed
                          ? TextButton(
                              onPressed: _load,
                              child: const Text('读取失败，点此重试'),
                            )
                          : Text(
                              query.isEmpty ? '没有可读取的相簿' : '未找到相符的文件夹',
                              style: AppText.sub(c),
                            ),
                    ),
                  )
                else
                  SliverPadding(
                    padding: const EdgeInsets.fromLTRB(15, 0, 15, 18),
                    sliver: SliverGrid.builder(
                      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: 2,
                        mainAxisSpacing: 12,
                        crossAxisSpacing: 12,
                        mainAxisExtent:
                            (MediaQuery.sizeOf(context).width.clamp(280, 640) -
                                    42) *
                                .37 +
                            55,
                      ),
                      itemCount: albums.length + (showFavorites ? 1 : 0),
                      itemBuilder: (context, i) {
                        if (showFavorites && i == 0) {
                          return _Folder(
                            album: AlbumItem(
                              id: 'favorites',
                              name: '我的收藏',
                              count: _favorites.length,
                              cover: _favoriteCover,
                              lastModified: null,
                            ),
                            index: 0,
                            favorite: true,
                            onTap: () => _browse(favorites: true),
                          );
                        }
                        final a = albums[i - (showFavorites ? 1 : 0)];
                        return _Folder(
                          album: a,
                          index: i,
                          pinned: _order!.pins.contains(a.id),
                          onTap: () => AlbumOrder.pending(a)
                              ? _folderActions(a)
                              : _browse(album: a),
                          onLongPress: () => _folderActions(a),
                        );
                      },
                    ),
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _Folder extends StatelessWidget {
  const _Folder({
    required this.album,
    required this.index,
    required this.onTap,
    this.pinned = false,
    this.favorite = false,
    this.onLongPress,
  });
  final AlbumItem album;
  final int index;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final bool pinned, favorite;
  static const _palette = [
    Color(0xff138468),
    Color(0xff8662be),
    Color(0xff356ab2),
    Color(0xffb65630),
  ];
  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final color = _palette[index % _palette.length];
    final cover = album.cover;
    return PressFeedback(
      scale: .972,
      child: Material(
        color: c.glass,
        shape: RoundedRectangleBorder(
          side: BorderSide(color: c.glassLine),
          borderRadius: BorderRadius.circular(AppRadius.group),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(AppRadius.group),
          onTap: onTap,
          onLongPress: onLongPress,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(9, 0, 9, 9),
            child: Column(
              children: [
                SizedBox(
                  height: 44,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: Row(
                      children: [
                        Flexible(
                          child: Text(
                            album.displayName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: c.ink,
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        const SizedBox(width: 5),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: color.withValues(alpha: .11),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            '${album.count}',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w800,
                              color: context.isDark
                                  ? Color.lerp(color, Colors.white, .55)
                                  : color,
                              fontFeatures: AppText.tnum,
                            ),
                          ),
                        ),
                        if (pinned)
                          Icon(
                            Icons.push_pin_rounded,
                            size: 15,
                            color: c.accentDeep,
                          ),
                        if (favorite)
                          Padding(
                            padding: EdgeInsets.only(left: 4),
                            child: Icon(
                              Icons.favorite_rounded,
                              color: Color(0xffed7157),
                              size: 18,
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                Expanded(
                  child: _CoverStack(
                    count: cover == null ? 0 : album.count,
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(14),
                      child: LayoutBuilder(
                        builder: (context, box) => cover == null
                            ? ColoredBox(
                                color: favorite
                                    ? c.favorite.withValues(alpha: .08)
                                    : c.paper2,
                                child: Center(
                                  child: Icon(
                                    favorite
                                        ? Icons.favorite_border_rounded
                                        : Icons.folder_rounded,
                                    color: favorite ? c.favorite : c.ink3,
                                    size: 32,
                                  ),
                                ),
                              )
                            : MediaThumb(
                                item: cover,
                                size: DeviceProfile.px(box.maxWidth, cap: 720),
                              ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 只画两层纸边，不为相簿堆叠额外请求图片。
class _CoverStack extends StatelessWidget {
  const _CoverStack({required this.count, required this.child});
  final int count;
  final Widget child;
  @override
  Widget build(BuildContext context) {
    if (count < 2) return child;
    final c = context.c;
    final dark = context.isDark;
    Widget sheet(double y, double inset, double alpha) => Positioned(
      left: inset,
      right: inset,
      top: y,
      bottom: 12,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: Color.alphaBlend(c.ink.withValues(alpha: alpha), c.glass),
          borderRadius: BorderRadius.circular(13),
        ),
      ),
    );
    return Stack(
      fit: StackFit.expand,
      children: [
        if (count > 2) sheet(0, 14, dark ? .11 : .09),
        sheet(count > 2 ? 4 : 0, 7, dark ? .21 : .17),
        Padding(
          padding: EdgeInsets.only(top: count > 2 ? 8 : 4),
          child: child,
        ),
      ],
    );
  }
}
