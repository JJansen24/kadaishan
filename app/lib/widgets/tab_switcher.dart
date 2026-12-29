import 'package:material_ui/material_ui.dart';

/// 同级目的地之间使用短暂的淡出、淡入。仅新页面轻微放大，不改变滚动方向。
class TabSwitcher extends StatefulWidget {
  const TabSwitcher({
    super.key,
    required this.index,
    required this.children,
    this.duration = const Duration(milliseconds: 315),
  }) : assert(index >= 0 && index < children.length);

  final int index;
  final List<Widget> children;
  final Duration duration;

  @override
  State<TabSwitcher> createState() => _TabSwitcherState();
}

class _TabSwitcherState extends State<TabSwitcher>
    with SingleTickerProviderStateMixin {
  late final _clock = AnimationController(vsync: this, value: 1);
  int? _outgoing;
  double _startOpacity = 1;
  double _startScale = 1;
  bool _reduceMotion = false;

  double get _incoming => const Interval(
    .08,
    .92,
    curve: Cubic(.28, .07, .32, 1),
  ).transform(_clock.value);
  double get _leaving =>
      _startOpacity *
      (1 -
          const Interval(
            0,
            .54,
            curve: Curves.easeInOut,
          ).transform(_clock.value));
  double get _scale => 1 - .024 * (1 - _incoming);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduceMotion = MediaQuery.disableAnimationsOf(context);
    if (_reduceMotion) _clock.value = 1;
  }

  @override
  void didUpdateWidget(TabSwitcher oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.index == widget.index) return;
    if (_reduceMotion || widget.duration == Duration.zero) {
      _clock.value = 1;
      return;
    }
    // 连点时保留此刻最清晰的页面，避免把还未露出的中间页突然绘制出来。
    if (_incoming >= _leaving || _outgoing == null) {
      _outgoing = oldWidget.index;
      _startOpacity = _incoming;
      _startScale = _scale;
    } else {
      _startOpacity = _leaving;
    }
    if (_outgoing == widget.index) {
      _clock.value = 1;
      return;
    }
    _clock.duration = widget.duration;
    _clock.forward(from: 0);
  }

  @override
  void dispose() {
    _clock.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [for (var i = 0; i < widget.children.length; i++) _page(i)],
    );
  }

  Widget _page(int i) {
    final active = widget.index == i;
    return TickerMode(
      enabled: active,
      child: HeroMode(
        enabled: active,
        child: ExcludeFocus(
          excluding: !active,
          child: AnimatedBuilder(
            animation: active || i == _outgoing
                ? _clock
                : kAlwaysDismissedAnimation,
            child: RepaintBoundary(child: widget.children[i]),
            builder: (context, child) {
              final opacity = active
                  ? _incoming
                  : i == _outgoing
                  ? _leaving
                  : 0.0;
              return Offstage(
                offstage: opacity == 0,
                child: ExcludeSemantics(
                  excluding: !active,
                  child: IgnorePointer(
                    ignoring: !active || opacity < .35,
                    child: Opacity(
                      opacity: opacity,
                      child: Transform.scale(
                        scale: active ? _scale : _startScale,
                        child: child,
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}
