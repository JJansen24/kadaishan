import 'dart:async';

import 'dart:math' as math;

import 'package:flutter/gestures.dart' show VelocityTracker, kTouchSlop;
import 'package:flutter/services.dart';

import '../../../core/app_haptics.dart';
import '../../../data/repositories/media_repository.dart';
import '../../viewer/preview_actions.dart';
import 'album_tray.dart';
import '../../../core/user_preferences.dart';
import '../../../data/services/album_order.dart';

import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_motion.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_theme.dart';
import '../../../data/models/media_item.dart';
import '../../../core/device_profile.dart';
import '../../../widgets/app_toast.dart';
import '../../../widgets/media_thumb.dart';
import '../../viewer/motion_badge.dart';

enum SwipeDecision { delete, keep, favorite }

double _swipeLimit(Size size) => (size.shortestSide * .19).clamp(56.0, 108.0);

/// 参考 photoo SwipeIntentResolver。回拉优先，快速甩动也需要最小行程。
SwipeDecision? resolveSwipe(
  Offset travel,
  Offset velocity,
  Size size, {
  bool rightFavorite = false,
}) {
  if (travel.dy > travel.dx.abs()) return null;
  final threshold = _swipeLimit(size);
  bool passes(double distance, double speed, double limit) =>
      speed >= -150 && (distance > limit || (distance > 28 && speed > 450));
  final horizontal = passes(
    travel.dx.abs(),
    velocity.dx * travel.dx.sign,
    threshold,
  );
  final up = passes(-travel.dy, -velocity.dy, threshold * .88);
  if (up && (!horizontal || -travel.dy > travel.dx.abs())) {
    return rightFavorite ? SwipeDecision.keep : SwipeDecision.favorite;
  }
  if (!horizontal) return null;
  if (travel.dx < 0) return SwipeDecision.delete;
  return rightFavorite ? SwipeDecision.favorite : SwipeDecision.keep;
}

class SwipeCardStack extends StatefulWidget {
  const SwipeCardStack({
    super.key,
    required this.onDecision,
    this.onReveal,
    this.trashCenter,
    this.current,
    this.next1,
    this.next2,
    this.onTapCard,
    this.rightFavorite = false,
    this.index = 0,
    this.total = 1,
  });
  final FutureOr<void> Function(SwipeDecision) onDecision;
  final MediaItem? current;
  final MediaItem? next1;
  final MediaItem? next2;
  final VoidCallback? onTapCard;
  final ValueChanged<double>? onReveal;
  final Offset? Function()? trashCenter;
  final bool rightFavorite;
  final int index, total;

  @override
  State<SwipeCardStack> createState() => SwipeCardStackState();
}

