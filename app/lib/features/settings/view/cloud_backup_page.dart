import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_theme.dart';
import '../../../data/models/media_item.dart';
import '../../../data/repositories/media_repository.dart';
import '../../../data/services/cloud_backup_service.dart';
import '../../../data/services/media_permission_service.dart';
import '../../../widgets/app_ui.dart';
import '../../../widgets/glass.dart';
import '../../../widgets/media_thumb.dart';

enum _BackupTab { upload, restore }

enum _RunMode { upload, restore }

/// 端到端加密云备份页面（默认关闭、手动触发、退出即锁）。
class CloudBackupPage extends StatefulWidget {
  const CloudBackupPage({
    super.key,
    this.service,
    this.repository,
    this.permission,
  });

  final CloudBackupService? service;
  final MediaRepository? repository;
  final MediaPermissionService? permission;

  @override
  State<CloudBackupPage> createState() => _CloudBackupPageState();
}

class _CloudBackupPageState extends State<CloudBackupPage> {
  late final CloudBackupService _service =
      widget.service ?? CloudBackupService();
  late final MediaRepository _repo = widget.repository ?? MediaRepository();
  late final MediaPermissionService _perm =
      widget.permission ?? const MediaPermissionService();

  final TextEditingController _codeCtrl = TextEditingController();
  VoidCallback? _unlistenProgress;

  // 仅保留在当前页面内存中；退出或锁定时立刻清零。
  String _activeCode = '';
  bool _obscureCode = true;
  bool _wifiOnly = true;
  bool _connecting = false;
  bool _refreshing = false;
  bool _planning = false;
  bool _loadingLocalAlbums = false;
  String? _localAlbumsError;

  CloudBackupSummary? _summary;
  List<AlbumItem> _localAlbums = const [];
  final Set<String> _selectedLocalIds = <String>{};
  final Set<String> _selectedRemoteNames = <String>{};

  _BackupTab _tab = _BackupTab.upload;
  _RunMode? _running;
  bool _cancelling = false;
  CloudBackupProgress? _progress;
  ({
    _RunMode mode,
    CloudBackupRunResult result,
  })? _lastReport;

  bool get _connected => _summary != null && _activeCode.isNotEmpty;
  bool get _busy => _running != null;

  @override
  void initState() {
    super.initState();
    _unlistenProgress = _service.listenProgress((p) {
      if (!mounted || _running == null) return;
      setState(() => _progress = p);
    });
  }

  @override
  void dispose() {
    _unlistenProgress?.call();
    _activeCode = '';
    _codeCtrl.clear();
    _codeCtrl.dispose();
    if (_running != null) {
      _service.cancel();
    }
    _service.lock();
    super.dispose();
  }

