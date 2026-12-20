import 'package:material_ui/material_ui.dart';

/// 保留各 Tab 的状态，同时给切换加一层轻微的淡入上浮。
class TabSwitcher extends StatelessWidget {
  const TabSwitcher({
    super.key,
    required this.index,
    required this.children,
    this.duration = const Duration(milliseconds: 220),
  });

  final int index;
  final List<Widget> children;
  final Duration duration;

  @override
  Widget build(BuildContext context) {
    final active = index.clamp(0, children.length - 1);
    return Stack(
      fit: StackFit.expand,
      children: [
        // 当前页永远放在最上层，切页时新页直接盖住旧页。
        for (var i = 0; i < children.length; i++)
          if (i != active)
            _TabPage(
              key: ValueKey(i),
              active: false,
              duration: duration,
              child: children[i],
            ),
        _TabPage(
          key: ValueKey(active),
          active: true,
          duration: duration,
          child: children[active],
        ),
      ],
    );
  }
}

class _TabPage extends StatefulWidget {
  const _TabPage({
    super.key,
    required this.active,
    required this.duration,
    required this.child,
  });

  final bool active;
  final Duration duration;
  final Widget child;

  @override
  State<_TabPage> createState() => _TabPageState();
}

class _TabPageState extends State<_TabPage>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final CurvedAnimation _curve;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: widget.duration,
      value: 0,
    );
    _curve = CurvedAnimation(parent: _controller, curve: Curves.easeOutCubic);
    if (widget.active) _controller.forward();
  }

  @override
  void didUpdateWidget(_TabPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.active == oldWidget.active) return;
    if (widget.active) {
      _controller.forward();
    } else {
      _controller.reverse();
    }
  }

  @override
  void dispose() {
    _curve.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      ignoring: !widget.active,
      child: Opacity(
        // 旧页立即隐藏，避免切换时透出上一页的内容；过渡只做新页上浮。
        opacity: widget.active ? 1 : 0,
        child: AnimatedBuilder(
          animation: _curve,
          child: widget.child,
          builder: (context, child) {
            final t = _curve.value;
            return FractionalTranslation(
              translation: Offset(0, .015 * (1 - t)),
              child: child,
            );
          },
        ),
      ),
    );
  }
}