class SwipeCardStackState extends State<SwipeCardStack>
    with TickerProviderStateMixin {
  late final _undo = AnimationController(
    vsync: this,
    value: 1,
    duration: AppMotion.menu,
  );
  final _drag = ValueNotifier(Offset.zero);
  late final AnimationController _ctrl = AnimationController(vsync: this)
    ..addListener(_tick);
  Offset _from = Offset.zero, _to = Offset.zero;
  bool _choosing = false, _copying = false, _tray = false, _consumed = false;
  bool _submitting = false;
  double _exitSlope = 0;
  Offset? _start;
  Offset _pickup = Offset.zero;
  VelocityTracker? _velocity;
  int? _pointer, _target;
  Offset? _landing;
  // 只保留各张卡松手时的几何信息，不持有缩略图或播放资源。
  final _flights = <String, ({Offset start, Offset end, Offset? bin})>{};
  Offset? _bin;
  ({Offset start, Offset end, Offset? bin})? _returning;

  double get _binProgress =>
      _bin == null ? 0 : AppMotion.travel.transform(_ctrl.value);

  late final _motion = Listenable.merge([_drag, _ctrl, _undo]);
  Future<List<AlbumItem>>? _pending;
  List<AlbumItem> _albums = [];
  bool get busy =>
      _submitting || _ctrl.isAnimating || _choosing || _copying || _tray;

  int _albumRevision = -1;
  Future<List<AlbumItem>> _loadAlbums() {
    if (_albumRevision != AlbumOrder.revision) {
      _albumRevision = AlbumOrder.revision;
      _pending = null;
      _albums = [];
    }
    return _pending ??= MediaRepository()
        .loadAlbums()
        .then((rows) async {
          final order = await AlbumOrder.load();
          final items = order.ordered(await order.merge(rows), tray: true);
          _albumRevision = AlbumOrder.revision;
          if (mounted) {
            setState(() => _albums = items);
            if (_tray && _pointer != null && !_viewport.isEmpty) {
              _target = _hit(_start! + _drag.value, _viewport);
            }
          }
          return items;
        })
        .catchError((Object _) {
          _pending = null;
          return <AlbumItem>[];
        });
  }

  double _height(Size size) => (size.width * .22).clamp(76.0, 98.0);
  // 从按下点到相簿上沿的可用行程决定缩放速度，回拉沿原路径复原。
  double _progress(Offset delta, Size size) {
    if (!_tray) return 0;
    final travel = (size.height - _height(size) - _start!.dy).clamp(
      72.0,
      math.max(72.0, size.height * .4),
    );
    final t = ((delta.dy - 12) / (travel - 12)).clamp(0.0, 1.0);
    // 靠近相簿时允许沿相簿栏横移；离开后按当前方向逐渐恢复卡片。
    final edge = _start!.dy + delta.dy - (size.height - _height(size) - 44);
    final vertical = ((delta.dy - delta.dx.abs() * .8) / (travel * .22)).clamp(
      0.0,
      1.0,
    );
    final nearTray =
        (edge / 32).clamp(0.0, 1.0) * ((delta.dy - 24) / 32).clamp(0.0, 1.0);
    return t * t * (3 - 2 * t) * math.max(vertical, nearTray);
  }

  int get _slots => _albums.length.clamp(0, 4) + 1;

  int? _hit(Offset point, Size size) {
    if (_progress(point - _start!, size) < .75 ||
        point.dy < size.height - _height(size) - 12 ||
        point.dy > size.height + 16 ||
        point.dx < 0 ||
        point.dx >= size.width) {
      return null;
    }
    return (point.dx / size.width * _slots).floor();
  }

  Size _viewport = Size.zero;
  void _reveal(Size size) {
    final d = _drag.value;
    if (_bin != null) {
      widget.onReveal?.call(_lerpReveal(size));
      return;
    }
    widget.onReveal?.call(
      _tray || size.isEmpty
          ? 0.0
          : math
                .max(d.dx.abs() / size.width, -d.dy / size.height)
                .clamp(0.0, 1.0),
    );
  }

  double _lerpReveal(Size size) {
    final initial = (_from.dx.abs() / size.width).clamp(0.0, 1.0);
    return initial + (1 - initial) * _binProgress;
  }

  void _move(Offset point, Size size) {
    if (_start == null || _copying || _ctrl.isAnimating) return;
    final delta = point - _start!;
    // 小幅移动先跟手，不改变轻点和实况长按的判定距离。
    if (!_consumed && (delta - _pickup).distance <= kTouchSlop) {
      _drag.value = Offset(delta.dx, _pickup.dy);
      return;
    }
    _consumed = true;
    if (_tray &&
        (_progress(delta, size) == 0 ||
            (delta.dy < 48 && delta.dx.abs() > delta.dy * 1.25))) {
      setState(() {
        _tray = false;
        _target = null;
      });
    } else if (!_tray &&
        delta.dy > kTouchSlop &&
        delta.dy > delta.dx.abs() * 1.15) {
      _loadAlbums();
      setState(() => _tray = true);
    }
    _drag.value = delta;
    _reveal(size);
    if (!_tray) return;
    final target = _hit(point, size);
    if (target != _target) {
      _target = target;
      if (target != null) {
        AppHaptics.select(context);
      }
    }
  }

  void _clear() {
    _pickup = Offset.zero;
    _velocity = null;
    _pointer = null;
    _start = null;
    _tray = false;
    _target = null;
    _landing = null;
    _bin = null;
    _returning = null;
    _drag.value = Offset.zero;
  }

  Future<void> _release(Size size, Offset? point) async {
    // 整理和归档共用同一串指针事件，切换方向时不丢失位移或重复提交。
    if (point != null && _consumed) _move(point, size);
    _pointer = null;
    final speed = _velocity?.getVelocity().pixelsPerSecond ?? Offset.zero;
    _velocity = null;
    if (!_tray) {
      _start = null;
      if (!_consumed) {
        if (_pickup != Offset.zero) {
          await trigger(null);
          return;
        }
        _drag.value = Offset.zero;
        return;
      }
      await trigger(
        point == null
            ? null
            : resolveSwipe(
                _drag.value,
                speed,
                size,
                rightFavorite: widget.rightFavorite,
              ),
        velocity: speed,
      );
      return;
    }
    // 悬停只高亮，抬指时重新判定落点。
    final target = point == null ? null : _hit(point, size);
    final current = widget.current;
    final showAll = target == _slots - 1;
    final selected = target == null || showAll ? null : _albums[target];
    _target = target;
    _from = _drag.value;
    _to = Offset.zero;
    if (target != null) {
      _landing = Offset(
        (target + .5) * size.width / _slots,
        size.height - _height(size) * .42,
      );
    }
    _ctrl.duration = target == null ? AppMotion.settle : AppMotion.menu;
    try {
      await _ctrl.forward(from: 0).orCancel;
    } on TickerCanceled {
      return;
    }
    if (!mounted) return;
    if (current == null || current != widget.current || target == null) {
      setState(_clear);
      return;
    }
    if (showAll) {
      setState(() {
        _clear();
        _choosing = true;
      });
    }
    try {
      final album = showAll
          ? await chooseAlbum(context, _loadAlbums())
          : selected;
      if (album == null || !mounted || current != widget.current) return;
      setState(() => _copying = true);
      final added = await const MethodChannel('cn.fanpian/archive')
          .invokeMethod<bool>('copy', {'id': current.id, 'album': album.id});
      if (!mounted) return;
      if (added == true) {
        _pending = null;
        _albums = [];
      }
      showAppToast(
        context,
        added == true ? '已复制到「${album.displayName}」' : '已在该相簿中',
        tone: added == true ? AppToastTone.success : AppToastTone.info,
        duration: const Duration(milliseconds: 1400),
      );
      if (added == true && current == widget.current) {
        AppHaptics.confirm(context);
        widget.onDecision(SwipeDecision.keep);
      }
    } catch (_) {
      if (mounted) {
        showAppToast(context, '此文件夹无法写入，请换个相簿。原件已保留', tone: AppToastTone.error);
      }
    } finally {
      if (mounted) {
        setState(() {
          _choosing = false;
          _copying = false;
          _clear();
        });
      }
    }
  }

  void _tick() {
    if (_landing != null) return;
    if (_bin != null) {
      _reveal(_viewport);
      return;
    }
    final t = _ctrl.value;
    // 飞出时沿用松手速度，末端速度归零。斜率限制在单调区间内，不越界回摆。
    final progress = _to != Offset.zero && _exitSlope > 0
        ? t * t * (3 - 2 * t) + _exitSlope * t * (1 - t) * (1 - t)
        : AppMotion.arrive.transform(t);
    _drag.value = Offset.lerp(_from, _to, progress)!;
    if (mounted) _reveal(_viewport);
  }

  @override
  void didUpdateWidget(SwipeCardStack oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.current != oldWidget.current) {
      cancelMotion();
      // 撤销单张时，原来那张正是新卡下面的图。直接复用，不另建播放器。
      if (widget.index < oldWidget.index &&
          widget.next1 != null &&
          widget.next1?.id == oldWidget.current?.id &&
          !MediaQuery.disableAnimationsOf(context)) {
        _returning = _flights.remove(widget.current?.id);
        _undo.forward(from: 0);
      }
    }
  }

  void cancelMotion() {
    if (!_undo.isCompleted) _undo.value = 1;
    _ctrl.stop();
    _submitting = false;
    _clear();
  }

  @override
  void dispose() {
    _undo.dispose();
    _ctrl.dispose();
    _drag.dispose();
    super.dispose();
  }

  Future<void> trigger(
    SwipeDecision? decision, {
    Offset velocity = Offset.zero,
  }) async {
    final current = widget.current;
    if (busy || current == null) return;
    if (decision == null && _drag.value == Offset.zero) return;
    _from = _drag.value;
    _exitSlope = 0;
    _bin = null;
    if (decision == null) {
      _to = Offset.zero;
      _ctrl.duration = AppMotion.settle;
    } else {
      // 松手达标即反馈。落盘仍然等飞出完成，回弹和取消不振动。
      AppHaptics.confirm(context);
      final horizontal =
          decision == SwipeDecision.delete ||
          (decision == SwipeDecision.favorite) == widget.rightFavorite;
      final size = context.size!;
      final sign = decision == SwipeDecision.delete ? -1.0 : 1.0;
      // 飞出时避开旋转后最远的角，向上和横向都从松手速度接续。
      if (horizontal) {
        final end = math.max(
          (context.sw + size.width) / 2 + size.height * .115 + 4,
          _from.dx.abs() + 1,
        );
        _to = Offset(sign * end, _from.dy);
      } else {
        _to = Offset(_from.dx, math.min(-context.sh, _from.dy - 1));
      }
      final remaining = (_to - _from).distance;
      final speed = math.max(
        0.0,
        horizontal ? sign * velocity.dx : -velocity.dy,
      );
      final extent = horizontal ? size.width : size.height;
      final ms = (1000 * remaining / math.max(extent * 4.1, speed * .72)).clamp(
        95.0,
        225.0,
      );
      _exitSlope = (speed * ms / (1000 * remaining)).clamp(.65, 2.5);
      _ctrl.duration = Duration(milliseconds: ms.round());
      // 只有松手确认后才收向待删箱。已经快划出屏幕时保持原滑行方向。
      if (decision == SwipeDecision.delete &&
          _from.dx.abs() < size.width * .8 &&
          !MediaQuery.disableAnimationsOf(context)) {
        final target = widget.trashCenter?.call();
        final box = context.findRenderObject();
        if (target != null && box is RenderBox) {
          _bin = box.globalToLocal(target);
          _ctrl.duration = Duration(
            milliseconds: (265 - speed * .035).clamp(185, 265).round(),
          );
        }
      }
    }
    try {
      await _ctrl.forward(from: 0).orCancel;
    } on TickerCanceled {
      return;
    }
    if (!mounted || current != widget.current || decision == null) return;
    // 异步保存期间保持后一张在前景，直到父组件换卡，避免旧图回闪。
    _flights[current.id] = (start: _from, end: _to, bin: _bin);
    if (_flights.length > 40) _flights.remove(_flights.keys.first);
    _submitting = true;
    try {
      await widget.onDecision(decision);
    } finally {
      if (mounted && current == widget.current) {
        _submitting = false;
        _bin = null;
        _drag.value = Offset.zero;
        widget.onReveal?.call(0);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final front = widget.current;
    if (front == null) return const SizedBox.shrink();
    final reduced = MediaQuery.disableAnimationsOf(context);
    final showHints = Preference.swipeHints.enabled(context);
    final fit = Preference.fullCard.enabled(context)
        ? BoxFit.contain
        : BoxFit.cover;
    return LayoutBuilder(
      builder: (context, box) {
        final size = box.biggest;
        _viewport = size;
        Size frame(MediaItem item) {
          if (fit == BoxFit.cover) return size;
          final ratio = item.orientatedAspectRatio.clamp(.25, 4.0);
          final width = math.min(size.width, size.height * ratio);
          return Size(width, width / ratio);
        }

        final bounds = frame(front);
        final width = bounds.width, height = bounds.height;
        final next = widget.next1;
        // 只挂一张静态底图。跟前景共用缩略图缓存，不挂 Hero、播放器或手势。
        final back = next == null
            ? null
            : ExcludeSemantics(
                child: IgnorePointer(
                  child: RepaintBoundary(
                    child: SizedBox.fromSize(
                      size: frame(next),
                      child: MediaThumb(
                        item: next,
                        size: DeviceProfile.cardThumb(context.sw),
                        fit: fit,
                        showVideoBadge: false,
                        darkPlaceholder: true,
                      ),
                    ),
                  ),
                ),
              );
        return Listener(
          behavior: HitTestBehavior.opaque,
          onPointerDown: (e) {
            // 回弹期间可立即开始下一次操作，已经松手提交的动画不能中断。
            var pickup = Offset.zero;
            if (_ctrl.isAnimating && _to == Offset.zero && _landing == null) {
              if (_tray) {
                setState(cancelMotion);
              } else {
                // 截住回弹时从屏幕上的当前位置继续拖。轻触不能提交上次的位移。
                pickup = _drag.value;
                _ctrl.stop();
              }
            }
            if (!busy && _pointer == null) {
              _velocity = VelocityTracker.withKind(e.kind)
                ..addPosition(e.timeStamp, e.localPosition);
              _pointer = e.pointer;
              _pickup = pickup;
              _start = e.localPosition - pickup;
              _consumed = false;
            }
          },
          onPointerMove: (e) {
            if (e.pointer != _pointer) return;
            _velocity?.addPosition(e.timeStamp, e.localPosition);
            _move(e.localPosition, size);
          },
          onPointerUp: (e) {
            if (e.pointer != _pointer) return;
            _velocity?.addPosition(e.timeStamp, e.localPosition);
            _release(size, e.localPosition);
          },
          onPointerCancel: (e) {
            if (e.pointer == _pointer) _release(size, null);
          },
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () {
              if (!busy && !_consumed && _pickup == Offset.zero) {
                widget.onTapCard?.call();
              }
            },
            child: ListenableBuilder(
              listenable: _motion,
              child: RepaintBoundary(
                child: TickerMode(
                  enabled: !_tray && !_choosing,
                  child: SizedBox(
                    width: width,
                    height: height,
                    child: _Photo(
                      item: front,
                      fit: fit,
                      drag: _drag,
                      trayProgress: (offset) => _progress(offset, size),
                    ),
                  ),
                ),
              ),
              builder: (_, photo) {
                final entering = AppMotion.arrive.transform(_undo.value);
                final route = _returning;
                final returning = route != null && !_undo.isCompleted;
                final bin = _bin ?? (returning ? route.bin : null);
                final fold = bin == null
                    ? 0.0
                    : returning
                    ? 1 -
                          AppMotion.travel.transform(
                            (_undo.value / .78).clamp(0.0, 1.0),
                          )
                    : _binProgress;
                // 先逆向重走松手后的路径，再把当时的拖动距离收回到中心。
                final reverse = returning
                    ? Offset.lerp(
                            route.bin == null ? route.end : route.start,
                            route.start,
                            (_undo.value / .52).clamp(0.0, 1.0),
                          )! *
                          (1 -
                              const Interval(
                                .38,
                                1,
                                curve: Curves.easeOutCubic,
                              ).transform(_undo.value))
                    : Offset.zero;
                final offset = _drag.value + reverse;
                // 底图的明暗跟随手指，斜向转为上滑时也不闪回空白。
                final dx = offset.dx.abs();
                final side = _tray || dx == 0
                    ? 0.0
                    : ((dx - offset.dy.abs()) / (dx * .45)).clamp(0.0, 1.0);
                final slide = _tray
                    ? 0.0
                    : math
                          .max(
                            dx / size.width * (offset.dy > 0 ? side : 1),
                            -offset.dy / size.height,
                          )
                          .clamp(0.0, 1.0);
                final travel = slide + (1 - slide) * fold;
                // 圆心在卡片下方。横向位移保持 1:1，纵坐标和倾角来自同一圆弧。
                // 大幅甩出时沿切线延伸，避免照片末端转得过陡。
                final radius = size.width * 2.45;
                final arcX = math.min(dx, radius * .23);
                final angle = reduced ? 0.0 : math.asin(arcX / radius);
                final drop =
                    side *
                    (radius * (1 - math.cos(angle)) +
                        (dx - arcX) * math.tan(angle));
                final tilt = reduced
                    ? 0.0
                    : offset.dx.sign *
                          (side * angle +
                              (1 - side) *
                                  math.min(.13 * dx / size.width, .18));
                final tint = showHints && !returning
                    ? side * (dx / (size.width * .28)).clamp(0.0, 1.0)
                    : 0.0;
                final trayHeight = _height(size);
                final progress = _progress(offset, size);
                final small = math
                    .min(110 / width, 142 / height)
                    .clamp(.12, .55);
                final finger = (_start ?? Offset.zero) + offset;
                final inset = math.min(size.width / 2, width * small / 2);
                final thumbCenter = Offset(
                  finger.dx.clamp(inset, size.width - inset),
                  size.height - trayHeight - height * small / 2 - 42,
                );
                final origin = size.center(Offset.zero);
                final center = Offset.lerp(
                  origin +
                      Offset(
                        offset.dx,
                        offset.dy * (1 - progress) * (1 - .78 * side) + drop,
                      ),
                  thumbCenter,
                  progress,
                )!;
                final landing = _landing == null
                    ? 0.0
                    : Curves.easeInOutCubic.transform(_ctrl.value);
                final position = bin == null
                    ? Offset.lerp(center, _landing ?? center, landing)!
                    : Offset.lerp(center, bin, fold)! +
                          Offset(-size.width * .38, -size.height * .28) *
                              (fold * (1 - fold));
                final scale =
                    (1 - (1 - small) * progress) *
                    (1 - .85 * landing) *
                    (1 - .96 * Curves.easeOut.transform(fold));
                final reveal =
                    Curves.easeOut.transform(progress) *
                    (_landing == null
                        ? 1.0
                        : 1 - const Interval(.76, 1).transform(_ctrl.value));
                return Stack(
                  alignment: Alignment.center,
                  clipBehavior: Clip.none,
                  children: [
                    if (back != null)
                      Positioned.fill(
                        child: Center(
                          child: Transform.scale(
                            scale: reduced
                                ? 1
                                : .94 + .06 * math.max(travel, 1 - entering),
                            child: Opacity(
                              key: const ValueKey('nextCard'),
                              opacity: math.max(
                                travel,
                                1 - entering * entering,
                              ),
                              child: ClipRRect(
                                clipper: _CardWindow(
                                  bounds,
                                  reduced ? 1 : math.max(travel, 1 - entering),
                                ),
                                child: back,
                              ),
                            ),
                          ),
                        ),
                      ),
                    // 有底图时不在照片上叠圆环；上滑、最后一张和高对比度仍保留图形提示。
                    if (showHints &&
                        !_tray &&
                        !returning &&
                        bin == null &&
                        offset != Offset.zero &&
                        (back == null ||
                            -offset.dy > dx ||
                            MediaQuery.highContrastOf(context)))
                      Positioned.fill(
                        key: const ValueKey('swipeHint'),
                        child: IgnorePointer(
                          child: _SwipeHint(
                            offset: offset,
                            size: size,
                            photoHeight: height,
                            rightFavorite: widget.rightFavorite,
                            exit: _ctrl.isAnimating && _to != Offset.zero
                                ? _ctrl.value
                                : 0,
                          ),
                        ),
                      ),
                    if (_tray)
                      Positioned(
                        left: 0,
                        right: 0,
                        bottom: 0,
                        child: Transform.translate(
                          offset: Offset(0, (1 - reveal) * trayHeight * .7),
                          child: Opacity(
                            opacity: reveal,
                            child: AlbumTray(
                              landing: landing,
                              albums: _albums,
                              active: _target,
                              height: trayHeight,
                            ),
                          ),
                        ),
                      ),
                    Positioned.fill(
                      child: Center(
                        child: Transform.translate(
                          offset: position - origin,
                          child: Transform.rotate(
                            angle: (1 - progress) * (1 - fold) * tilt,
                            child: Transform.scale(
                              scale:
                                  scale *
                                  (returning ? 1 : .955 + .045 * entering),
                              child: Opacity(
                                opacity:
                                    (returning ? 1.0 : entering) *
                                    (1 -
                                        const Interval(
                                          .84,
                                          1,
                                        ).transform(fold)) *
                                    (1 - landing * landing).clamp(0.0, 1.0),
                                child: SizedBox.fromSize(
                                  size: bounds,
                                  child: Stack(
                                    fit: StackFit.expand,
                                    children: [
                                      photo!,
                                      if (tint > 0)
                                        _SwipeLight(
                                          left: offset.dx < 0,
                                          rightFavorite: widget.rightFavorite,
                                          strength: tint * (1 - fold),
                                          travel: travel,
                                        ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    if (_copying) const CircularProgressIndicator(),
                  ],
                );
              },
            ),
          ),
        );
      },
    );
  }
}

/// 用遮罩逐渐展开下一张超出前图的部分，不在逐帧布局中改变原图比例。
class _CardWindow extends CustomClipper<RRect> {
  const _CardWindow(this.previous, this.progress);
  final Size previous;
  final double progress;

  @override
  RRect getClip(Size size) {
    final edge = .42 * (1 - progress) * (1 - progress);
    final insetX = math.max(0.0, size.width - previous.width) * edge;
    final insetY = math.max(0.0, size.height - previous.height) * edge;
    return RRect.fromRectAndRadius(
      Rect.fromLTRB(insetX, insetY, size.width - insetX, size.height - insetY),
      const Radius.circular(AppRadius.card),
    );
  }

  @override
  bool shouldReclip(_CardWindow old) =>
      previous != old.previous || progress != old.progress;
}

/// 光从滑动方向的边缘透入，叠层和前景一起移动，另一侧仍能看清照片。
class _SwipeLight extends StatelessWidget {
  const _SwipeLight({
    required this.left,
    required this.rightFavorite,
    required this.strength,
    required this.travel,
  });
  final bool left, rightFavorite;
  final double strength, travel;

  @override
  Widget build(BuildContext context) {
    // 前缘滑到屏幕外后，仍给画面留下少量方向色。
    final reach = .45 + .45 * ((travel - .2) / .5).clamp(0.0, 1.0);
    final (color, label) = left
        ? (const Color(0xFFFF3B35), '待删')
        : rightFavorite
        ? (context.c.favorite, '收藏')
        : (const Color(0xFF2ED865), '保留');
    return IgnorePointer(
      child: Semantics(
        label: label,
        child: DecoratedBox(
          key: const ValueKey('swipeLight'),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(AppRadius.card),
            gradient: LinearGradient(
              begin: left ? Alignment.centerLeft : Alignment.centerRight,
              end: Alignment(left ? reach : -reach, 0),
              stops: const [0, .34, .73, 1],
              colors: [
                color.withValues(alpha: .62 * strength),
                color.withValues(alpha: .39 * strength),
                color.withValues(alpha: .10 * strength),
                color.withValues(alpha: 0),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 随手势在卡片让出的空隙中显现。圆环直接跟随距离，回拉时同步退回。
class _SwipeHint extends StatelessWidget {
  const _SwipeHint({
    required this.offset,
    required this.size,
    required this.photoHeight,
    required this.rightFavorite,
    required this.exit,
  });

  final Offset offset;
  final Size size;
  final double photoHeight, exit;
  final bool rightFavorite;

  @override
  Widget build(BuildContext context) {
    final horizontal = offset.dx.abs();
    final up = -offset.dy > horizontal;
    final distance = up ? -offset.dy : horizontal;
    if (distance < 8 || offset.dy >= horizontal) return const SizedBox.shrink();

    final limit = _swipeLimit(size) * (up ? .88 : 1);
    final fraction = (distance / limit).clamp(0.0, 1.0);
    final appear = const Interval(
      .12,
      .8,
      curve: Curves.easeOut,
    ).transform(fraction);
    final fill = const Interval(
      .8,
      1,
      curve: Curves.easeInOut,
    ).transform(fraction);
    final c = context.c;
    final (label, outline, solid, color) = !up && offset.dx < 0
        ? ('待删', Icons.delete_outline_rounded, Icons.delete_rounded, c.danger)
        : up != rightFavorite
        ? (
            '收藏',
            Icons.favorite_border_rounded,
            Icons.favorite_rounded,
            c.favorite,
          )
        : ('保留', Icons.check_rounded, Icons.check_rounded, c.positive);

    final inset = math.min(distance / 2, 48.0);
    final center = up
        ? Offset(
            size.width / 2,
            (size.height + photoHeight) / 2 +
                math.min((size.height - photoHeight) / 4, 56.0) -
                inset,
          )
        : Offset(
            offset.dx < 0 ? size.width - inset : inset,
            size.height / 2 + offset.dy * .25,
          );
    final pulse = MediaQuery.disableAnimationsOf(context)
        ? 0.0
        : math.sin(fill * math.pi) * .11;
    final scale = math.min(distance / 55, 1.0) * (.9 + .1 * fill + pulse);
    final mark = Stack(
      alignment: Alignment.center,
      children: [
        Positioned.fill(
          child: CircularProgressIndicator(
            value: fraction,
            strokeCap: StrokeCap.round,
            strokeWidth: 2.2,
            backgroundColor: color.withValues(alpha: .13),
            color: color,
          ),
        ),
        if (outline == solid)
          Icon(solid, color: color, size: 26)
        else ...[
          if (fill < 1)
            Opacity(
              opacity: 1 - fill,
              child: Icon(outline, color: color, size: 24),
            ),
          if (fill > 0)
            Opacity(
              opacity: fill,
              child: Icon(solid, color: color, size: 24),
            ),
        ],
      ],
    );
    return Center(
      child: Transform.translate(
        offset: center - size.center(Offset.zero),
        child: Transform.scale(
          scale: scale,
          child: Opacity(
            opacity: appear * (1 - Curves.easeIn.transform(exit)),
            child: Semantics(
              label: label,
              excludeSemantics: true,
              child: Container(
                width: 46,
                height: 46,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: RadialGradient(
                    colors: [
                      color.withValues(alpha: .09 + .09 * fill),
                      color.withValues(alpha: 0),
                    ],
                  ),
                ),
                child: mark,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Photo extends StatelessWidget {
  const _Photo({
    required this.item,
    required this.fit,
    required this.drag,
    required this.trayProgress,
  });
  final ValueNotifier<Offset> drag;
  final double Function(Offset) trayProgress;
  final MediaItem item;
  final BoxFit fit;
  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(AppRadius.card),
    child: MotionPhotoView(
      item: item,
      fit: fit,
      child: MediaThumb(
        item: item,
        size: DeviceProfile.cardThumb(context.sw),
        fit: fit,
        showVideoBadge: false,
        heroTag: item.id,
        animateGif: true,
      ),
      builder: (photo, badge) => Stack(
        fit: StackFit.expand,
        children: [
          photo,
          // 角标独立入场。向下归档时按缩小进度淡出，回拉按原路径显现。
          ValueListenableBuilder<Offset>(
            valueListenable: drag,
            builder: (_, offset, child) {
              final fade = (trayProgress(offset) / .45).clamp(0.0, 1.0);
              return IgnorePointer(
                ignoring: fade > 0,
                child: Opacity(opacity: 1 - fade, child: child),
              );
            },
            child: TweenAnimationBuilder<double>(
              key: ValueKey(item.id),
              tween: Tween(begin: 0, end: 1),
              duration: MediaQuery.disableAnimationsOf(context)
                  ? Duration.zero
                  : const Duration(milliseconds: 150),
              curve: Curves.easeOut,
              builder: (_, alpha, child) =>
                  Opacity(opacity: alpha, child: child),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  Positioned(
                    top: 12,
                    left: 12,
                    right: 12,
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (item.isVideo)
                          _Pill(
                            text: mediaDuration(item.durationMs),
                            icon: Icons.play_arrow_rounded,
                          )
                        else
                          Flexible(
                            flex: 2,
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: badge,
                            ),
                          ),
                        Expanded(
                          flex: 3,
                          child: Align(
                            alignment: Alignment.centerRight,
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: MediaInfo(item),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (item.isVideo)
                    const Center(
                      child: Icon(
                        Icons.play_circle_fill_rounded,
                        color: Colors.white,
                        size: 62,
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

class _Pill extends StatelessWidget {
  const _Pill({required this.text, this.icon});
  final String text;
  final IconData? icon;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
    decoration: BoxDecoration(
      color: const Color(0x77000D0B),
      borderRadius: BorderRadius.circular(20),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (icon != null) ...[
          Icon(icon, color: Colors.white, size: 16),
          const SizedBox(width: 5),
        ],
        Text(
          text,
          style: const TextStyle(
            fontFeatures: AppText.tnum,
            color: Colors.white,
            fontSize: 12,
            fontWeight: FontWeight.w700,
          ),
        ),
      ],
    ),
  );
}
