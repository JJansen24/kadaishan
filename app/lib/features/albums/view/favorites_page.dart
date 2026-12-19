import 'package:material_ui/material_ui.dart';

import '../../../core/device_profile.dart';
import '../../../core/theme/app_theme.dart';
import '../../../data/models/media_item.dart';
import '../../../data/repositories/media_repository.dart';
import '../../../data/repositories/progress_store.dart';
import '../../../widgets/media_thumb.dart';
import '../../viewer/media_viewer_page.dart';

class FavoritesPage extends StatefulWidget {
  const FavoritesPage({super.key});

  @override
  State<FavoritesPage> createState() => _FavoritesPageState();
}

class _FavoritesPageState extends State<FavoritesPage> {
  final _repo = MediaRepository();
  final _items = <MediaItem>[];
  List<String>? _ids;
  int _offset = 0;
  bool _loading = false, _failed = false;
  bool get _more => _ids == null || _offset < _ids!.length;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (_loading || !_more) return;
    setState(() {
      _loading = true;
      _failed = false;
    });
    try {
      _ids ??= (await FavoriteStore.load()).reversed.toList();
      // 跳过已失效或暂时无读取权限的项目，保留收藏记录。
      while (mounted && _more) {
        final ids = _ids!.skip(_offset).take(60).toList();
        final rows = await _repo.readRound(
          filter: MediaFilter.all,
          sort: SortMode.newest,
          days: 0,
          limit: ids.length,
          excluded: const {},
          ids: ids,
        );
        if (!mounted) return;
        final byId = <String, MediaItem>{};
        if (rows == null) {
          for (final id in ids) {
            if (!mounted) return;
            final m = await MediaItem.byId(id);
            if (m != null) byId[id] = m;
          }
        } else {
          for (final m in rows) {
            byId[m.id] = m;
          }
        }
        _offset += ids.length;
        _items.addAll(ids.map((id) => byId[id]).whereType<MediaItem>());
        if (byId.isNotEmpty) break;
      }
    } catch (_) {
      _failed = true;
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _remove(MediaItem item) async {
    await FavoriteStore.remove([item.id]);
    if (!mounted) return;
    setState(() => _items.remove(item));
    if (_items.isEmpty && _more) _load();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return Scaffold(
      appBar: AppBar(title: const Text('我的收藏'), centerTitle: false),
      body: SafeArea(
        top: false,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 6, 18, 16),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text('仅保存在翻篇中，取消收藏不会删除原件', style: AppText.sub(c)),
              ),
            ),
            if (_items.isEmpty && !_loading && !_failed)
              Expanded(
                child: Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        Icons.favorite_rounded,
                        color: Color(0xFFF49A32),
                        size: 46,
                      ),
                      const SizedBox(height: 15),
                      Text('还没有收藏', style: AppText.h1Small(c)),
                      const SizedBox(height: 8),
                      Text('整理时点爱心，就能在这里回看', style: AppText.sub(c)),
                    ],
                  ),
                ),
              )
            else
              Expanded(
                child: CustomScrollView(
                  slivers: [
                    SliverPadding(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      sliver: SliverGrid.builder(
                        gridDelegate:
                            const SliverGridDelegateWithMaxCrossAxisExtent(
                              maxCrossAxisExtent: 158,
                              crossAxisSpacing: 5,
                              mainAxisSpacing: 5,
                            ),
                        itemCount: _items.length,
                        itemBuilder: (context, index) {
                          final item = _items[index];
                          final tag = 'fav-${item.id}';
                          return ClipRRect(
                            borderRadius: BorderRadius.circular(12),
                            child: Stack(
                              fit: StackFit.expand,
                              children: [
                                GestureDetector(
                                  onTap: () => openMediaViewer(
                                    context,
                                    item,
                                    heroTag: tag,
                                  ),
                                  child: MediaThumb(
                                    item: item,
                                    size: DeviceProfile.px(158, cap: 480),
                                    heroTag: tag,
                                  ),
                                ),
                                Positioned(
                                  top: 0,
                                  right: 0,
                                  child: IconButton(
                                    tooltip: '取消收藏',
                                    onPressed: () => _remove(item),
                                    icon: const CircleAvatar(
                                      radius: 15,
                                      backgroundColor: Colors.black45,
                                      child: Icon(
                                        Icons.favorite_rounded,
                                        size: 18,
                                        color: Color(0xFFFFB74D),
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          );
                        },
                      ),
                    ),
                    if (_loading || _more || _failed)
                      SliverToBoxAdapter(
                        child: Center(
                          child: _loading
                              ? const Padding(
                                  padding: EdgeInsets.all(22),
                                  child: CircularProgressIndicator(),
                                )
                              : TextButton(
                                  onPressed: _load,
                                  child: Text(_failed ? '读取失败，点此重试' : '加载更多'),
                                ),
                        ),
                      ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}
