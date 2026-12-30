import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_motion.dart';

import '../../../widgets/drag_dismiss.dart';
import '../../../core/theme/app_theme.dart';
import '../../../data/models/media_item.dart';
import '../../../widgets/glass.dart';
import '../../albums/view/create_album.dart';
import '../../../widgets/media_thumb.dart';

class AlbumTray extends StatelessWidget {
  const AlbumTray({
    super.key,
    required this.albums,
    required this.active,
    required this.height,
    this.landing = 0,
  });
  final List<AlbumItem> albums;
  final int? active;
  final double height, landing;
  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final reduced = MediaQuery.disableAnimationsOf(context);
    final count = albums.length.clamp(0, 4);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          active == null
              ? '拖到相簿 · 上移取消'
              : active == count
              ? '松开查看更多相簿'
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
                  child: Transform.scale(
                    scale: reduced || active != i
                        ? 1
                        : 1 - .07 * (1 - (landing * 2 - 1).abs()),
                    child: AnimatedScale(
                      scale: !reduced && i == active ? 1.065 : 1,
                      curve: AppMotion.release,
                      duration: reduced ? Duration.zero : AppMotion.settle,
                      child: AnimatedContainer(
                        duration: reduced
                            ? Duration.zero
                            : const Duration(milliseconds: 140),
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
  return showAppSheet<AlbumItem>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: context.c.sheet,
    shape: context.c.sheetShape(28),
    barrierColor: context.c.scrim,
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
                          icon: Icons.add_rounded,
                          tooltip: '新建相簿',
                          onTap: () async {
                            final rows = await albums;
                            if (!context.mounted) return;
                            final created = await createAlbum(context, rows);
                            if (created != null && context.mounted) {
                              Navigator.pop(context, created);
                            }
                          },
                        ),
                        const SizedBox(width: 8),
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
                        prefixIcon: const Icon(Icons.search_rounded),
                        hintText: '搜索相簿',
                        filled: true,
                        fillColor: c.popover,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(18),
                          borderSide: BorderSide(color: c.glassLine),
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(18),
                          borderSide: BorderSide(color: c.glassLine),
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(18),
                          borderSide: BorderSide(
                            color: c.accentDeep.withValues(alpha: 0.6),
                            width: 1.4,
                          ),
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
                          return ListView.separated(
                            itemCount: rows.length,
                            keyboardDismissBehavior:
                                ScrollViewKeyboardDismissBehavior.onDrag,
                            separatorBuilder: (_, _) =>
                                const SizedBox(height: 8),
                            itemBuilder: (_, i) {
                              final album = rows[i];
                              return Material(
                                color: c.popover,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(18),
                                  side: BorderSide(color: c.glassLine),
                                ),
                                clipBehavior: Clip.antiAlias,
                                child: InkWell(
                                  onTap: () => Navigator.pop(context, album),
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 10,
                                      vertical: 8,
                                    ),
                                    child: Row(
                                      children: [
                                        ClipRRect(
                                          borderRadius: BorderRadius.circular(
                                            12,
                                          ),
                                          child: SizedBox.square(
                                            dimension: 48,
                                            child: album.cover == null
                                                ? ColoredBox(
                                                    color: c.paper2,
                                                    child: Icon(
                                                      Icons.folder_outlined,
                                                      color: c.ink3,
                                                    ),
                                                  )
                                                : MediaThumb(
                                                    item: album.cover!,
                                                    size: 160,
                                                  ),
                                          ),
                                        ),
                                        const SizedBox(width: 12),
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              Text(
                                                album.displayName,
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: TextStyle(
                                                  fontSize: 15,
                                                  fontWeight: FontWeight.w700,
                                                  color: c.ink,
                                                ),
                                              ),
                                              const SizedBox(height: 2),
                                              Text(
                                                '${album.count} 项',
                                                style: AppText.sub(c),
                                              ),
                                            ],
                                          ),
                                        ),
                                        Icon(
                                          Icons.add_circle_outline_rounded,
                                          color: c.accentDeep,
                                          size: 22,
                                        ),
                                      ],
                                    ),
                                  ),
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
