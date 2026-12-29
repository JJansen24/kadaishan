import 'package:fanpian/data/models/media_item.dart';
import 'package:fanpian/data/services/album_order.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  const image = AlbumItem(
    id: '42',
    name: '旅行',
    path: 'Pictures/旅行/',
    count: 2,
    cover: null,
    lastModified: null,
  );
  const other = AlbumItem(
    id: '21',
    name: '旅行',
    path: 'DCIM/旅行/',
    count: 200,
    cover: null,
    lastModified: null,
  );
  setUp(() => SharedPreferences.setMockInitialValues({}));
  test('首次归档后保留顺序和置顶，不匹配其他目录的同名文件夹', () async {
    final id = AlbumOrder.draftId('旅行');
    final order = await AlbumOrder.load();
    order.drafts = ['旅行'];
    order.manual = ['21', id];
    order.sort = AlbumSort.manual;
    order.pins = [id];
    await order.save();
    final draft = await order.merge([other]);
    expect(order.ordered(draft, tray: true).first.id, id);
    final rows = await order.merge([image, other]);
    final saved = await AlbumOrder.load();
    expect(saved.drafts, isEmpty);
    expect(saved.pins, ['42']);
    expect(saved.ordered(rows, tray: true).first, image);
    saved.pins.clear();
    expect(saved.ordered(rows).first, other);
  });
  test('拦截重复名称和无效路径，清理未使用的相簿不会影响其他排序', () async {
    for (final value in [
      ' 旅行 ',
      '../a',
      'x/y',
      'a\\b',
      '?',
      '...',
      ' ',
      '.no',
      'hi.',
    ]) {
      expect(AlbumOrder.validate(value, [image]), isNotNull);
    }
    expect(AlbumOrder.validate('夏天', [image]), isNull);
    final order = await AlbumOrder.load();
    order.drafts = ['夏天'];
    order.manual = ['42', AlbumOrder.draftId('夏天')];
    order.removeDraft('夏天');
    expect(order.manual, ['42']);
    expect(await order.merge([image]), [image]);
  });
}
