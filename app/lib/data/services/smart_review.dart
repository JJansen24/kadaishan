import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/media_item.dart';
import '../repositories/review_catalog.dart';
import 'blur_scan.dart';
import 'similarity.dart';

enum SuggestionKind {
  short('超短视频', '时长不超过 3 秒，可能是误触。实况片段和有声音的视频也可能很重要。'),
  recordings('旧录屏', '超过 90 天的屏幕录制，看看哪些已经用完了。'),
  darkVideo('疑似黑屏视频', '前、中、后三个取样画面都很暗。请先播放核对声音和完整内容。'),
  similar('相似视频', '时长接近，三个取样画面相似。声音和剪辑可能不同，请播放确认。'),
  black('近乎全黑', '缩略图绝大部分接近黑色，可能是镜头被挡住了。'),
  exposure('过亮或过暗', '画面有大面积的高光或阴影。雪景、夜景也可能被选中。'),
  blur('细节较少', '缩略图边缘较弱，柔焦、背景虚化也可能被选中。'),
  codes('二维码截图', '检测到二维码定位图案。没有读取链接，也无法判断是否过期。'),
  chat('疑似聊天截图', '根据聊天气泡的排列或文件名称归类。'),
  screens('旧截图', '截图已超过 30 天，看看还有没有用。'),
  stickers('表情包与动图', '按动图格式、文件名或表情包相簿归类。'),
  large('大视频', '每段超过 200 MB，先看看占空间最多的几段。'),
  receipts('疑似付款凭证', '根据版式或名称识别，可能有误。建议先备份重要凭证。'),
  pets('猫猫狗狗', '本机模型识别出可能有猫或狗的画面。喜欢的可以点开收藏。');

  const SuggestionKind(this.title, this.reason);
  final String title, reason;
  bool get manual => this == receipts || this == pets || this == similar;
}

// 每种类别只记录有限的偏好分值与暂缓期限，不记录用户看过哪张原图。
class ReviewPreferences {
  ReviewPreferences(this.prefs);
  final SharedPreferences prefs;
  static const _enabled = 'smart.learning';
  static const dailyLimit = 12;
  String _day(DateTime now) => '${now.year}-${now.month}-${now.day}';
  // 第一次处理后固定今日目标，只有四项也可以完成，避免反复补充内容。
  ({int handled, int goal}) progress(DateTime now) {
    final stored = prefs.getStringList('smart.today');
    if (stored != null && stored.length == 3 && stored.first == _day(now)) {
      final goal = (int.tryParse(stored[2]) ?? dailyLimit).clamp(1, dailyLimit);
      return (
        handled: (int.tryParse(stored[1]) ?? 0).clamp(0, goal),
        goal: goal,
      );
    }
    return (handled: 0, goal: dailyLimit);
  }

  Future<void> recordToday(
    DateTime now,
    int count, {
    required int offered,
  }) async {
    if (count <= 0 || offered <= 0) return;
    final today = progress(now);
    final goal = math.min(today.goal, today.handled + offered);
    final total = math.min(goal, today.handled + count);
    await prefs.setStringList('smart.today', [_day(now), '$total', '$goal']);
  }

  bool get learning => prefs.getBool(_enabled) ?? true;
  Future<void> enable(bool on) async {
    await prefs.setBool(_enabled, on);
  }

  String _key(SuggestionKind kind) => 'smart.${kind.name}';
  int weight(SuggestionKind kind) =>
      learning ? prefs.getInt(_key(kind)) ?? 0 : 0;
  bool quiet(SuggestionKind kind, DateTime now) =>
      (prefs.getInt('${_key(kind)}.until') ?? 0) > now.millisecondsSinceEpoch;
  Future<void> snooze(SuggestionKind kind, DateTime? now) async {
    final key = '${_key(kind)}.until';
    if (now == null) {
      await prefs.remove(key);
    } else {
      await prefs.setInt(
        key,
        now.add(const Duration(days: 7)).millisecondsSinceEpoch,
      );
    }
  }

  Future<void> feedback(
    SuggestionKind kind, {
    required int kept,
    required int marked,
  }) async {
    if (!learning || kept == marked || kind.manual) return;
    final step = (marked - kept).clamp(-3, 3);
    await prefs.setInt(_key(kind), (weight(kind) + step).clamp(-9, 9));
  }

  Future<void> reset() async {
    for (final k in SuggestionKind.values) {
      await prefs.remove(_key(k));
      await snooze(k, null);
    }
  }
}

class SmartScan {
  final run = DateTime.now().microsecondsSinceEpoch.toString();
  bool stopped = false;
  Future<void> stop() async {
    if (stopped) return;
    stopped = true;
    try {
      await const MethodChannel('cn.fanpian/review')
          .invokeMethod<void>('cancel', run);
    } on PlatformException {
      /* Dart 也会停止下一批 */
    } on MissingPluginException {
      /* 无原生分析器时只提供基础建议 */
    }
  }

  static String version(CatalogEntry entry) {
    final type = entry.item.isVideo
        ? 'v'
        : entry.kind == 'screenshot'
        ? 's'
        : 'p';
    return '$type|${BlurScan.version(entry.item)}';
  }

