import 'package:flutter/services.dart';

/// 云端已备份的单个相簿统计。
class CloudBackupAlbum {
  const CloudBackupAlbum({
    required this.name,
    required this.count,
    required this.bytes,
  });

  final String name;
  final int count;
  final int bytes;

  factory CloudBackupAlbum.fromMap(Map<Object?, Object?> map) =>
      CloudBackupAlbum(
        name: (map['name'] as String?) ?? '未命名',
        count: (map['count'] as num?)?.toInt() ?? 0,
        bytes: (map['bytes'] as num?)?.toInt() ?? 0,
      );
}

/// 云端私人备份空间概览。
class CloudBackupSummary {
  const CloudBackupSummary({
    required this.used,
    required this.quota,
    required this.albums,
  });

  final int used;
  final int quota;
  final List<CloudBackupAlbum> albums;

  int get totalCount => albums.fold(0, (sum, a) => sum + a.count);
  int get totalOriginalBytes => albums.fold(0, (sum, a) => sum + a.bytes);
  int get available => (quota - used).clamp(0, quota);
  double get ratio => quota <= 0 ? 0 : (used / quota).clamp(0.0, 1.0);

  factory CloudBackupSummary.fromMap(Map<Object?, Object?> map) {
    final raw = (map['albums'] as List?) ?? const [];
    final albums = raw
        .whereType<Map<Object?, Object?>>()
        .map(CloudBackupAlbum.fromMap)
        .toList()
      ..sort((a, b) => b.bytes.compareTo(a.bytes));
    return CloudBackupSummary(
      used: (map['used'] as num?)?.toInt() ?? 0,
      quota: (map['quota'] as num?)?.toInt() ?? 0,
      albums: albums,
    );
  }
}

/// 上传前本地核对结果。
class CloudBackupPlan {
  const CloudBackupPlan({
    required this.count,
    required this.bytes,
    required this.locationGranted,
  });

  final int count;
  final int bytes;
  final bool locationGranted;

  factory CloudBackupPlan.fromMap(Map<Object?, Object?> map) => CloudBackupPlan(
    count: (map['count'] as num?)?.toInt() ?? 0,
    bytes: (map['bytes'] as num?)?.toInt() ?? 0,
    locationGranted: map['location'] == true,
  );
}

/// 实时传输进度。
class CloudBackupProgress {
  const CloudBackupProgress({
    required this.index,
    required this.total,
    required this.bytes,
    required this.size,
  });

  final int index;
  final int total;
  final int bytes;
  final int size;

  double get fraction {
    if (size > 0) return (bytes / size).clamp(0.0, 1.0);
    if (total > 0) return (index / total).clamp(0.0, 1.0);
    return 0;
  }

  factory CloudBackupProgress.fromMap(Map<Object?, Object?> map) =>
      CloudBackupProgress(
        index: (map['index'] as num?)?.toInt() ?? 0,
        total: (map['total'] as num?)?.toInt() ?? 0,
        bytes: (map['bytes'] as num?)?.toInt() ?? 0,
        size: (map['size'] as num?)?.toInt() ?? 0,
      );
}

/// 一次加密备份或恢复任务的执行结果。
class CloudBackupRunResult {
  const CloudBackupRunResult({
    required this.summary,
    required this.done,
    required this.skipped,
    required this.remaining,
    required this.reason,
  });

  final CloudBackupSummary summary;
  final int done;
  final int skipped;
  final int remaining;
  final String reason;

  bool get stoppedEarly => remaining > 0;
  bool get cancelled => reason == 'cancelled';

  factory CloudBackupRunResult.fromMap(Map<Object?, Object?> map) =>
      CloudBackupRunResult(
        summary: CloudBackupSummary.fromMap(map),
        done: (map['done'] as num?)?.toInt() ?? 0,
        skipped: (map['skipped'] as num?)?.toInt() ?? 0,
        remaining: (map['remaining'] as num?)?.toInt() ?? 0,
        reason: (map['reason'] as String?) ?? '',
      );
}

/// 备份通道异常（包含面向用户的清晰原因，不泄露底层密钥或原始堆栈）。
class CloudBackupException implements Exception {
  const CloudBackupException(this.code);
  final String code;

  String get message => describeError(code);

