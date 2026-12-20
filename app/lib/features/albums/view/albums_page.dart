import 'package:material_ui/material_ui.dart';

import '../../../core/device_profile.dart';
import '../../../core/theme/app_theme.dart';
import '../../../data/models/media_item.dart';
import '../../../data/repositories/media_repository.dart';
import '../../../data/repositories/progress_store.dart';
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
  bool _loading = true, _failed = false, _searching = false, _byCount = false;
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
      final albums = await _repo.loadAlbums();
      final favorites = (await FavoriteStore.load()).reversed.toList();
      if (!mounted || run != _generation) return;
      setState(() {
        _albums = albums;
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
    await showModalBottomSheet<void>(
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

  Future<void> _folderActions(AlbumItem album) async {
    final organize = await showModalBottomSheet<bool>(
      context: context,
      showDragHandle: true,
      useSafeArea: true,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              title: Text(
                album.displayName,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: Text('${album.count} 项'),
            ),
            ListTile(
              leading: const Icon(Icons.photo_library_outlined),
              title: const Text('浏览相簿'),
              onTap: () => Navigator.pop(ctx, false),
            ),
            ListTile(
              leading: const Icon(Icons.style_outlined),
              title: const Text('整理此相簿'),
              onTap: () => Navigator.pop(ctx, true),
            ),
          ],
        ),
      ),
    );
    if (!mounted || organize == null) return;
    if (organize) {
      widget.onStartOrganize?.call(
        album.id,
        album.displayName,
        MediaFilter.all,
      );
    } else {
      _browse(album: album);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final query = _search.text.trim().toLowerCase();
    final albums = _albums
        .where(
          (a) =>
              a.displayName.toLowerCase().contains(query) ||
              a.name.toLowerCase().contains(query),
        )
        .toList();
    albums.sort((a, b) {
      final result = _byCount
          ? b.count.compareTo(a.count)
          : (b.lastModified?.millisecondsSinceEpoch ?? 0).compareTo(
              a.lastModified?.millisecondsSinceEpoch ?? 0,
            );
      return result == 0 ? a.displayName.compareTo(b.displayName) : result;
    });
    final count = _albums.fold<int>(0, (sum, a) => sum + a.count);
    final showFavorites = query.isEmpty || '我的收藏'.contains(query);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 12, 70, 14),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            '相簿',
                            style: AppText.h1Small(c).copyWith(
                              fontSize: 30,
                              fontWeight: FontWeight.w900,
                              letterSpacing: .5,
                            ),
                          ),
                        ),
                        const SizedBox(width: 7),
                        PopupMenuButton<MediaFilter>(
                          tooltip: '浏览所有媒体',
                          onSelected: (filter) => _browse(filter: filter),
                          itemBuilder: (_) => [
                            for (final filter in [
                              MediaFilter.all,
                              MediaFilter.photo,
                              MediaFilter.video,
                            ])
                              PopupMenuItem(
                                value: filter,
                                child: Text(
                                  filter == MediaFilter.all
                                      ? '全部项目'
                                      : filter.label,
                                ),
                              ),
                          ],
                          child: CircleAvatar(
                            radius: 15,
                            backgroundColor: c.ink,
                            child: Icon(
                              Icons.keyboard_arrow_down_rounded,
                              color: c.paper,
                              size: 22,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      _loading
                          ? '正在读取相簿'
                          : '${_albums.length} 个文件夹  ·  $count 项',
                      style: AppText.sub(c),
                    ),
                  ],
                ),
              ),
              GlassIconButton(
                icon: _byCount
                    ? Icons.format_list_numbered_rounded
                    : Icons.swap_vert_rounded,
                tooltip: _byCount ? '切换到最近拍摄' : '按数量排序',
                onTap: () => setState(() => _byCount = !_byCount),
              ),
              const SizedBox(width: 9),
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
                          onTap: () => _browse(album: a),
                          onLongPress: widget.onStartOrganize == null
                              ? null
                              : () => _folderActions(a),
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
    this.favorite = false,
    this.onLongPress,
  });
  final AlbumItem album;
  final int index;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final bool favorite;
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
    return Material(
      color: c.glass,
      shape: RoundedRectangleBorder(
        side: BorderSide(color: c.glassLine),
        borderRadius: BorderRadius.circular(21),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(21),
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
                      if (favorite)
                        const Padding(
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
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(14),
                  child: LayoutBuilder(
                    builder: (context, box) => cover == null
                        ? ColoredBox(
                            color: favorite
                                ? const Color(0xffed7157).withValues(alpha: .08)
                                : c.paper2,
                            child: Center(
                              child: Icon(
                                favorite
                                    ? Icons.favorite_border_rounded
                                    : Icons.folder_rounded,
                                color: favorite
                                    ? const Color(0xffed7157)
                                    : c.ink3,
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
            ],
          ),
        ),
      ),
    );
  }
}
