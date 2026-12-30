import 'dart:async';

import 'package:flutter/services.dart';

import '../models/media_item.dart';
import '../repositories/review_catalog.dart';
import 'blur_scan.dart';
import 'smart_review.dart';

/// 保存原始查询，打开相簿时再解析“去年”等相对时间。
class LibraryQuery {
  LibraryQuery(String input, {DateTime? now}) {
    final today = now ?? DateTime.now();
    var rest = input.trim().toLowerCase();
    String? take(String pattern) {
      final match = RegExp(pattern).firstMatch(rest);
      if (match == null) return null;
      rest = rest.replaceRange(match.start, match.end, ' ');
      return match[0];
    }

    final y = take(r'前年|去年|今年|(?:19|20)\d\d年');
    year = switch (y) {
      '今年' => today.year,
      '去年' => today.year - 1,
      '前年' => today.year - 2,
      null => null,
      _ => int.parse(y.substring(0, 4)),
    };
    final m = take(r'(?<!\d)(?:1[0-2]|0?[1-9])月');
    month = m == null ? null : int.parse(m.substring(0, m.length - 1));
    final s = take(r'[春夏秋冬][天季]');
    season = s == null ? null : '冬春夏秋'.indexOf(s[0]);
    type = take(r'照片|图片|视频|截图|截屏|自拍|动图|录屏|(?<!\S)gif(?!\S)');
    favorite = take('收藏') != null;
    terms = rest
        .trim()
        .replaceAllMapped(
          RegExp(r'的?(猫咪|狗狗|宠物|风景|美食|花草|鸟类|夜景)$'),
          (m) => ' ${m[1]}',
        )
        .replaceAll(RegExp(r'(^|\s)的|的(?=\s|$)'), ' ')
        .split(RegExp(r'\s+'))
        .where((t) => t.isNotEmpty)
        .toList();
  }

  late final int? year, month, season;
  late final String? type;
  late final bool favorite;
  late final List<String> terms;

  bool accepts(CatalogEntry e, bool saved) {
    final d = e.item.createdAt;
    if ((favorite && !saved) ||
        (year != null && d.year != year) ||
        (month != null && d.month != month) ||
        (season != null && (d.month % 12) ~/ 3 != season)) {
      return false;
    }
    return switch (type) {
      '照片' || '图片' => !e.item.isVideo,
      '截图' || '截屏' => e.kind == 'screenshot',
      '录屏' => e.kind == 'recording',
      '动图' || 'gif' => e.kind == 'gif' || e.item.isGif,
      '视频' => e.item.isVideo,
      '自拍' => e.kind == 'selfie',
      _ => true,
    };
  }
}

class LibrarySearch {
  LibrarySearch(this.entries);
  final List<CatalogEntry> entries;
  final favorites = <String>{};
  final places = <String, String>{},
      values = <String, String>{},
      words = <String, String>{};
  final _cache = SmartScan();
  SmartScan? _scan;
  bool _paused = false, _closed = false;
  static const _journey = MethodChannel('cn.fanpian/index');

  static Future<Map<String, String>> _text(String query) async =>
      await blurChannel.invokeMapMethod<String, String>('textIndex', {
        'query': query,
      }) ??
      {};

  Future<void> load() async {
    await Future.wait([
      _cache.read(entries, values, cached: true, progress: (_, _) {}),
      _loadPlaces(),
      _text('').then(words.addAll),
    ]);
  }

  Future<void> _loadPlaces() async {
    for (var i = 0; i < entries.length && !_closed; i += 350) {
      final rows = <String, String>{};
      for (final e in entries.skip(i).take(350)) {
        final m = e.item;
        rows[e.id] =
            '${m.asset.modifiedDateSecond}:${m.sizeBytes}:${m.createdAt.millisecondsSinceEpoch}:${m.isVideo}';
      }
      places.addAll(
        await _journey.invokeMapMethod<String, String>('places', {
              'rows': rows,
            }) ??
            {},
      );
    }
  }

