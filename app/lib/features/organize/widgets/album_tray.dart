import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_theme.dart';
import '../../../data/models/media_item.dart';
import '../../../widgets/glass.dart';
import '../../../widgets/media_thumb.dart';

class AlbumTray extends StatelessWidget {
  const AlbumTray({
    super.key,
    required this.albums,
    required this.active,
    required this.height,
  });
  final List<AlbumItem> albums;
  final int? active;
  final double height;
  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final count = albums.length.clamp(0, 4);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          active == null
              ? '拖到相簿 · 上移取消'
              : active == count
              ? '更多相簿'
              : '松开复制到「${albums[active!].displayName}」',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: AppText.sub(c),
        ),
        const SizedBox(height: 8),
        SizedBox(
          height: height,
          child: Row(
            children: [
              for (int i = 0; i <= count; i++)
                Expanded(
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 100),
                    margin: EdgeInsets.fromLTRB(
                      2,
                      i == active ? 0 : 6,
                      2,
                      i == active ? 6 : 0,
                    ),
                    padding: const EdgeInsets.all(5),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(15),
                      color: c.glass,
                      border: Border.all(
                        color: i == active ? c.accentDeep : c.glassLine,
                        width: 2,
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          i == count ? '更多' : albums[i].displayName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: c.ink,
                            fontWeight: FontWeight.w700,
                            fontSize: 12,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Expanded(
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(8),
                            child: SizedBox.expand(
                              child: i < count && albums[i].cover != null
                                  ? MediaThumb(
                                      item: albums[i].cover!,
                                      size: 180,
                                    )
                                  : ColoredBox(
                                      color: c.paper2,
                                      child: Icon(
                                        Icons.add_rounded,
                                        color: c.ink2,
                                      ),
                                    ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

Future<AlbumItem?> chooseAlbum(
  BuildContext context,
  Future<List<AlbumItem>> albums,
) {
  var search = '';
  return showModalBottomSheet<AlbumItem>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: context.c.paper,
    showDragHandle: true,
    builder: (context) => StatefulBuilder(
      builder: (context, update) {
        final c = context.c;
        return Padding(
          padding: EdgeInsets.only(
            bottom: MediaQuery.viewInsetsOf(context).bottom,
          ),
          child: FractionallySizedBox(
            heightFactor: .92,
            child: SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 18),
                child: Column(
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text('添加到相簿', style: AppText.h1Small(c)),
                        ),
                        GlassIconButton(
                          icon: Icons.close_rounded,
                          onTap: () => Navigator.pop(context),
                        ),
                      ],
                    ),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: Text('复制到所选文件夹，原件保留在原处', style: AppText.sub(c)),
                    ),
                    const SizedBox(height: 14),
                    TextField(
                      onChanged: (s) =>
                          update(() => search = s.trim().toLowerCase()),
                      decoration: InputDecoration(
                        prefixIcon: const Icon(Icons.search),
                        hintText: '搜索相簿',
                        filled: true,
                        fillColor: c.glass,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(24),
                          borderSide: BorderSide.none,
                        ),
                      ),
                    ),
                    const SizedBox(height: 10),
                    Expanded(
                      child: FutureBuilder(
                        future: albums,
                        builder: (_, snapshot) {
                          if (snapshot.hasError) {
                            return const Center(child: Text('未能读取相簿，请重试'));
                          }
                          if (!snapshot.hasData) {
                            return const Center(
                              child: CircularProgressIndicator(),
                            );
                          }
                          final rows = snapshot.data!
                              .where(
                                (a) =>
                                    a.displayName.toLowerCase().contains(
                                      search,
                                    ) ||
                                    a.name.toLowerCase().contains(search),
                              )
                              .toList();
                          if (rows.isEmpty) {
                            return Center(
                              child: Text(
                                search.isEmpty ? '暂无可添加的其他相簿' : '没有匹配的相簿',
                              ),
                            );
                          }
                          return ListView.builder(
                            itemCount: rows.length,
                            keyboardDismissBehavior:
                                ScrollViewKeyboardDismissBehavior.onDrag,
                            itemBuilder: (_, i) {
                              final album = rows[i];
                              return ListTile(
                                contentPadding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                  vertical: 6,
                                ),
                                onTap: () => Navigator.pop(context, album),
                                title: Text(album.displayName),
                                subtitle: Text('${album.count} 项'),
                                leading: ClipRRect(
                                  borderRadius: BorderRadius.circular(12),
                                  child: SizedBox.square(
                                    dimension: 50,
                                    child: album.cover == null
                                        ? const Icon(Icons.folder_outlined)
                                        : MediaThumb(
                                            item: album.cover!,
                                            size: 160,
                                          ),
                                  ),
                                ),
                                trailing: Icon(
                                  Icons.add_circle_outline_rounded,
                                  color: c.accentDeep,
                                ),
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
          ),
        );
      },
    ),
  );
}
