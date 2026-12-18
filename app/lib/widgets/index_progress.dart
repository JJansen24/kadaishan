import 'package:material_ui/material_ui.dart';

import '../core/theme/app_theme.dart';

class IndexProgress extends StatelessWidget {
  const IndexProgress({
    super.key,
    required this.icon,
    required this.progress,
    required this.label,
    required this.hint,
  });

  final IconData icon;
  final double progress;
  final String label;
  final String hint;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox.square(
              dimension: 116,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  Positioned.fill(
                    child: CircularProgressIndicator(
                      value: progress == 0 ? null : progress,
                      color: c.accentDeep,
                      backgroundColor: c.ink.withValues(alpha: 0.08),
                      strokeWidth: 6,
                      strokeCap: StrokeCap.round,
                    ),
                  ),
                  if (progress == 0)
                    Icon(icon, size: 36, color: c.accentDeep)
                  else
                    Text(
                      '${(progress * 100).floor()}%',
                      style: AppText.num(AppText.h1Small(c)),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 30),
            Text(
              label,
              style: AppText.num(
                TextStyle(
                  color: c.ink,
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            const SizedBox(height: 8),
            Text(hint, style: AppText.sub(c), textAlign: TextAlign.center),
          ],
        ),
      ),
    );
  }
}
