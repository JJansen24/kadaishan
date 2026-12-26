import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:photo_manager/photo_manager.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fanpian/core/theme/app_colors.dart';
import 'package:fanpian/core/theme/app_theme.dart';
import 'package:fanpian/data/models/media_item.dart';
import 'package:fanpian/data/repositories/memories_repository.dart';
import 'package:fanpian/data/repositories/trash_bin.dart';
import 'package:fanpian/data/services/thumb_cache.dart';
import 'package:fanpian/features/footprint/widgets/past_years_view.dart';
import 'package:fanpian/features/viewer/preview_actions.dart';

import 'similarity_test.dart' show makePhoto;

MediaItem _photo(String id, int year, int month, int day, {int hour = 10}) {
  final dt = DateTime(year, month, day, hour);
  return MediaItem.fromAsset(
    AssetEntity(
      id: id,
      typeInt: AssetType.image.index,
      width: 1440,
      height: 1080,
      createDateSecond: dt.millisecondsSinceEpoch ~/ 1000,
      title: 'IMG_$id.JPG',
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('往年时间轴按年份倒序展示今天/往年拼图，支持+N展开与日期切换', (tester) async {
    SharedPreferences.setMockInitialValues({});
    addTearDown(thumbCache.clear);
    final items = [
      for (var i = 0; i < 5; i++) _photo('t$i', 2026, 12, 26, hour: 10 + i),
      _photo('p1', 2025, 12, 26, hour: 12),
      _photo('p2', 2025, 12, 26, hour: 15),
      _photo('o1', 2018, 12, 26, hour: 9),
    ];
    for (final m in items) {
      thumbCache.put(m.id, 2048, makePhoto());
    }

    String? summary;
    final repo = MemoriesRepository(
      loader: (m, d) async => m == 12 && d == 26 ? items : const [],
    );
    final bin = TrashBin();
    await bin.load();

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.build(AppColors.light),
        builder: (_, child) =>
            PreviewLibrary(trash: bin, changed: () {}, child: child!),
        home: Scaffold(
          body: PastYearsView(
            month: 12,
            day: 26,
            now: DateTime(2026, 12, 26, 18),
            repository: repo,
            onPickDate: (_, _) {},
            onSummaryChanged: (s) => summary = s,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(summary, '今天 5 项  ·  往年 3 条回忆');
    expect(find.text('今天'), findsOneWidget);
    expect(find.text('2026'), findsOneWidget);
    expect(find.text('今天拍摄 · 5 张照片'), findsOneWidget);
    expect(find.text('+2'), findsOneWidget);
    expect(find.text('2025'), findsOneWidget);
    expect(find.text('1年前 · 2 张照片'), findsOneWidget);

    // 点 +2 打开当年完整回忆底部弹窗
    await tester.tap(find.text('+2'));
    await tester.pumpAndSettle();
    expect(find.text('2026年 12月26日'), findsOneWidget);
    expect(find.text('整理'), findsOneWidget);

    await tester.tap(find.byTooltip('关闭'));
    await tester.pumpAndSettle();
    expect(find.text('2026年 12月26日'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('往年空态支持一键回到今天，月日面板可切换日期', (tester) async {
    SharedPreferences.setMockInitialValues({});
    (int, int)? picked;
    final repo = MemoriesRepository(loader: (_, _) async => const []);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.build(AppColors.light),
        home: Scaffold(
          body: PastYearsView(
            month: 5,
            day: 1,
            now: DateTime(2026, 12, 26),
            repository: repo,
            onPickDate: (m, d) => picked = (m, d),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('5月1日 还没有回忆'), findsOneWidget);
    await tester.tap(find.text('回到今天'));
    await tester.pumpAndSettle();
    expect(picked, (12, 26));
  });
}