  static String describeError(String code) => switch (code) {
    'version' => '加密云备份需要 Android 10 及以上系统',
    'code' => '恢复码无效或与服务器不匹配，请核对后重试',
    'wifi' => '当前未连接 Wi-Fi，已暂停传输（可切换 Wi-Fi 或关闭「仅 Wi-Fi」开关）',
    'full' => '云端私人空间已满，无法继续上传',
    'busy' => '备份空间正在处理另一项写入，请稍后重试',
    'permission' => '缺少相册读取权限，请先在系统设置中允许访问照片和视频',
    'integrity' => '加密校验未通过，为保护数据安全已中止本次操作',
    'storage' => '手机可用存储空间不足，请至少预留 100 MB 后重试',
    'empty' => '所选相簿里没有可处理的照片或视频',
    'file' => '部分原件已被移走或修改，已跳过这些文件',
    'cancelled' => '已停止本次传输',
    'network' => '网络连接中断或超时，请检查网络后重试',
    'server' => '备份服务暂时不可用，请稍后重试',
    'unsupported' => '当前设备环境暂不支持原生加密备份通道',
    _ => '操作未能完成，请稍后重试',
  };

  @override
  String toString() => 'CloudBackupException($code)';
}

/// 主动加密云备份与恢复通道封装。
///
/// 安全约束：
/// - 所有调用必须由用户手动发起，无任何后台定时任务。
/// - 恢复码仅在内存单次会话传递，绝不持久化到磁盘或日志。
class CloudBackupService {
  CloudBackupService({
    MethodChannel? channel,
    MethodChannel? controlChannel,
  }) : _channel = channel ?? const MethodChannel('cn.fanpian/backup'),
       _control =
           controlChannel ?? const MethodChannel('cn.fanpian/backup-control');

  static final RegExp codePattern = RegExp(r'^FP1-[A-Za-z0-9_-]{43}$');

  final MethodChannel _channel;
  final MethodChannel _control;

  static bool isValidCode(String raw) => codePattern.hasMatch(raw.trim());

  /// 注册实时进度回调，返回取消监听函数。
  VoidCallback listenProgress(void Function(CloudBackupProgress) onProgress) {
    _control.setMethodCallHandler((call) async {
      if (call.method == 'progress' && call.arguments is Map) {
        onProgress(
          CloudBackupProgress.fromMap(
            call.arguments as Map<Object?, Object?>,
          ),
        );
      }
      return null;
    });
    return () => _control.setMethodCallHandler(null);
  }

  Future<CloudBackupSummary> connect({
    required String code,
    required bool wifiOnly,
  }) async {
    final res = await _invoke('connect', {
      'code': code.trim(),
      'wifi': wifiOnly,
    });
    return CloudBackupSummary.fromMap(res);
  }

  Future<CloudBackupPlan> plan({
    required String code,
    required List<String> albumIds,
    required bool wifiOnly,
  }) async {
    final res = await _invoke('plan', {
      'code': code.trim(),
      'albums': albumIds,
      'wifi': wifiOnly,
    });
    return CloudBackupPlan.fromMap(res);
  }

  Future<CloudBackupRunResult> upload({
    required String code,
    required bool wifiOnly,
  }) async {
    final res = await _invoke('upload', {
      'code': code.trim(),
      'wifi': wifiOnly,
    });
    return CloudBackupRunResult.fromMap(res);
  }

  Future<CloudBackupRunResult> restore({
    required String code,
    required List<String> albumNames,
    required bool wifiOnly,
  }) async {
    final res = await _invoke('restore', {
      'code': code.trim(),
      'albums': albumNames,
      'wifi': wifiOnly,
    });
    return CloudBackupRunResult.fromMap(res);
  }

  Future<void> cancel() async {
    try {
      await _control.invokeMethod<void>('cancel');
    } on MissingPluginException {
      // 忽略测试环境无实现
    } on PlatformException {
      // 忽略取消时的状态异常
    }
  }

  Future<void> lock() async {
    try {
      await _channel.invokeMethod<void>('lock');
    } on MissingPluginException {
      // 忽略测试环境无实现
    } on PlatformException {
      // 忽略锁定时的状态异常
    }
  }

  Future<Map<Object?, Object?>> _invoke(
    String method,
    Map<String, Object?> args,
  ) async {
    try {
      final raw = await _channel.invokeMethod<Object?>(method, args);
      if (raw is Map<Object?, Object?>) return raw;
      throw const CloudBackupException('failed');
    } on PlatformException catch (e) {
      throw CloudBackupException(e.code);
    } on MissingPluginException {
      throw const CloudBackupException('unsupported');
    }
  }
}