  static bool eligible(CatalogEntry e) => e.item.isVideo
      ? e.item.durationMs > 0
      : e.kind != 'gif' && math.min(e.item.width, e.item.height) >= 96;

  Future<void> read(
    List<CatalogEntry> entries,
    Map<String, String> values, {
    required bool cached,
    bool qualityOnly = false,
    required void Function(int checked, int skipped) progress,
  }) async {
    var skipped = 0;
    try {
      for (var i = 0; i < entries.length && !stopped;) {
        final batch = entries
            .skip(i)
            .take(cached ? 400 : (i == 0 ? 3 : 8))
            .toList();
        final rows = {
          for (final e in batch)
            e.id: qualityOnly && !cached
                ? 'q|${BlurScan.version(e.item)}'
                : version(e),
        };
        final results = await blurChannel.invokeMapMethod<String, String>(
          cached ? 'insights' : 'inspect',
          {'run': run, 'rows': rows},
        );
        if (stopped) return;
        if (results == null) throw StateError('无法读取分析结果');
        if (!cached) skipped += rows.length - results.length;
        values.addAll(results);
        i += batch.length;
        progress(i, skipped);
      }
    } finally {
      if (!cached) {
        try {
          await blurChannel.invokeMethod<void>('finishSmart', {});
        } on PlatformException {
          /* 后续任务仍可使用同一个模型。 */
        } on MissingPluginException {
          /* 无插件 */
        }
      }
    }
  }
}

class PhotoAssessment {
  const PhotoAssessment(this.detail, this.light);
  final double detail;
  final String light;
  static PhotoAssessment? from(String? value) {
    if (value == null || !value.startsWith('photo|')) return null;
    final parts = value.split('|');
    if (parts.length < 3) return null;
    final score = double.tryParse(parts[1]);
    return score == null || !score.isFinite || score < -1
        ? null
        : PhotoAssessment(score, parts[2]);
  }

  static ({int index, int score, String reason})? bestOf(
    List<MediaItem> items,
    Map<String, String> values,
  ) {
    if (items.length < 2) return null;
    final ranked = <({int index, int score, PhotoAssessment quality})>[];
    for (final (i, m) in items.indexed) {
      final quality = from(values[m.id]);
      if (quality == null) return null;
      ranked.add((index: i, score: quality.score(m), quality: quality));
    }
    ranked.sort(
      (a, b) => a.score == b.score
          ? a.index.compareTo(b.index)
          : b.score.compareTo(a.score),
    );
    final a = ranked.first, b = ranked[1];
    final reason = a.score - b.score < 4
        ? '画质接近，按喜好选'
        : a.quality.light == 'ok' && b.quality.light != 'ok'
        ? '曝光更均衡'
        : a.quality.light != 'black' && b.quality.light == 'black'
        ? '暗部保留更多细节'
        : a.quality.detail > b.quality.detail
        ? '细节更清晰'
        : '分辨率更高';
    return (index: a.index, score: a.score, reason: reason);
  }

  int score(MediaItem item) {
    final pixels = (item.width * item.height / 12000000).clamp(0.0, 1.0);
    final sharpness = math.sqrt(detail.clamp(0, 400) / 400);
    final lightPoints = light == 'black'
        ? 0
        : light == 'ok'
        ? 30
        : 10;
    return (sharpness * 55 + lightPoints + pixels * 15).round();
  }
}

class SmartPlan {
  late final int handled, goal;
  final buckets = <SuggestionKind, ReviewBucket>{};
  final kinds = <String, SuggestionKind>{};
  final daily = ReviewBucket('smart.day', '今天先看这些');
  final similar = MatchResult();
  final List<SuggestionKind> order = [];
  final hints = <String, String>{};
  void _add(SuggestionKind kind, CatalogEntry e, {String? label}) {
    (buckets[kind] ??= ReviewBucket(
      'smart.${kind.name}',
      kind.title,
    )).add(e, false);
    kinds[e.id] = kind;
    hints[e.id] = label ?? kind.title;
  }

