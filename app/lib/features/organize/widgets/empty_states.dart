import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_theme.dart';
import '../../../data/services/media_permission_service.dart';
import '../../../widgets/glass.dart';

/// 权限说明页 —— 不要一上来就弹系统框，先说清楚为什么需要
class PermissionStateView extends StatelessWidget {
  const PermissionStateView({
    super.key,
    required this.access,
    required this.onRequest,
    required this.onOpenSettings,
    required this.onSelectMore,
  });

  final MediaAccess access;
  final VoidCallback onRequest;
  final VoidCallback onOpenSettings;
  final VoidCallback onSelectMore;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final denied = access == MediaAccess.denied;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: AppSpace.pageH),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Container(
            width: 92,
            height: 92,
            decoration: BoxDecoration(
              color: c.accent.withValues(alpha: 0.12),
              shape: BoxShape.circle,
            ),
            child: Icon(
              Icons.photo_library_outlined,
              size: 40,
              color: c.accentDeep,
            ),
          ),
          const SizedBox(height: 28),
          Text(
            denied ? '需要相册权限' : '允许访问相册',
            style: AppText.h1Small(c),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 12),
          Text(
            denied
                ? '翻篇需要读取你的相册才能帮你整理。\n照片不会离开这台设备。'
                : '翻篇只在本机读取照片和视频，\n不会上传任何内容。',
            style: AppText.sub(c).copyWith(height: 1.6),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 34),
          SizedBox(
            width: double.infinity,
            child: _PrimaryButton(
              label: denied ? '去设置开启' : '允许访问',
              onTap: denied ? onOpenSettings : onRequest,
            ),
          ),
          if (access == MediaAccess.limited) ...[
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: GlassCard(
                radius: 18,
                padding: const EdgeInsets.symmetric(vertical: 16),
                onTap: onSelectMore,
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
          const SizedBox(height: 26),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(Icons.lock_outline_rounded, size: 13, color: c.ink3),
              const SizedBox(width: 6),
              Text(
                '本地处理 · 不联网 · 无广告',
                style: TextStyle(
                  fontSize: 11.5,
                  color: c.ink3,
                  letterSpacing: 0.3,
                ),
              ),
            ],
          ),
        ],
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
    return GestureDetector(
      onTap: onTap,
      child: Container(
        height: 58,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(20),
          gradient: LinearGradient(
            begin: const Alignment(-0.4, -1),
            end: const Alignment(0.4, 1),
            colors: [const Color(0xFF78EBBE), c.accentDeep],
          ),
          boxShadow: [
            BoxShadow(
              color: c.accentDeep.withValues(alpha: 0.5),
              blurRadius: 30,
              offset: const Offset(0, 14),
            ),
          ],
        ),
        child: Center(
          child: Text(
            label,
            style: TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.w800,
              color: c.accentText,
            ),
          ),
        ),
      ),
    );
  }
}
