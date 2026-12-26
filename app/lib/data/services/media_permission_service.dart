import 'package:photo_manager/photo_manager.dart';

/// 相册权限状态（对 photo_manager PermissionState 的领域封装）
enum MediaAccess {
  /// 完全授权
  granted,

  /// Android 14 的"仅选部分照片"，或 iOS 的 Limited
  limited,

  /// 用户拒绝 / 受限
  denied,

  /// 尚未请求
  notDetermined,
}

extension MediaAccessX on MediaAccess {
  bool get canRead =>
      this == MediaAccess.granted || this == MediaAccess.limited;
  bool get isLimited => this == MediaAccess.limited;

  String get label => switch (this) {
    MediaAccess.granted => '已授权',
    MediaAccess.limited => '部分照片',
    MediaAccess.denied => '已拒绝',
    MediaAccess.notDetermined => '未授权',
  };
}

/// Android 11 起由系统统一发起批量删除。旧版可能直接删除，需应用先确认。
enum DeleteConfirmation {
  legacy,
  systemOnly,
  systemWithSettings,
  inApp;

  bool get askInApp => this == legacy || this == inApp;
  bool get hasSettings => this == systemWithSettings || this == inApp;
}

class MediaPermissionService {
  const MediaPermissionService();

  /// 缩略图/整理不需要 GPS；开启后部分 MIUI 机型会 REVOKED_COMPAT 导致读图异常。
  static const _option = PermissionRequestOption(
    androidPermission: AndroidPermission(
      type: RequestType.common,
      mediaLocation: false,
    ),
  );

  static const _optionWithLocation = PermissionRequestOption(
    androidPermission: AndroidPermission(
      type: RequestType.common,
      mediaLocation: true,
    ),
  );

  /// 请求权限
  Future<MediaAccess> request() async {
    final ps = await PhotoManager.requestPermissionExtend(
      requestOption: _option,
    );
    return _map(ps);
  }

  Future<MediaAccess> current() async {
    final ps = await PhotoManager.getPermissionState(requestOption: _option);
    return _map(ps);
  }

  MediaAccess _map(PermissionState ps) => switch (ps) {
    PermissionState.authorized => MediaAccess.granted,
    PermissionState.limited => MediaAccess.limited,
    PermissionState.denied || PermissionState.restricted => MediaAccess.denied,
    PermissionState.notDetermined => MediaAccess.notDetermined,
  };

  /// Android 14+：让用户重新选择"可访问的照片"
  Future<void> presentLimited({RequestType type = RequestType.common}) async {
    await PhotoManager.presentLimited(type: type);
  }

  Future<void> openSettings() => PhotoManager.openSetting();

  /// 足迹页读取 EXIF 经纬度时再请求带 mediaLocation 的授权。
  Future<MediaAccess> requestForFootprint() async {
    final ps = await PhotoManager.requestPermissionExtend(
      requestOption: _optionWithLocation,
    );
    return _map(ps);
  }

  Future<MediaAccess> currentForFootprint() async {
    final ps = await PhotoManager.getPermissionState(
      requestOption: _optionWithLocation,
    );
    return _map(ps);
  }

  Future<DeleteConfirmation> deleteConfirmation() async {
    try {
      final sdk = int.parse(await PhotoManager.systemVersion());
      if (sdk < 30) return DeleteConfirmation.legacy;
      if (sdk == 30) return DeleteConfirmation.systemOnly;
      return await canManageMedia()
          ? DeleteConfirmation.inApp
          : DeleteConfirmation.systemWithSettings;
    } on Exception {
      // 无法核实系统能力时，绝不省掉应用确认。
      return DeleteConfirmation.legacy;
    }
  }

  /// Android 12 (API 31)+ 是否支持 MANAGE_MEDIA（应用内快捷删除）特殊权限
  Future<bool> supportsManageMedia() async {
    try {
      return int.parse(await PhotoManager.systemVersion()) >= 31;
    } on Exception {
      return false;
    }
  }

  /// Android 12+：MANAGE_MEDIA 特殊权限
  Future<bool> canManageMedia() => PhotoManager.canManageMedia();

  Future<bool> requestManageMedia() => PhotoManager.requestManageMedia();
}
