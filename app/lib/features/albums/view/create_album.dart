import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_motion.dart';
import '../../../data/models/media_item.dart';
import '../../../data/services/album_order.dart';
import '../../../widgets/app_toast.dart';
import '../../../widgets/drag_dismiss.dart';

Future<AlbumItem?> createAlbum(
  BuildContext context,
  List<AlbumItem> albums,
) async {
  try {
    final supported = await const MethodChannel('cn.fanpian/archive')
        .invokeMethod<bool>('supportsCreation');
    if (!context.mounted) return null;
    if (supported != true) {
      showAppToast(context, '新建相簿需要 Android 10 或更高版本');
      return null;
    }
    var input = '';
    final name = await showDialog<String>(
      context: context,
      animationStyle: AppMotion.dialog(context),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, update) {
          final error = AlbumOrder.validate(input, albums);
          void submit() => Navigator.pop(ctx, input.trim());
          return DragDismiss(
            child: AlertDialog(
              title: const Text('新建相簿'),
              content: SingleChildScrollView(
                child: TextField(
                  autofocus: true,
                  maxLength: 48,
                  decoration: InputDecoration(
                    hintText: '相簿名',
                    errorText: input.isEmpty ? null : error,
                    helperText: '首次归档时写入系统相册，原件保留',
                    helperMaxLines: 2,
                  ),
                  onChanged: (s) => update(() => input = s),
                  onSubmitted: (_) {
                    if (error == null) submit();
                  },
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text('取消'),
                ),
                FilledButton(
                  onPressed: error == null ? submit : null,
                  child: const Text('新建'),
                ),
              ],
            ),
          );
        },
      ),
    );
    if (name == null) return null;
    final order = await AlbumOrder.load();
    final id = AlbumOrder.draftId(name);
    order.drafts.insert(0, name);
    order.manual.insert(0, id);
    await order.save();
    return AlbumItem(
      id: id,
      name: name,
      count: 0,
      cover: null,
      lastModified: null,
    );
  } catch (_) {
    if (context.mounted) showAppToast(context, '新建失败，请稍后重试');
    return null;
  }
}