  SmartPlan(
    ReviewCatalog data,
    Map<String, String> values,
    ReviewPreferences prefs,
    DateTime now,
  ) {
    final videoMatches = _videos(data.all.entries, values);
    for (final group in videoMatches) {
      similar.addCopies(group, {});
      for (final e in group) {
        _add(SuggestionKind.similar, e);
      }
    }
    final cutoff = now.subtract(const Duration(days: 30));
    final oldRecording = now.subtract(const Duration(days: 90));
    for (final e in data.all.entries) {
      if (kinds.containsKey(e.id)) continue;
      final m = e.item;
      final name = '${e.folder ?? ""}/${m.title ?? ""}'.toLowerCase();
      final value = values[e.id];
      if (m.isVideo) {
        if (value == 'darkVideo') {
          _add(SuggestionKind.darkVideo, e);
        } else if (m.durationMs > 0 && m.durationMs <= 3000) {
          _add(
            SuggestionKind.short,
            e,
            label: '仅 ${(m.durationMs / 1000).toStringAsFixed(1)} 秒',
          );
        } else if (e.kind == 'recording' &&
            m.createdAt.isBefore(oldRecording)) {
          _add(SuggestionKind.recordings, e);
        } else if (e.bytes > 200 << 20) {
          _add(SuggestionKind.large, e);
        }
      } else if (value == 'receipt' || _receipts.hasMatch(name)) {
        _add(SuggestionKind.receipts, e);
      } else if (value == 'qr' || _qr.hasMatch(name)) {
        _add(SuggestionKind.codes, e);
      } else if (value == 'chat' || _chat.hasMatch(name)) {
        _add(SuggestionKind.chat, e);
      } else if (e.kind == 'screenshot') {
        if (m.createdAt.isBefore(cutoff)) _add(SuggestionKind.screens, e);
      } else if (e.kind == 'gif' || _stickers.hasMatch(name)) {
        _add(SuggestionKind.stickers, e);
      } else if (value?.endsWith('|pet') == true) {
        _add(SuggestionKind.pets, e);
      } else {
        final quality = PhotoAssessment.from(value);
        if (quality == null || value!.endsWith('|unknown')) continue;
        if (quality.light == 'black') {
          _add(SuggestionKind.black, e);
        } else if (quality.light == 'under' || quality.light == 'over') {
          _add(
            SuggestionKind.exposure,
            e,
            label: quality.light == 'under' ? '画面偏暗' : '画面偏亮',
          );
        } else if (quality.detail >= 0 && quality.detail < 36) {
          _add(SuggestionKind.blur, e);
        }
      }
    }
    int rank(SuggestionKind k) =>
        (prefs.quiet(k, now) ? 1000 : 0) +
        (k.manual ? 500 : 0) +
        k.index -
        2 * prefs.weight(k);
    order.addAll(buckets.keys);
    order.sort(
      (a, b) => rank(a) == rank(b)
          ? a.index.compareTo(b.index)
          : rank(a).compareTo(rank(b)),
    );
    buckets[SuggestionKind.large]?.entries.sort(
      (a, b) => b.bytes.compareTo(a.bytes),
    );
    final today = prefs.progress(now);
    handled = today.handled;
    goal = today.goal;
    final remaining = goal - handled;
    if (remaining <= 0) return;
    final seen = <String>{};
    // 最新一周先留给用户自己看。首批最多 12 个，每类不超过 4 个。
    final recent = now.subtract(const Duration(days: 7));
    for (final kind in order) {
      if (kind.manual || prefs.quiet(kind, now) || prefs.weight(kind) <= -5) {
        continue;
      }
      final list = buckets[kind]!.entries;
      var added = 0;
      for (final e in list) {
        final time = e.item.createdAt;
        if (time.year <= 1970 ||
            !time.isBefore(recent) ||
            e.added >= recent.millisecondsSinceEpoch ~/ 1000) {
          continue;
        }
        if (seen.add(e.id)) {
          daily.add(e, false);
          added++;
        }
        if (added >= 4 || daily.entries.length >= remaining) break;
      }
      if (daily.entries.length >= remaining) break;
    }
  }
  static final _receipts = RegExp('支付|收款|付款|账单|转账|发票|receipt|payment|invoice');
  static final _qr = RegExp('二维码|qr[_ -]?code');
  static final _chat = RegExp('聊天记录|聊天截图|chat[_ -]?history');
  static final _stickers = RegExp('表情包|sticker|emoticon');

  static List<List<CatalogEntry>> _videos(
    List<CatalogEntry> rows,
    Map<String, String> values,
  ) {
    final bands = <int, List<(CatalogEntry, List<int>)>>{};
    final groups = <String, List<CatalogEntry>>{};
    for (final e in rows) {
      final raw = values[e.id];
      if (!e.item.isVideo || raw == null || !raw.startsWith('video|')) continue;
      final hashes = raw
          .split('|')
          .skip(1)
          .map((s) => int.tryParse(s) ?? 0)
          .toList();
      if (hashes.length != 3 ||
          hashes.any(
            (h) =>
                PerceptualHash.distance(h, 0) < 6 ||
                PerceptualHash.distance(h, 0) > 58,
          )) {
        continue;
      }
      final ms = e.item.durationMs;
      final key = ms ~/ 1000;
      CatalogEntry? seed;
      for (var k = key - 1; k <= key + 1 && seed == null; k++) {
        final list = bands[k];
        if (list == null) continue;
        for (final (other, h) in list.reversed.take(96)) {
          if ((ms - other.item.durationMs).abs() > 800 ||
              (other.item.aspectRatio - e.item.aspectRatio).abs() > .08) {
            continue;
          }
          if ([
            0,
            1,
            2,
          ].every((i) => PerceptualHash.distance(h[i], hashes[i]) <= 7)) {
            seed = other;
            break;
          }
        }
      }
      if (seed == null) {
        (bands[key] ??= []).add((e, hashes));
      } else {
        (groups[seed.id] ??= [seed]).add(e);
      }
    }
    return groups.values.toList();
  }
}
