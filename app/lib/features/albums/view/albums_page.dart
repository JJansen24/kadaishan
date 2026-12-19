import 'package:material_ui/material_ui.dart';

import '../../../core/device_profile.dart';
import '../../../core/theme/app_theme.dart';
import '../../../data/models/media_item.dart';
import '../../../data/repositories/media_repository.dart';
import '../../../data/repositories/progress_store.dart';
import '../../../widgets/glass.dart';
import '../../../widgets/media_thumb.dart';
import 'favorites_page.dart';

class AlbumsPage extends StatefulWidget {
  const AlbumsPage({super.key, this.onStartOrganize, this.visible = true});
  final void Function(String albumId, String albumName, MediaFilter filter)?
  onStartOrganize;
  final bool visible;

  @override
  State<AlbumsPage> createState() => _AlbumsPageState();
}

class _AlbumsPageState extends State<AlbumsPage> with WidgetsBindingObserver {
  final _repo = MediaRepository();
  final _search = TextEditingController();
  List<AlbumItem> _albums = [];
  int _favorites = 0;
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
      final favorites = await FavoriteStore.load();
      if (!mounted || run != _generation) return;
      setState(() {
        _albums = albums;
        _favorites = favorites.length;
        _loading = false;
        _failed = false;
      });
    } catch (_) {
      if (!mounted || run != _generation) return;
      setState(() {
        _failed = true;
        _loading = false;
      });
    }
  }

  Future<void> _openFavorites() async {
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const FavoritesPage()),
    );
    final favorites = await FavoriteStore.load();
    if (mounted) setState(() => _favorites = favorites.length);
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
                    Text(
                      '相簿',
                      style: AppText.h1Small(c).copyWith(
                        fontSize: 32,
                        fontWeight: FontWeight.w900,
                        letterSpacing: 1,
                      ),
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
                if (!_searching)
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: c.glass,
                          border: Border.all(color: c.glassLine),
                          borderRadius: BorderRadius.circular(23),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 3,
                            vertical: 12,
                          ),
                          child: Row(
                            children: [
                              for (final f in [
                                MediaFilter.all,
                                MediaFilter.photo,
                                MediaFilter.video,
                              ])
                                _Shortcut(
                                  icon: switch (f) {
                                    MediaFilter.all =>
                                      Icons.auto_awesome_mosaic_rounded,
                                    MediaFilter.video => Icons.videocam_rounded,
                                    _ => Icons.photo_rounded,
                                  },
                                  label: f.label,
                                  color: switch (f) {
                                    MediaFilter.all => const Color(0xff159e79),
                                    MediaFilter.video => const Color(
                                      0xff8c64d7,
                                    ),
                                    _ => const Color(0xff347ac6),
                                  },
                                  onTap: () => widget.onStartOrganize?.call(
                                    '',
                                    f.label,
                                    f,
                                  ),
                                ),
                              _Shortcut(
                                icon: Icons.favorite_rounded,
                                label:
                                    '收藏${_favorites == 0 ? '' : ' $_favorites'}',
                                color: const Color(0xffdf7246),
                                onTap: _openFavorites,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(20, 9, 12, 3),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            _searching ? '匹配的相簿 · ${albums.length}' : '我的文件夹',
                            style: TextStyle(
                              color: c.ink,
                              fontSize: 17,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                        TextButton.icon(
                          onPressed: () => setState(() => _byCount = !_byCount),
                          icon: const Icon(Icons.swap_vert_rounded, size: 17),
                          label: Text(
                            _byCount ? '数量优先' : '最近拍摄',
                            style: const TextStyle(fontSize: 13),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                if (_loading || _failed || albums.isEmpty)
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
                      itemCount: albums.length,
                      itemBuilder: (context, i) {
                        final a = albums[i];
                        return _Folder(
                          album: a,
                          index: i,
                          onTap: () {
                            FocusScope.of(context).unfocus();
                            widget.onStartOrganize?.call(
                              a.id,
                              a.displayName,
                              MediaFilter.all,
                            );
                          },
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

class _Shortcut extends StatelessWidget {
  const _Shortcut({
    required this.icon,
    required this.label,
    required this.onTap,
    required this.color,
  });
  final IconData icon;
  final String label;
  final Color color;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => Expanded(
    child: InkWell(
      borderRadius: BorderRadius.circular(16),
      onTap: onTap,
      child: Column(
        children: [
          CircleAvatar(
            backgroundColor: color.withValues(alpha: .13),
            radius: 21,
            child: Icon(icon, size: 23, color: color),
          ),
          const SizedBox(height: 5),
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: context.c.ink,
            ),
          ),
        ],
      ),
    ),
  );
}

class _Folder extends StatelessWidget {
  const _Folder({
    required this.album,
    required this.index,
    required this.onTap,
  });
  final AlbumItem album;
  final int index;
  final VoidCallback onTap;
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
                      Expanded(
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
                      const SizedBox(width: 3),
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
                            color: c.paper2,
                            child: const Center(
                              child: Icon(Icons.folder_rounded),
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