  Future<void> _pasteCode() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text?.trim() ?? '';
    if (!mounted) return;
    if (text.isEmpty) {
      showAppToast(context, '剪贴板里没有可粘贴的内容', tone: AppToastTone.info);
      return;
    }
    _codeCtrl.text = text;
    _codeCtrl.selection = TextSelection.collapsed(offset: text.length);
    setState(() {});
  }

  Future<void> _connect() async {
    final code = _codeCtrl.text.trim();
    if (!CloudBackupService.isValidCode(code)) {
      showAppToast(
        context,
        '请输入正确的 FP1 恢复码（以 FP1- 开头，共 47 位）',
        tone: AppToastTone.warning,
      );
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() => _connecting = true);
    try {
      final summary = await _service.connect(code: code, wifiOnly: _wifiOnly);
      if (!mounted) return;
      setState(() {
        _activeCode = code;
        _summary = summary;
        _lastReport = null;
        _connecting = false;
      });
      _codeCtrl.clear();
      showAppToast(context, '已连接加密备份空间', tone: AppToastTone.success);
      await _loadLocalAlbums();
    } on CloudBackupException catch (e) {
      if (!mounted) return;
      setState(() => _connecting = false);
      showAppToast(context, e.message, tone: AppToastTone.error);
    }
  }

  Future<void> _refresh() async {
    if (!_connected || _busy || _refreshing) return;
    setState(() => _refreshing = true);
    try {
      final summary = await _service.connect(
        code: _activeCode,
        wifiOnly: _wifiOnly,
      );
      if (!mounted) return;
      final existingRemote = summary.albums.map((a) => a.name).toSet();
      setState(() {
        _summary = summary;
        _selectedRemoteNames.removeWhere((n) => !existingRemote.contains(n));
        _refreshing = false;
      });
      await _loadLocalAlbums();
    } on CloudBackupException catch (e) {
      if (!mounted) return;
      setState(() => _refreshing = false);
      showAppToast(context, e.message, tone: AppToastTone.error);
    }
  }

  Future<void> _loadLocalAlbums() async {
    if (_loadingLocalAlbums) return;
    setState(() {
      _loadingLocalAlbums = true;
      _localAlbumsError = null;
    });
    try {
      final access = await _perm.current();
      if (!mounted) return;
      if (!access.canRead) {
        setState(() {
          _localAlbums = const [];
          _selectedLocalIds.clear();
          _localAlbumsError = '尚未授权相册访问，请先允许读取照片和视频';
          _loadingLocalAlbums = false;
        });
        return;
      }
      final list = await _repo.loadAlbums();
      if (!mounted) return;
      final validIds = list.map((a) => a.id).toSet();
      setState(() {
        _localAlbums = list;
        _selectedLocalIds.removeWhere((id) => !validIds.contains(id));
        _loadingLocalAlbums = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _localAlbumsError = '暂时无法读取手机相簿，请稍后重试';
        _loadingLocalAlbums = false;
      });
    }
  }

  Future<void> _lock() async {
    if (_busy) return;
    await _service.lock();
    if (!mounted) return;
    setState(() {
      _activeCode = '';
      _summary = null;
      _localAlbums = const [];
      _selectedLocalIds.clear();
      _selectedRemoteNames.clear();
      _progress = null;
      _lastReport = null;
      _codeCtrl.clear();
    });
    showAppToast(context, '已锁定并清除内存中的恢复码', tone: AppToastTone.info);
  }

  Future<void> _startUploadFlow() async {
    if (!_connected || _busy || _planning || _selectedLocalIds.isEmpty) return;
    setState(() => _planning = true);
    CloudBackupPlan plan;
    try {
      plan = await _service.plan(
        code: _activeCode,
        albumIds: _selectedLocalIds.toList(),
        wifiOnly: _wifiOnly,
      );
    } on CloudBackupException catch (e) {
      if (!mounted) return;
      setState(() => _planning = false);
      showAppToast(context, e.message, tone: AppToastTone.error);
      return;
    }
    if (!mounted) return;
    setState(() => _planning = false);

    if (plan.count == 0) {
      showAppToast(context, '所选相簿里暂无可备份的照片或视频', tone: AppToastTone.info);
      return;
    }

    final confirm = await _showUploadConfirmDialog(plan);
    if (!mounted || confirm != true) return;

    setState(() {
      _running = _RunMode.upload;
      _cancelling = false;
      _progress = CloudBackupProgress(
        index: 1,
        total: plan.count,
        bytes: 0,
        size: plan.bytes,
      );
      _lastReport = null;
    });

    try {
      final result = await _service.upload(
        code: _activeCode,
        wifiOnly: _wifiOnly,
      );
      if (!mounted) return;
      setState(() {
        _running = null;
        _cancelling = false;
        _progress = null;
        _summary = result.summary;
        _lastReport = (mode: _RunMode.upload, result: result);
      });
      _toastResult(_RunMode.upload, result);
    } on CloudBackupException catch (e) {
      if (!mounted) return;
      setState(() {
        _running = null;
        _cancelling = false;
        _progress = null;
      });
      showAppToast(context, e.message, tone: AppToastTone.error);
    }
  }

  Future<bool?> _showUploadConfirmDialog(CloudBackupPlan initialPlan) async {
    var locationGranted = initialPlan.locationGranted;
    final available = _summary?.available ?? 0;
    final mayExceed = initialPlan.bytes > available && available > 0;
    return showDialog<bool>(
      context: context,
      barrierColor: context.isDark ? context.c.scrim : Colors.black45,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          final c = ctx.c;
          final dark = ctx.isDark;
          return Dialog(
            backgroundColor: Colors.transparent,
            insetPadding: const EdgeInsets.symmetric(horizontal: 24),
            child: Container(
              padding: const EdgeInsets.fromLTRB(22, 22, 22, 18),
              decoration: BoxDecoration(
                color: c.popover,
                borderRadius: BorderRadius.circular(24),
                border: Border.all(color: c.rim),
                boxShadow: [
                  BoxShadow(
                    color: c.shadow.withValues(alpha: dark ? 0.55 : 0.22),
                    blurRadius: 30,
                    offset: const Offset(0, 12),
                  ),
                ],
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(
                        Icons.lock_outline_rounded,
                        size: 20,
                        color: c.accentDeep,
                      ),
                      const SizedBox(width: 9),
                      Expanded(
                        child: Text(
                          '确认加密备份？',
                          style: AppText.h1Small(c).copyWith(
                            fontSize: 18,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Text(
                    '将扫描所选 ${_selectedLocalIds.length} 个相簿共 ${initialPlan.count} 项原件（约 ${formatBytes(initialPlan.bytes)}）。已备份过的原件会自动跳过，不会重复占用空间。',
                    style: AppText.sub(
                      c,
                    ).copyWith(fontSize: 14, height: 1.55, color: c.ink2),
                  ),
                  if (mayExceed) ...[
                    const SizedBox(height: 10),
                    Container(
                      padding: const EdgeInsets.all(11),
                      decoration: BoxDecoration(
                        color: c.danger.withValues(alpha: dark ? 0.14 : 0.08),
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Icon(
                            Icons.info_outline_rounded,
                            size: 16,
                            color: c.danger,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              '云端剩余约 ${formatBytes(available)}，超出配额前会自动停下（已备份过的内容不会重复计费）。',
                              style: TextStyle(
                                fontSize: 12.5,
                                height: 1.45,
                                color: c.danger,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                  if (!locationGranted) ...[
                    const SizedBox(height: 10),
                    Container(
                      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
                      decoration: BoxDecoration(
                        color: c.raised,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: c.glassLine),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Icon(
                                Icons.location_on_outlined,
                                size: 15,
                                color: c.accentDeep,
                              ),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Text(
                                  '尚未开启媒体位置权限',
                                  style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w700,
                                    color: c.ink,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 4),
                          Text(
                            '未授权时系统会自动抹除备份原件中的拍摄位置信息。你也可以直接继续备份。',
                            style: TextStyle(
                              fontSize: 12,
                              height: 1.45,
                              color: c.ink3,
                            ),
                          ),
                          const SizedBox(height: 8),
                          Align(
                            alignment: Alignment.centerLeft,
                            child: GestureDetector(
                              onTap: () async {
                                await _perm.requestForFootprint();
                                final refreshed = await _service.plan(
                                  code: _activeCode,
                                  albumIds: _selectedLocalIds.toList(),
                                  wifiOnly: _wifiOnly,
                                );
                                if (!ctx.mounted) return;
                                setDialogState(
                                  () => locationGranted =
                                      refreshed.locationGranted,
                                );
                              },
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 5,
                                ),
                                decoration: BoxDecoration(
                                  color: c.accent.withValues(
                                    alpha: dark ? 0.2 : 0.28,
                                  ),
                                  borderRadius: BorderRadius.circular(99),
                                ),
                                child: Text(
                                  '授予媒体位置权限',
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w700,
                                    color: dark ? c.accent : c.accentDeep,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                  const SizedBox(height: 18),
                  Row(
                    children: [
                      Expanded(
                        child: Material(
                          color: c.raised,
                          borderRadius: BorderRadius.circular(14),
                          clipBehavior: Clip.antiAlias,
                          child: InkWell(
                            onTap: () => Navigator.of(ctx).pop(false),
                            child: SizedBox(
                              height: 44,
                              child: Center(
                                child: Text(
                                  '取消',
                                  style: TextStyle(
                                    fontSize: 14.5,
                                    fontWeight: FontWeight.w600,
                                    color: c.ink2,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Material(
                          color: c.accent,
                          borderRadius: BorderRadius.circular(14),
                          clipBehavior: Clip.antiAlias,
                          child: InkWell(
                            onTap: () => Navigator.of(ctx).pop(true),
                            child: SizedBox(
                              height: 44,
                              child: Center(
                                child: Text(
                                  '开始加密备份',
                                  style: TextStyle(
                                    fontSize: 14.5,
                                    fontWeight: FontWeight.w700,
                                    color: c.accentText,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Future<void> _startRestoreFlow() async {
    if (!_connected || _busy || _selectedRemoteNames.isEmpty) return;
    final summary = _summary!;
    final selected = summary.albums
        .where((a) => _selectedRemoteNames.contains(a.name))
        .toList();
    if (selected.isEmpty) return;
    final totalCount = selected.fold(0, (s, a) => s + a.count);
    final totalBytes = selected.fold(0, (s, a) => s + a.bytes);

    final confirmed = await showAppConfirmDialog(
      context: context,
      title: '从云端恢复原件？',
      message:
          '将解密并恢复 ${selected.length} 个相簿共 $totalCount 项（约 ${formatBytes(totalBytes)}）到手机相册的「DCIM/翻篇恢复/」目录。已存在的相同原件会自动跳过。',
      icon: Icons.cloud_download_outlined,
      cancelLabel: '取消',
      confirmLabel: '开始恢复',
    );
    if (!mounted || confirmed != true) return;

    setState(() {
      _running = _RunMode.restore;
      _cancelling = false;
      _progress = CloudBackupProgress(
        index: 1,
        total: totalCount,
        bytes: 0,
        size: totalBytes,
      );
      _lastReport = null;
    });

    try {
      final result = await _service.restore(
        code: _activeCode,
        albumNames: selected.map((a) => a.name).toList(),
        wifiOnly: _wifiOnly,
      );
      if (!mounted) return;
      setState(() {
        _running = null;
        _cancelling = false;
        _progress = null;
        _summary = result.summary;
        _lastReport = (mode: _RunMode.restore, result: result);
      });
      _toastResult(_RunMode.restore, result);
      await _loadLocalAlbums();
    } on CloudBackupException catch (e) {
      if (!mounted) return;
      setState(() {
        _running = null;
        _cancelling = false;
        _progress = null;
      });
      showAppToast(context, e.message, tone: AppToastTone.error);
    }
  }

  void _toastResult(_RunMode mode, CloudBackupRunResult result) {
    final verb = mode == _RunMode.upload ? '备份' : '恢复';
    if (result.cancelled) {
      showAppToast(
        context,
        '已停止$verb：完成 ${result.done} 项，剩余 ${result.remaining} 项',
        tone: AppToastTone.info,
      );
      return;
    }
    if (result.stoppedEarly) {
      showAppToast(
        context,
        '${CloudBackupException.describeError(result.reason)}（已完成 ${result.done} 项，剩余 ${result.remaining} 项）',
        tone: AppToastTone.warning,
      );
      return;
    }
    if (result.done == 0 && result.skipped > 0) {
      showAppToast(
        context,
        '所选 ${result.skipped} 项都已$verb过，无需重复传输',
        tone: AppToastTone.success,
      );
      return;
    }
    final skipText = result.skipped > 0 ? '，跳过已存在 ${result.skipped} 项' : '';
    showAppToast(
      context,
      '已完成$verb ${result.done} 项$skipText',
      tone: AppToastTone.success,
    );
  }

  Future<void> _cancelTask() async {
    if (!_busy || _cancelling) return;
    setState(() => _cancelling = true);
    await _service.cancel();
  }

  Future<void> _handleBackAttempt() async {
    if (!_busy) {
      if (mounted) Navigator.pop(context);
      return;
    }
    final stop = await showAppConfirmDialog(
      context: context,
      title: '停止传输并退出？',
      message: '当前正在加密传输原件。退出将停止未开始的项目，已完成的文件会安全保留，并立即锁定恢复码。',
      icon: Icons.warning_amber_rounded,
      cancelLabel: '继续传输',
      confirmLabel: '停止并退出',
      destructive: true,
    );
    if (!mounted || stop != true) return;
    await _cancelTask();
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return PopScope(
      canPop: !_busy,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _handleBackAttempt();
      },
      child: Scaffold(
        backgroundColor: c.paper,
        body: PaperBackground(
          child: SafeArea(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 640),
                child: Column(
                  children: [
                    _buildHeader(c),
                    Expanded(
                      child: _connected
                          ? _buildConnectedBody(c)
                          : _buildUnlockBody(c),
                    ),
                    if (_connected && !_busy) _buildBottomActionBar(c),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildHeader(AppColors c) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
      child: Row(
        children: [
          GlassIconButton(
            icon: Icons.arrow_back_rounded,
            tooltip: '返回',
            size: 42,
            iconSize: 22,
            onTap: _handleBackAttempt,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              '加密云备份',
              style: AppText.h1Small(c).copyWith(fontSize: 24),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          if (_connected) ...[
            GlassIconButton(
              icon: Icons.refresh_rounded,
              tooltip: '刷新目录',
              size: 40,
              iconSize: 20,
              onTap: _busy || _refreshing ? null : _refresh,
            ),
            const SizedBox(width: 8),
            GlassIconButton(
              icon: Icons.lock_outline_rounded,
              tooltip: '锁定退出',
              size: 40,
              iconSize: 20,
              onTap: _busy ? null : _lock,
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildUnlockBody(AppColors c) {
    final dark = context.isDark;
    final codeText = _codeCtrl.text.trim();
    final valid = CloudBackupService.isValidCode(codeText);

    return ListView(
      padding: const EdgeInsets.fromLTRB(AppSpace.pageH, 6, AppSpace.pageH, 32),
      children: [
        GlassCard(
          padding: const EdgeInsets.fromLTRB(18, 18, 18, 18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      color: c.accent.withValues(alpha: dark ? 0.20 : 0.28),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    alignment: Alignment.center,
                    child: Icon(
                      Icons.verified_user_outlined,
                      size: 20,
                      color: dark ? c.accent : c.accentDeep,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '端到端加密 · 私有空间',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                            color: c.ink,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '默认关闭，仅由你本人手动发起',
                          style: TextStyle(fontSize: 12.5, color: c.ink3),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              _principleRow(
                c,
                Icons.enhanced_encryption_outlined,
                '手机端先加密再上传',
                '照片和视频按 1 MB 分块在手机上加密，服务器不存明文密钥也无法查看内容。',
              ),
              const SizedBox(height: 12),
              _principleRow(
                c,
                Icons.touch_app_outlined,
                '按相簿手动备份与恢复',
                '无后台定时上传、无云端删除接口，恢复时先校验完整性再写入「DCIM/翻篇恢复/」。',
              ),
              const SizedBox(height: 12),
              _principleRow(
                c,
                Icons.key_off_outlined,
                '退出即锁，本机不存恢复码',
                '公开安装包不包含任何账号或密钥，离开此页面后内存中的恢复码立即清除。',
              ),
            ],
          ),
        ),
        const SizedBox(height: 18),
        GlassCard(
          padding: const EdgeInsets.fromLTRB(18, 18, 18, 18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Text(
                    '个人恢复码',
                    style: TextStyle(
                      fontSize: 15.5,
                      fontWeight: FontWeight.w700,
                      color: c.ink,
                    ),
                  ),
                  const Spacer(),
                  GestureDetector(
                    onTap: _connecting ? null : _pasteCode,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 5,
                      ),
                      decoration: BoxDecoration(
                        color: c.paper2,
                        borderRadius: BorderRadius.circular(99),
                        border: Border.all(color: c.glassLine),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.content_paste_rounded,
                            size: 13.5,
                            color: c.ink2,
                          ),
                          const SizedBox(width: 4),
                          Text(
                            '粘贴',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: c.ink2,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _codeCtrl,
                enabled: !_connecting,
                obscureText: _obscureCode,
                autocorrect: false,
                enableSuggestions: false,
                textInputAction: TextInputAction.done,
                onChanged: (_) => setState(() {}),
                onSubmitted: (_) => _connect(),
                style: TextStyle(
                  fontSize: 14,
                  fontFamily: 'monospace',
                  letterSpacing: 0.3,
                  color: c.ink,
                ),
                decoration: InputDecoration(
                  hintText: '粘贴以 FP1- 开头的 47 位恢复码',
                  hintStyle: TextStyle(
                    fontSize: 13.5,
                    fontFamily: null,
                    color: c.ink3,
                  ),
                  filled: true,
                  fillColor: c.paper2,
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 14,
                  ),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: BorderSide(color: c.glassLine),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: BorderSide(color: c.glassLine),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: BorderSide(color: c.accentDeep, width: 1.4),
                  ),
                  suffixIcon: IconButton(
                    tooltip: _obscureCode ? '显示恢复码' : '隐藏恢复码',
                    icon: Icon(
                      _obscureCode
                          ? Icons.visibility_outlined
                          : Icons.visibility_off_outlined,
                      size: 19,
                      color: c.ink3,
                    ),
                    onPressed: () =>
                        setState(() => _obscureCode = !_obscureCode),
                  ),
                ),
              ),
              if (codeText.isNotEmpty) ...[
                const SizedBox(height: 8),
                Row(
                  children: [
                    Icon(
                      valid
                          ? Icons.check_circle_outline_rounded
                          : Icons.info_outline_rounded,
                      size: 14.5,
                      color: valid ? c.positive : c.ink3,
                    ),
                    const SizedBox(width: 5),
                    Expanded(
                      child: Text(
                        valid
                            ? '恢复码格式正确'
                            : '需要以 FP1- 开头共 47 位（当前 ${codeText.length} 位）',
                        style: TextStyle(
                          fontSize: 12,
                          color: valid ? c.positive : c.ink3,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
              Divider(height: 26, color: c.glassLine),
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '仅在 Wi-Fi 下传输',
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                            color: c.ink,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '默认开启，避免上传原件消耗移动流量',
                          style: TextStyle(fontSize: 12, color: c.ink3),
                        ),
                      ],
                    ),
                  ),
                  AppSwitch(
                    value: _wifiOnly,
                    onChanged: (v) => setState(() => _wifiOnly = v),
                  ),
                ],
              ),
              const SizedBox(height: 18),
              SizedBox(
                width: double.infinity,
                height: 48,
                child: Material(
                  color: _connecting ? c.accent.withValues(alpha: 0.65) : c.accent,
                  borderRadius: BorderRadius.circular(16),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    onTap: _connecting ? null : _connect,
                    child: Center(
                      child: _connecting
                          ? Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                SizedBox(
                                  width: 17,
                                  height: 17,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2.2,
                                    color: c.accentText,
                                  ),
                                ),
                                const SizedBox(width: 9),
                                Text(
                                  '正在验证并读取目录…',
                                  style: TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w800,
                                    color: c.accentText,
                                  ),
                                ),
                              ],
                            )
                          : Text(
                              '连接私有备份空间',
                              style: TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w800,
                                color: c.accentText,
                              ),
                            ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6),
          child: Text(
            '请妥善保管个人恢复码。恢复码丢失后，任何人都无法解密云端备份的原件。',
            style: TextStyle(fontSize: 12, height: 1.5, color: c.ink3),
          ),
        ),
      ],
    );
  }

  Widget _principleRow(
    AppColors c,
    IconData icon,
    String title,
    String desc,
  ) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 2),
          child: Icon(icon, size: 17, color: c.ink2),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w700,
                  color: c.ink,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                desc,
                style: TextStyle(fontSize: 12, height: 1.45, color: c.ink3),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildConnectedBody(AppColors c) {
    final summary = _summary!;
    return ListView(
      padding: const EdgeInsets.fromLTRB(AppSpace.pageH, 4, AppSpace.pageH, 24),
      children: [
        _buildQuotaCard(c, summary),
        if (_busy && _progress != null) ...[
          const SizedBox(height: 14),
          _buildProgressCard(c, _progress!),
        ],
        if (_lastReport != null && !_busy) ...[
          const SizedBox(height: 14),
          _buildReportBanner(c, _lastReport!),
        ],
        const SizedBox(height: 16),
        _buildModeSwitch(c, summary),
        const SizedBox(height: 14),
        if (_tab == _BackupTab.upload)
          _buildLocalAlbumsSection(c, summary)
        else
          _buildRemoteAlbumsSection(c, summary),
      ],
    );
  }

  Widget _buildQuotaCard(AppColors c, CloudBackupSummary summary) {
    final dark = context.isDark;
    final high = summary.ratio >= 0.9;
    final pct = (summary.ratio * 100).round();
    String fmtQuota(int bytes) => bytes >= 1000000000
        ? '${(bytes / 1e9).toStringAsFixed(1)} GB'
        : formatBytes(bytes);

    return GlassCard(
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                Icons.cloud_done_outlined,
                size: 18,
                color: dark ? c.accent : c.accentDeep,
              ),
              const SizedBox(width: 7),
              Flexible(
                child: Text(
                  '私有备份空间',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: c.ink,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: c.accent.withValues(alpha: dark ? 0.18 : 0.25),
                  borderRadius: BorderRadius.circular(99),
                ),
                child: Text(
                  '已加密解锁',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: dark ? c.accent : c.accentDeep,
                  ),
                ),
              ),
              const Spacer(),
              Text(
                '$pct%',
                style: AppText.num(
                  TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                    color: high ? c.danger : c.ink,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 11),
          LinearProgressIndicator(
            value: summary.ratio,
            minHeight: 7,
            color: high ? c.danger : c.accent,
            backgroundColor: c.paper2,
            borderRadius: BorderRadius.circular(8),
          ),
          const SizedBox(height: 9),
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            runSpacing: 4,
            spacing: 12,
            children: [
              Text(
                '已用 ${summary.used == 0 ? "0 MB" : formatBytes(summary.used)} / 共 ${fmtQuota(summary.quota)}',
                style: AppText.num(TextStyle(fontSize: 12, color: c.ink2)),
              ),
              Text(
                '${summary.albums.length} 个相簿 · ${summary.totalCount} 项原件',
                style: AppText.num(TextStyle(fontSize: 12, color: c.ink3)),
              ),
            ],
          ),
          Divider(height: 22, color: c.glassLine),
          Row(
            children: [
              Expanded(
                child: Text(
                  '仅在 Wi-Fi 下传输',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: _busy ? c.ink3 : c.ink,
                  ),
                ),
              ),
              IgnorePointer(
                ignoring: _busy,
                child: Opacity(
                  opacity: _busy ? 0.5 : 1,
                  child: AppSwitch(
                    value: _wifiOnly,
                    onChanged: (v) => setState(() => _wifiOnly = v),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildProgressCard(AppColors c, CloudBackupProgress progress) {
    final dark = context.isDark;
    final isUpload = _running == _RunMode.upload;
    return GlassCard(
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              SizedBox(
                width: 17,
                height: 17,
                child: CircularProgressIndicator(
                  strokeWidth: 2.2,
                  color: dark ? c.accent : c.accentDeep,
                ),
              ),
              const SizedBox(width: 9),
              Expanded(
                child: Text(
                  _cancelling
                      ? '正在安全停止…'
                      : isUpload
                      ? '正在加密上传原件'
                      : '正在解密恢复原件',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                    color: c.ink,
                  ),
                ),
              ),
              Material(
                color: c.danger.withValues(alpha: dark ? 0.16 : 0.10),
                borderRadius: BorderRadius.circular(99),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: _cancelling ? null : _cancelTask,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 5,
                    ),
                    child: Text(
                      '停止',
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                        color: c.danger,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          LinearProgressIndicator(
            value: progress.fraction,
            minHeight: 7,
            color: c.accent,
            backgroundColor: c.paper2,
            borderRadius: BorderRadius.circular(8),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Flexible(
                child: Text(
                  '第 ${progress.index} / ${progress.total} 项',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppText.num(
                    TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: c.ink2,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  '${formatBytes(progress.bytes)} / ${formatBytes(progress.size)}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.right,
                  style: AppText.num(TextStyle(fontSize: 12.5, color: c.ink3)),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            '请保持页面在前台，已传输完成的原件会安全保留',
            style: TextStyle(fontSize: 11.5, color: c.ink3),
          ),
        ],
      ),
    );
  }

  Widget _buildReportBanner(
    AppColors c,
    ({_RunMode mode, CloudBackupRunResult result}) report,
  ) {
    final dark = context.isDark;
    final r = report.result;
    final verb = report.mode == _RunMode.upload ? '备份' : '恢复';
    final warn = r.stoppedEarly && !r.cancelled;
    final tone = warn ? c.danger : c.positive;
    final title = r.cancelled
        ? '已停止$verb'
        : r.stoppedEarly
        ? '$verb未全部完成'
        : '$verb完成';
    final detail = [
      '本次$verb ${r.done} 项',
      if (r.skipped > 0) '跳过已存在 ${r.skipped} 项',
      if (r.remaining > 0) '剩余 ${r.remaining} 项',
    ].join(' · ');

    return GlassCard(
      padding: const EdgeInsets.fromLTRB(16, 13, 12, 13),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: Icon(
              warn
                  ? Icons.error_outline_rounded
                  : Icons.check_circle_outline_rounded,
              size: 19,
              color: tone,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: dark ? c.ink : tone,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  detail,
                  style: AppText.num(TextStyle(fontSize: 12.5, color: c.ink2)),
                ),
                if (r.stoppedEarly && r.reason.isNotEmpty && !r.cancelled) ...[
                  const SizedBox(height: 2),
                  Text(
                    CloudBackupException.describeError(r.reason),
                    style: TextStyle(fontSize: 12, color: c.ink3),
                  ),
                ],
              ],
            ),
          ),
          IconButton(
            tooltip: '关闭提示',
            visualDensity: VisualDensity.compact,
            icon: Icon(Icons.close_rounded, size: 17, color: c.ink3),
            onPressed: () => setState(() => _lastReport = null),
          ),
        ],
      ),
    );
  }

  Widget _buildModeSwitch(AppColors c, CloudBackupSummary summary) {
    return GlassCard(
      padding: const EdgeInsets.all(6),
      radius: 18,
      child: Row(
        children: [
          for (final (tab, label) in [
            (_BackupTab.upload, '备份到云端'),
            (
              _BackupTab.restore,
              summary.albums.isEmpty
                  ? '从云端恢复'
                  : '从云端恢复 (${summary.albums.length})',
            ),
          ])
            Expanded(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: _busy ? null : () => setState(() => _tab = tab),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 180),
                  curve: Curves.easeOutCubic,
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  decoration: BoxDecoration(
                    color: _tab == tab ? c.accent : Colors.transparent,
                    borderRadius: BorderRadius.circular(13),
                  ),
                  child: Center(
                    child: Text(
                      label,
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: _tab == tab
                            ? FontWeight.w800
                            : FontWeight.w600,
                        color: _tab == tab ? c.accentText : c.ink2,
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildLocalAlbumsSection(AppColors c, CloudBackupSummary summary) {
    final remoteCounts = <String, int>{
      for (final a in summary.albums) a.name: a.count,
    };
    final allSelected =
        _localAlbums.isNotEmpty &&
        _selectedLocalIds.length == _localAlbums.length;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(6, 2, 4, 8),
          child: Row(
            children: [
              Text(
                '选择本机相簿',
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w700,
                  color: c.ink3,
                ),
              ),
              const Spacer(),
              if (_localAlbums.isNotEmpty && !_busy)
                GestureDetector(
                  onTap: () => setState(() {
                    if (allSelected) {
                      _selectedLocalIds.clear();
                    } else {
                      _selectedLocalIds
                        ..clear()
                        ..addAll(_localAlbums.map((a) => a.id));
                    }
                  }),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 4,
                    ),
                    child: Text(
                      allSelected ? '清空选择' : '全选相簿',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: context.isDark ? c.accent : c.accentDeep,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
        if (_loadingLocalAlbums)
          GlassCard(
            padding: const EdgeInsets.symmetric(vertical: 34),
            child: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(
                    width: 22,
                    height: 22,
                    child: CircularProgressIndicator(
                      strokeWidth: 2.2,
                      color: c.accentDeep,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Text('正在读取手机相簿…', style: AppText.sub(c)),
                ],
              ),
            ),
          )
        else if (_localAlbumsError != null)
          GlassCard(
            padding: const EdgeInsets.fromLTRB(18, 22, 18, 22),
            child: Column(
              children: [
                Icon(Icons.photo_library_outlined, size: 28, color: c.ink3),
                const SizedBox(height: 8),
                Text(
                  _localAlbumsError!,
                  textAlign: TextAlign.center,
                  style: AppText.sub(c),
                ),
                const SizedBox(height: 12),
                Material(
                  color: c.accent,
                  borderRadius: BorderRadius.circular(12),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    onTap: () async {
                      await _perm.request();
                      await _loadLocalAlbums();
                    },
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 9,
                      ),
                      child: Text(
                        '授权并重新读取',
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w700,
                          color: c.accentText,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          )
        else if (_localAlbums.isEmpty)
          GlassCard(
            padding: const EdgeInsets.symmetric(vertical: 28, horizontal: 18),
            child: Center(
              child: Text('当前没有可备份的手机相簿', style: AppText.sub(c)),
            ),
          )
        else
          GlassCard(
            child: Material(
              type: MaterialType.transparency,
              child: Column(
                children: [
                  for (final (i, album) in _localAlbums.indexed) ...[
                    if (i > 0)
                      Divider(
                        height: 1,
                        indent: 74,
                        endIndent: 16,
                        color: c.glassLine,
                      ),
                    _buildLocalAlbumRow(
                      c,
                      album,
                      selected: _selectedLocalIds.contains(album.id),
                      remoteCount:
                          remoteCounts[album.name] ??
                          remoteCounts[album.displayName],
                    ),
                  ],
                ],
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildLocalAlbumRow(
    AppColors c,
    AlbumItem album, {
    required bool selected,
    int? remoteCount,
  }) {
    final dark = context.isDark;
    return InkWell(
      onTap: _busy
          ? null
          : () => setState(() {
              if (selected) {
                _selectedLocalIds.remove(album.id);
              } else {
                _selectedLocalIds.add(album.id);
              }
            }),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
        child: Row(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(11),
              child: SizedBox(
                width: 46,
                height: 46,
                child: album.cover != null
                    ? MediaThumb(
                        item: album.cover!,
                        size: 140,
                        showVideoBadge: false,
                      )
                    : Container(
                        color: c.paper2,
                        alignment: Alignment.center,
                        child: Icon(
                          Icons.photo_outlined,
                          size: 20,
                          color: c.ink3,
                        ),
                      ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    album.displayName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      color: c.ink,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        '${album.count} 项',
                        style: AppText.num(
                          TextStyle(fontSize: 12.5, color: c.ink3),
                        ),
                      ),
                      if (remoteCount != null && remoteCount > 0)
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 1.5,
                          ),
                          decoration: BoxDecoration(
                            color: c.accent.withValues(
                              alpha: dark ? 0.16 : 0.22,
                            ),
                            borderRadius: BorderRadius.circular(99),
                          ),
                          child: Text(
                            '云端已有 $remoteCount 项',
                            style: TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w700,
                              color: dark ? c.accent : c.accentDeep,
                            ),
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            _checkCircle(c, selected),
          ],
        ),
      ),
    );
  }

  Widget _buildRemoteAlbumsSection(AppColors c, CloudBackupSummary summary) {
    final allSelected =
        summary.albums.isNotEmpty &&
        _selectedRemoteNames.length == summary.albums.length;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(6, 2, 4, 8),
          child: Row(
            children: [
              Text(
                '选择云端相簿',
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w700,
                  color: c.ink3,
                ),
              ),
              const Spacer(),
              if (summary.albums.isNotEmpty && !_busy)
                GestureDetector(
                  onTap: () => setState(() {
                    if (allSelected) {
                      _selectedRemoteNames.clear();
                    } else {
                      _selectedRemoteNames
                        ..clear()
                        ..addAll(summary.albums.map((a) => a.name));
                    }
                  }),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 4,
                    ),
                    child: Text(
                      allSelected ? '清空选择' : '全选相簿',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: context.isDark ? c.accent : c.accentDeep,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
        if (summary.albums.isEmpty)
          GlassCard(
            padding: const EdgeInsets.symmetric(vertical: 34, horizontal: 20),
            child: Column(
              children: [
                Icon(Icons.cloud_queue_rounded, size: 32, color: c.ink3),
                const SizedBox(height: 10),
                Text(
                  '云端还没有备份记录',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: c.ink,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  '切换到「备份到云端」勾选需要保护的相簿即可开始',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 12.5, color: c.ink3),
                ),
              ],
            ),
          )
        else ...[
          GlassCard(
            child: Material(
              type: MaterialType.transparency,
              child: Column(
                children: [
                  for (final (i, album) in summary.albums.indexed) ...[
                    if (i > 0)
                      Divider(
                        height: 1,
                        indent: 66,
                        endIndent: 16,
                        color: c.glassLine,
                      ),
                    _buildRemoteAlbumRow(
                      c,
                      album,
                      selected: _selectedRemoteNames.contains(album.name),
                    ),
                  ],
                ],
              ),
            ),
          ),
          const SizedBox(height: 10),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6),
            child: Text(
              '恢复的原件会解密写入「DCIM/翻篇恢复/」目录，不覆盖原有相簿；已存在的相同文件会自动跳过。',
              style: TextStyle(fontSize: 12, height: 1.5, color: c.ink3),
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildRemoteAlbumRow(
    AppColors c,
    CloudBackupAlbum album, {
    required bool selected,
  }) {
    final dark = context.isDark;
    final localized = AlbumItem(
      id: album.name,
      name: album.name,
      count: album.count,
      cover: null,
      lastModified: null,
    ).displayName;

    return InkWell(
      onTap: _busy
          ? null
          : () => setState(() {
              if (selected) {
                _selectedRemoteNames.remove(album.name);
              } else {
                _selectedRemoteNames.add(album.name);
              }
            }),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
        child: Row(
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: dark ? c.raised : c.paper2,
                borderRadius: BorderRadius.circular(11),
              ),
              alignment: Alignment.center,
              child: Icon(
                Icons.folder_outlined,
                size: 20,
                color: dark ? c.accent : c.accentDeep,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    localized,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      color: c.ink,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '${album.count} 项 · ${formatBytes(album.bytes)}',
                    style: AppText.num(
                      TextStyle(fontSize: 12.5, color: c.ink3),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            _checkCircle(c, selected),
          ],
        ),
      ),
    );
  }

  Widget _checkCircle(AppColors c, bool selected) {
    final dark = context.isDark;
    return AnimatedContainer(
      duration: const Duration(milliseconds: 160),
      width: 24,
      height: 24,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: selected ? (dark ? c.accent : c.accentDeep) : Colors.transparent,
        border: Border.all(
          color: selected
              ? Colors.transparent
              : c.ink3.withValues(alpha: 0.45),
          width: 1.8,
        ),
      ),
      alignment: Alignment.center,
      child: selected
          ? Icon(
              Icons.check_rounded,
              size: 15,
              color: dark ? c.accentText : Colors.white,
            )
          : null,
    );
  }

  Widget _buildBottomActionBar(AppColors c) {
    final isUpload = _tab == _BackupTab.upload;
    final hasSelection = isUpload
        ? _selectedLocalIds.isNotEmpty
        : _selectedRemoteNames.isNotEmpty;

    String caption;
    if (isUpload) {
      final count = _localAlbums
          .where((a) => _selectedLocalIds.contains(a.id))
          .fold(0, (s, a) => s + a.count);
      caption = _selectedLocalIds.isEmpty
          ? '请选择要备份的相簿'
          : '已选 ${_selectedLocalIds.length} 个相簿 · 约 $count 项';
    } else {
      final picked = _summary!.albums
          .where((a) => _selectedRemoteNames.contains(a.name))
          .toList();
      final count = picked.fold(0, (s, a) => s + a.count);
      final bytes = picked.fold(0, (s, a) => s + a.bytes);
      caption = picked.isEmpty
          ? '请选择要恢复的云端相簿'
          : '已选 ${picked.length} 个 · $count 项 · ${formatBytes(bytes)}';
    }

    return Container(
      padding: const EdgeInsets.fromLTRB(AppSpace.pageH, 10, AppSpace.pageH, 14),
      decoration: BoxDecoration(
        color: c.paper.withValues(alpha: 0.94),
        border: Border(top: BorderSide(color: c.glassLine)),
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              caption,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppText.num(
                TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: hasSelection ? c.ink : c.ink3,
                ),
              ),
            ),
          ),
          const SizedBox(width: 12),
          Material(
            color: hasSelection ? c.accent : c.paper2,
            borderRadius: BorderRadius.circular(15),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: !hasSelection || _planning
                  ? null
                  : isUpload
                  ? _startUploadFlow
                  : _startRestoreFlow,
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 18,
                  vertical: 12,
                ),
                child: _planning
                    ? SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2.2,
                          color: c.accentText,
                        ),
                      )
                    : Text(
                        isUpload ? '核对并备份' : '开始恢复',
                        style: TextStyle(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w800,
                          color: hasSelection ? c.accentText : c.ink3,
                        ),
                      ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
