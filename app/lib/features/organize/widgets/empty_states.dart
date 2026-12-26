import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_theme.dart';
import '../../../data/services/media_permission_service.dart';
import '../../../widgets/app_ui.dart';
import '../../../widgets/glass.dart';

/// 首次启动与无权限时的透明权限清单页：
/// 先向用户逐项说明需要哪些权限及各自用途，再由用户主动触发系统授权，绝不突兀抢弹。
class PermissionStateView extends StatefulWidget {
  const PermissionStateView({
    super.key,
    required this.access,
    required this.onRequest,
    required this.onOpenSettings,
    required this.onSelectMore,
    this.onRefresh,
    this.permissions = const MediaPermissionService(),
  });

  final MediaAccess access;
  final void Function({required bool includeLocation}) onRequest;
  final VoidCallback onOpenSettings;
  final VoidCallback onSelectMore;
  final VoidCallback? onRefresh;
  final MediaPermissionService permissions;

  @override
  State<PermissionStateView> createState() => _PermissionStateViewState();
}

class _PermissionStateViewState extends State<PermissionStateView>
    with WidgetsBindingObserver {
  bool _includeLocation = true;
  bool _showManageMedia = false;
  bool _manageMediaGranted = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _checkManageMedia();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _checkManageMedia();
  }

  Future<void> _checkManageMedia() async {
    try {
      final supported = await widget.permissions.supportsManageMedia();
      if (!mounted) return;
      if (!supported) {
        if (_showManageMedia) setState(() => _showManageMedia = false);
        return;
      }
      final granted = await widget.permissions.canManageMedia();
      if (!mounted) return;
      setState(() {
        _showManageMedia = true;
        _manageMediaGranted = granted;
      });
    } catch (_) {
      // 测试环境或部分定制系统忽略
    }
  }

  Future<void> _openManageMedia() async {
    try {
      await widget.permissions.requestManageMedia();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('当前系统未提供媒体管理快捷入口')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final dark = context.isDark;
    final denied = widget.access == MediaAccess.denied;

    return LayoutBuilder(
      builder: (context, constraints) => SingleChildScrollView(
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpace.pageH,
          vertical: 24,
        ),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            minHeight: (constraints.maxHeight - 48).clamp(0, double.infinity),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                denied ? '请开启相册权限' : '开始前，需要你的授权',
                style: AppText.h1Small(c).copyWith(
                  fontSize: 26,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.4,
                ),
              ),
              const SizedBox(height: 10),
              Text(
                denied
                    ? '未获得相册读取权限，翻篇无法读取你的照片和视频。你可以前往系统设置开启。'
                    : '以下权限仅用于在你的手机本地整理照片和生成足迹，照片原件绝不会离开这台设备。',
                style: AppText.sub(c).copyWith(
                  fontSize: 14,
                  height: 1.55,
                  color: c.ink2,
                ),
              ),
              const SizedBox(height: 24),
              Container(
                decoration: BoxDecoration(
                  color: c.popover,
                  borderRadius: BorderRadius.circular(22),
                  border: Border.all(color: c.rim),
                  boxShadow: [
                    BoxShadow(
                      color: c.shadow.withValues(alpha: dark ? 0.35 : 0.10),
                      blurRadius: 22,
                      offset: const Offset(0, 8),
                    ),
                  ],
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _PermissionRow(
                      icon: Icons.photo_library_outlined,
                      title: '照片与视频',
                      subtitle: '读取本机相册，用于滑卡整理、相似查重与浏览相簿',
                      trailing: _TagPill(
                        label: '必需',
                        tone: dark ? c.accent : c.accentDeep,
                      ),
                    ),
                    Divider(
                      height: 1,
                      thickness: 0.7,
                      indent: 18,
                      endIndent: 18,
                      color: c.rim,
                    ),
                    _PermissionRow(
                      icon: Icons.place_outlined,
                      title: '照片拍摄地点',
                      subtitle: '仅读取照片自带的位置信息生成足迹地图，不开启实时定位',
                      trailing: AppSwitch(
                        value: _includeLocation,
                        onChanged: (v) => setState(() => _includeLocation = v),
                      ),
                    ),
                    if (_showManageMedia) ...[
                      Divider(
                        height: 1,
                        thickness: 0.7,
                        indent: 18,
                        endIndent: 18,
                        color: c.rim,
                      ),
                      _PermissionRow(
                        icon: Icons.delete_sweep_outlined,
                        title: '应用内快捷删除',
                        subtitle: '可选 · 待删箱彻底删除时免去系统反复确认弹窗',
                        trailing: _manageMediaGranted
                            ? _TagPill(
                                label: '已开启',
                                tone: dark ? c.accent : c.accentDeep,
                              )
                            : TextButton(
                                style: TextButton.styleFrom(
                                  foregroundColor: dark
                                      ? c.accent
                                      : c.accentDeep,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: 4,
                                  ),
                                  minimumSize: Size.zero,
                                  tapTargetSize:
                                      MaterialTapTargetSize.shrinkWrap,
                                ),
                                onPressed: _openManageMedia,
                                child: const Text(
                                  '去开启',
                                  style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 26),
              SizedBox(
                width: double.infinity,
                child: _PrimaryButton(
                  label: denied ? '去系统设置开启' : '同意并开启',
                  onTap: denied
                      ? widget.onOpenSettings
                      : () => widget.onRequest(
                          includeLocation: _includeLocation,
                        ),
                ),
              ),
              if (denied && widget.onRefresh != null) ...[
                const SizedBox(height: 10),
                Center(
                  child: TextButton(
                    onPressed: widget.onRefresh,
                    child: Text(
                      '已开启？重新检查',
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                        color: c.ink2,
                      ),
                    ),
                  ),
                ),
              ],
              if (widget.access == MediaAccess.limited) ...[
                const SizedBox(height: 12),
                SizedBox(
                  width: double.infinity,
                  child: GlassCard(
                    radius: 16,
                    padding: const EdgeInsets.symmetric(vertical: 15),
                    onTap: widget.onSelectMore,
                    child: Center(
                      child: Text(
                        '只授权了部分照片 · 点此选择更多',
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: c.ink2,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 20),
              Center(
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.lock_outline_rounded, size: 13, color: c.ink3),
                    const SizedBox(width: 6),
                    Text(
                      '本机离线处理 · 不上传相册 · 无广告',
                      style: TextStyle(
                        fontSize: 11.5,
                        color: c.ink3,
                        letterSpacing: 0.2,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PermissionRow extends StatelessWidget {
  const _PermissionRow({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.trailing,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final Widget trailing;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 15, 16, 15),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Icon(icon, size: 21, color: c.ink),
          const SizedBox(width: 13),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: c.ink,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  subtitle,
                  style: TextStyle(
                    fontSize: 12.5,
                    height: 1.4,
                    color: c.ink2,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          trailing,
        ],
      ),
    );
  }
}

class _TagPill extends StatelessWidget {
  const _TagPill({required this.label, required this.tone});

  final String label;
  final Color tone;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: tone.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(99),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 11.5,
          fontWeight: FontWeight.w700,
          color: tone,
        ),
      ),
    );
  }
}

/// 加载态 —— 骨架屏而非转圈
class LoadingStateView extends StatelessWidget {
  const LoadingStateView({super.key});

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: AppSpace.pageH),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SizedBox(height: 16),
          _Shimmer(
            width: 140,
            height: 38,
            color: c.ink.withValues(alpha: 0.07),
            radius: 10,
          ),
          const SizedBox(height: 12),
          _Shimmer(
            width: 200,
            height: 14,
            color: c.ink.withValues(alpha: 0.05),
            radius: 7,
          ),
          const SizedBox(height: 34),
          Expanded(
            child: _Shimmer(
              width: double.infinity,
              height: double.infinity,
              color: c.ink.withValues(alpha: 0.06),
              radius: AppRadius.card,
            ),
          ),
          const SizedBox(height: 20),
          Center(
            child: Text(
              '正在读取相册…',
              style: TextStyle(
                fontSize: 12.5,
                color: c.ink3,
                letterSpacing: 0.4,
              ),
            ),
          ),
          const SizedBox(height: 60),
        ],
      ),
    );
  }
}