  String label(CatalogEntry e) {
    final v = values[e.id];
    if (v == null) return '';
    if (v.startsWith('photo|')) {
      final fields = v.split('|');
      final scene = fields.length >= 5 ? fields[3] : '';
      final hour = e.item.createdAt.hour;
      if (v.endsWith('|pet')) return scene.isEmpty ? '宠物' : '$scene 宠物';
      if (fields.length > 2 &&
          fields[2] == 'under' &&
          (hour >= 18 || hour < 6)) {
        return '$scene 夜景';
      }
      return scene;
    }
    return switch (v) {
      'receipt' => '付款 凭证 票据',
      'chat' => '聊天',
      'qr' => '二维码',
      _ => '',
    };
  }

  Future<List<MediaItem>> find(String input, bool Function() current) async {
    final q = LibraryQuery(input);
    final result = <MediaItem>[];
    // 主题相簿与封面统计使用同一分类，不把截图正文中的“美食”等算作照片。
    const themes = {'宠物', '猫咪', '狗狗', '风景', '花草', '美食', '鸟类', '夜景'};
    final topic =
        q.type != '截图' &&
        q.type != '截屏' &&
        q.terms.length == 1 &&
        themes.contains(q.terms.first);
    final hits =
        !topic && words.isNotEmpty && q.terms.isNotEmpty && q.terms.length <= 12
        ? await _text(q.terms.join(' '))
        : const <String, String>{};
    for (var i = 0; i < entries.length; i++) {
      if (i % 400 == 0) {
        if (_closed || !current()) return [];
        if (i > 0) await Future<void>.delayed(Duration.zero);
      }
      final e = entries[i];
      if (!q.accepts(e, favorites.contains(e.id))) continue;
      if (topic) {
        if (!label(e).contains(q.terms.first)) continue;
      } else if (q.terms.isNotEmpty) {
        final meta =
            "${e.folder ?? ''} ${e.item.title ?? ''} ${places[e.id] ?? ''} ${label(e)}"
                .toLowerCase();
        if (!q.terms.every(meta.contains) &&
            (e.kind != 'screenshot' || hits[e.id] != SmartScan.version(e))) {
          continue;
        }
      }
      result.add(e.item);
    }
    return result;
  }

  bool needs(CatalogEntry e, bool ocr) {
    if (e.item.isVideo || !SmartScan.eligible(e)) return false;
    if (ocr) {
      if (e.kind != 'screenshot') return false;
      final version = SmartScan.version(e);
      return !version.endsWith('|') && words[e.id] != version;
    }
    final v = values[e.id];
    return v == null ||
        v.endsWith('|unknown') ||
        (v.startsWith('photo|') && v.split('|').length < 5);
  }

  Future<int> analyze(bool ocr, void Function(int, int) progress) async {
    _paused = false;
    final pending = entries.where((e) => needs(e, ocr)).toList();
    var failed = 0;
    progress(0, pending.length);
    if (pending.isEmpty || _closed) return 0;
    if (!ocr) {
      final scan = _scan = SmartScan();
      await scan.read(
        pending,
        values,
        cached: false,
        progress: (checked, skipped) {
          failed = skipped;
          progress(checked, pending.length);
        },
      );
      return failed;
    }
    try {
      var done = 0;
      for (final e in pending) {
        if (_closed || _paused) break;
        final version = SmartScan.version(e);
        final saved = await blurChannel.invokeListMethod<String>('textRead', {
          'rows': {e.id: version},
        });
        if (saved?.contains(e.id) == true) {
          words[e.id] = version;
        } else {
          failed++;
        }
        progress(++done, pending.length);
        await Future<void>.delayed(const Duration(milliseconds: 25));
      }
    } finally {
      await blurChannel.invokeMethod<void>('textClose');
    }
    return failed;
  }

  Future<void> clearText() async {
    await blurChannel.invokeMethod<void>('textClear');
    words.clear();
  }

  void pause() {
    _paused = true;
    _scan?.stop();
  }

  void dispose() {
    _closed = true;
    _cache.stop();
    pause();
  }
}
