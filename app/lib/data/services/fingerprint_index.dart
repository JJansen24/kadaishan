import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../models/media_item.dart';
import 'similarity.dart';

/// 仅存签名与 64 位指纹。版本随采样和哈希算法一起升级。
class FingerprintIndex {
  FingerprintIndex({Future<Directory> Function()? directory})
    : _directory = directory ?? getApplicationSupportDirectory,
      _migrate = directory == null;

  final bool _migrate;

  final Future<Directory> Function() _directory;
  final _entries = <String, Fingerprint>{};
  Future<void>? _opening;
  Future<void> _writing = Future.value();
  File? _file;
  bool _dirty = false;

  Future<void> open() => _opening ??= _read();

  Future<void> _read() async {
    try {
      _file = File('${(await _directory()).path}/fingerprints_v2.json');
      if (_migrate && !await _file!.exists()) {
        final old = File(
          '${(await getTemporaryDirectory()).path}/fingerprints_v2.json',
        );
        if (await old.exists()) await old.copy(_file!.path);
      }
      if (await _file!.exists()) {
        _entries.addAll(await compute(_decode, await _file!.readAsString()));
      }
    } catch (_) {
      // 系统清理、文件损坏或目录不可写时，仍能用内存完成本次扫描。
      _entries.clear();
    }
  }

  static Map<String, Fingerprint> _decode(String data) {
    final raw = jsonDecode(data) as Map<String, dynamic>;
    return raw.map(
      (id, v) => MapEntry(id, (pHash: v[0] as int, dHash: v[1] as int)),
    );
  }

  static String? _key(MediaItem item) {
    final changed = item.asset.modifiedDateSecond;
    if (changed == null || changed <= 0) return null;
    return '${item.id}:${item.asset.createDateSecond}:$changed:${item.width}:${item.height}';
  }

  Fingerprint? lookup(MediaItem item) => _entries[_key(item)];

  void put(MediaItem item, Fingerprint hash) {
    final key = _key(item);
    if (key == null || hash.pHash == 0) return;
    _entries[key] = hash;
    _dirty = true;
  }

  /// 仅在完整扫描后裁剪。取消扫描仍保存已完成的小批，供下次继续。
  void retain(Iterable<MediaItem> items) {
    final valid = items.map(_key).toSet();
    final before = _entries.length;
    _entries.removeWhere((key, _) => !valid.contains(key));
    if (before != _entries.length) _dirty = true;
  }

  Future<void> flush() {
    final file = _file;
    if (file == null || !_dirty) return _writing;
    _dirty = false;
    final snapshot = Map.of(_entries);
    return _writing = _writing.then((_) async {
      try {
        final temp = File('${file.path}.tmp');
        await temp.writeAsString(await compute(_encode, snapshot));
        await temp.rename(file.path);
      } catch (_) {
        _dirty = true;
      }
    });
  }

  static String _encode(Map<String, Fingerprint> data) =>
      jsonEncode(data.map((k, v) => MapEntry(k, [v.pHash, v.dHash])));
}