class _Shimmer extends StatefulWidget {
  const _Shimmer({
    required this.width,
    required this.height,
    required this.color,
    required this.radius,
  });

  final double width;
  final double height;
  final Color color;
  final double radius;

  @override
  State<_Shimmer> createState() => _ShimmerState();
}

class _ShimmerState extends State<_Shimmer>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ac = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1200),
  )..repeat();

  @override
  void dispose() {
    _ac.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _ac,
      builder: (context, _) {
        final t = _ac.value;
        return Container(
          width: widget.width,
          height: widget.height,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(widget.radius),
            gradient: LinearGradient(
              begin: Alignment(-1 + t * 2, 0),
              end: Alignment(0 + t * 2, 0),
              colors: [
                widget.color,
                widget.color.withValues(alpha: widget.color.a * 0.4),
                widget.color,
              ],
            ),
          ),
        );
      },
    );
  }
}

/// 空态 —— 相册很干净
class EmptyStateView extends StatelessWidget {
  const EmptyStateView({super.key, required this.onRefresh});

  final VoidCallback onRefresh;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: AppSpace.pageH),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              width: 88,
              height: 88,
              decoration: BoxDecoration(
                color: c.accent.withValues(alpha: 0.10),
                shape: BoxShape.circle,
              ),
              child: Icon(
                Icons.done_all_rounded,
                size: 38,
                color: c.accentDeep,
              ),
            ),
            const SizedBox(height: 26),
            Text('当前范围已整理完', style: AppText.h1Small(c)),
            const SizedBox(height: 10),
            Text(
              '可以切换类型或调整拍摄时间',
              style: AppText.sub(c),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 30),
            GestureDetector(
              onTap: onRefresh,
              child: Text(
                '重新查看已整理项目',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: c.accentDeep,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 错误态
class ErrorStateView extends StatelessWidget {
  const ErrorStateView({
    super.key,
    required this.message,
    required this.onRetry,
  });

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: AppSpace.pageH),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.error_outline_rounded, size: 44, color: c.danger),
            const SizedBox(height: 20),
            Text('读取相册出错', style: AppText.h1Small(c)),
            const SizedBox(height: 12),
            Text(
              message,
              style: AppText.sub(c).copyWith(fontSize: 11.5),
              textAlign: TextAlign.center,
              maxLines: 4,
              overflow: TextOverflow.ellipsis,
            ),
            const SizedBox(height: 28),
            GestureDetector(
              onTap: onRetry,
              child: Text(
                '重试',
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                  color: c.accentDeep,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PrimaryButton extends StatelessWidget {
  const _PrimaryButton({required this.label, required this.onTap});
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final dark = context.isDark;
    return Material(
      color: dark ? c.accent : c.ink,
      borderRadius: BorderRadius.circular(16),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: SizedBox(
          height: 52,
          child: Center(
            child: Text(
              label,
              style: TextStyle(
                fontSize: 15.5,
                fontWeight: FontWeight.w700,
                color: dark ? c.accentText : c.paper,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
