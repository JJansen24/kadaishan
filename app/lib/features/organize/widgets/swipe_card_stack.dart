import 'dart:async';

import 'package:flutter/services.dart';

import '../../../data/repositories/media_repository.dart';
import '../../viewer/preview_actions.dart';
import 'album_tray.dart';
import '../../../core/user_preferences.dart';

import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_theme.dart';
import '../../../data/models/media_item.dart';
import '../../../core/device_profile.dart';
import '../../../widgets/media_thumb.dart';
import '../../viewer/motion_badge.dart';

enum SwipeDecision { delete, keep, favorite }

/// 参考 photoo SwipeIntentResolver。回拉优先，快速甩动也需要最小行程。
SwipeDecision? resolveSwipe(
  Offset travel,
  Offset velocity,
  Size size, {
  bool rightFavorite = false,
}) {
  if (travel.dy > travel.dx.abs()) return null;
  final threshold = (size.shortestSide * .19).clamp(56.0, 108.0);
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
    this.current,
    this.next1,
    this.next2,
    this.onTapCard,
    this.rightFavorite = false,
    this.index = 0,
    this.total = 1,
  });
  final ValueChanged<SwipeDecision> onDecision;
  final MediaItem? current;
  final MediaItem? next1;
  final MediaItem? next2;
  final VoidCallback? onTapCard;
  final bool rightFavorite;
  final int index, total;

  @override
  State<SwipeCardStack> createState() => SwipeCardStackState();
}

class SwipeCardStackState extends State<SwipeCardStack>
    with SingleTickerProviderStateMixin {
  final _drag = ValueNotifier(Offset.zero);
  late final AnimationController _ctrl = AnimationController(vsync: this)
    ..addListener(_tick);
  Offset _from = Offset.zero, _to = Offset.zero;
  bool _copying = false, _tray = false, _consumed = false;
  Offset? _start;
  Offset _finger = Offset.zero;
  int? _target;
  Timer? _hover;
  Future<List<AlbumItem>>? _pending;
  List<AlbumItem> _albums = [];
  bool get busy => _ctrl.isAnimating || _copying || _tray;

  Future<List<AlbumItem>> _loadAlbums() => _pending ??= MediaRepository()
      .loadAlbums()
      .then((items) {
        if (mounted) {
          setState(() => _albums = items);
          if (_tray && _start != null && context.size != null) {
            _hover?.cancel();
            _target = null;
            _move(_finger, context.size!);
          }
        }
        return items;
      })
      .catchError((Object _) {
        _pending = null;
        return <AlbumItem>[];
      });

  double _height(Size size) => (size.width * .22).clamp(76.0, 98.0);
  void _move(Offset point, Size size) {
    if (_start == null || _copying || _ctrl.isAnimating) return;
    final delta = point - _start!;
    final threshold = (size.height * .105).clamp(44.0, 78.0);
    if (!_tray) {
      if (_consumed ||
          delta.dy < threshold ||
          delta.dy < delta.dx.abs() * 1.2) {
        return;
      }
      _consumed = true;
      _loadAlbums();
      setState(() => _tray = true);
    }
    if (delta.dy < threshold * .45) {
      _clear();
      setState(() {});
      return;
    }
    _finger = point;
    final last = _albums.length.clamp(0, 4);
    final inside =
        point.dy >= size.height - _height(size) - 32 &&
        point.dy <= size.height + 20 &&
        point.dx >= 0 &&
        point.dx < size.width;
    final target = inside ? (point.dx / size.width * (last + 1)).floor() : null;
    if (target != _target) {
      _target = target;
      _hover?.cancel();
      if (target != null && Preference.haptics.read(context)) {
        HapticFeedback.selectionClick();
      }
      if (target == last) {
        _hover = Timer(
          const Duration(milliseconds: 150),
          () => _drop(more: true),
        );
      }
    }
    _drag.value = delta;
  }

  void _clear() {
    _start = null;
    _tray = false;
    _target = null;
    _hover?.cancel();
    _drag.value = Offset.zero;
  }

  Future<void> _drop({bool more = false}) async {
    if (!_tray && !more || _copying) return;
    final current = widget.current;
    final target = _target;
    final showAll = more || target == _albums.length.clamp(0, 4);
    setState(_clear);
    if (current == null || target == null && !showAll) return;
    setState(() => _copying = true);
    try {
      final album = showAll
          ? await chooseAlbum(context, _loadAlbums())
          : _albums[target!];
      if (album == null || !mounted || current != widget.current) return;
      final added = await const MethodChannel('cn.fanpian/archive')
          .invokeMethod<bool>('copy', {'id': current.id, 'album': album.id});
      if (!mounted) return;
      if (added == true) {
        _pending = null;
        _albums = [];
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          duration: const Duration(milliseconds: 1400),
          content: Text(
            added == true ? '已复制到「${album.displayName}」' : '已在该相簿中',
          ),
        ),
      );
      if (added == true && current == widget.current) {
        widget.onDecision(SwipeDecision.keep);
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('此文件夹无法写入，请换个相簿。原件已保留')));
      }
    } finally {
      if (mounted) setState(() => _copying = false);
    }
  }

  void _tick() {
    final t = Curves.easeOutCubic.transform(_ctrl.value);
    _drag.value = Offset.lerp(_from, _to, t)!;
  }

  @override
  void didUpdateWidget(SwipeCardStack oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.current != oldWidget.current) {
      cancelMotion();
    }
  }

  void cancelMotion() {
    _ctrl.stop();
    _clear();
  }

  @override
  void dispose() {
    _hover?.cancel();
    _ctrl.dispose();
    _drag.dispose();
    super.dispose();
  }

  Future<void> trigger(SwipeDecision? decision) async {
    if (busy || widget.current == null) return;
    if (decision == null && _drag.value == Offset.zero) return;
    _from = _drag.value;
    _to = switch (decision) {
      null => Offset.zero,
      SwipeDecision.delete => Offset(-context.sw * 1.25, _from.dy),
      _ =>
        (decision == SwipeDecision.favorite) == widget.rightFavorite
            ? Offset(context.sw * 1.25, _from.dy)
            : Offset(_from.dx, -context.sh),
    };
    _ctrl.duration = decision == null
        ? AppDuration.overlay
        : AppDuration.cardFly;
    try {
      await _ctrl.forward(from: 0).orCancel;
    } on TickerCanceled {
      return;
    }
    if (!mounted) return;
    _drag.value = Offset.zero;
    if (decision != null) widget.onDecision(decision);
  }

  @override
  Widget build(BuildContext context) {
    final front = widget.current;
    if (front == null) return const SizedBox.shrink();
    final showHints = Preference.swipeHints.enabled(context);
    final fit = Preference.fullCard.enabled(context)
        ? BoxFit.contain
        : BoxFit.cover;
    final c = context.c;
    return LayoutBuilder(
      builder: (context, box) {
        final size = box.biggest;
        final ratio = front.asset.orientatedHeight > 0
            ? front.asset.orientatedWidth / front.asset.orientatedHeight
            : front.aspectRatio;
        final displayRatio = ratio.clamp(.25, 4.0);
        final width = fit == BoxFit.contain
            ? (size.height * displayRatio).clamp(1.0, size.width)
            : size.width;
        final height = fit == BoxFit.contain
            ? width / displayRatio
            : size.height;
        return Listener(
          behavior: HitTestBehavior.opaque,
          onPointerDown: (e) {
            if (!busy) {
              _start = e.localPosition;
              _consumed = false;
            }
          },
          onPointerMove: (e) => _move(e.localPosition, size),
          onPointerUp: (_) {
            _start = null;
            if (_tray) _drop();
          },
          onPointerCancel: (_) {
            if (_tray) setState(_clear);
            _start = null;
          },
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () {
              if (!busy && !_consumed) widget.onTapCard?.call();
            },
            onPanUpdate: (d) {
              if (!busy && !_consumed) _drag.value += d.delta;
            },
            onPanCancel: () {
              if (!_consumed) trigger(null);
            },
            onPanEnd: (d) {
              if (!_consumed) {
                trigger(
                  resolveSwipe(
                    _drag.value,
                    d.velocity.pixelsPerSecond,
                    size,
                    rightFavorite: widget.rightFavorite,
                  ),
                );
              }
            },
            child: ValueListenableBuilder(
              valueListenable: _drag,
              child: RepaintBoundary(
                child: TickerMode(
                  enabled: !_tray,
                  child: SizedBox(
                    width: width,
                    height: height,
                    child: _Photo(item: front, fit: fit, compact: _tray),
                  ),
                ),
              ),
              builder: (_, offset, photo) {
                final up = -offset.dy > offset.dx.abs();
                final deleting = !up && offset.dx < 0;
                final favorite = !deleting && up != widget.rightFavorite;
                final hint =
                    showHints &&
                    offset.distance > 18 &&
                    offset.dy < offset.dx.abs();
                final trayHeight = _height(size);
                final scale = (110 / width).clamp(.18, .52);
                final center = Offset(
                  _finger.dx.clamp(56.0, size.width - 56),
                  (_finger.dy - 72).clamp(
                    0.0,
                    (size.height - trayHeight - height * scale / 2 - 42).clamp(
                      0.0,
                      size.height,
                    ),
                  ),
                );
                return Stack(
                  alignment: Alignment.center,
                  clipBehavior: Clip.none,
                  children: [
                    Positioned.fill(
                      child: Center(
                        child: Transform.translate(
                          offset: _tray
                              ? center - size.center(Offset.zero)
                              : offset,
                          child: Transform.rotate(
                            angle: _tray
                                ? 0
                                : (offset.dx / size.width).clamp(-1.0, 1.0) *
                                      .13,
                            child: Transform.scale(
                              scale: _tray ? scale : 1,
                              child: photo,
                            ),
                          ),
                        ),
                      ),
                    ),
                    if (_tray)
                      Positioned(
                        left: 0,
                        right: 0,
                        bottom: 0,
                        child: AlbumTray(
                          albums: _albums,
                          active: _target,
                          height: trayHeight,
                        ),
                      ),
                    if (!_tray && hint)
                      Positioned(
                        top: 24,
                        child: Chip(
                          backgroundColor: deleting ? c.danger : c.accent,
                          side: BorderSide.none,
                          label: Text(
                            deleting
                                ? '待删'
                                : favorite
                                ? '收藏'
                                : '保留',
                            style: TextStyle(
                              fontWeight: FontWeight.bold,
                              color: deleting ? Colors.white : c.accentText,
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

class _Photo extends StatelessWidget {
  const _Photo({required this.item, required this.fit, required this.compact});
  final bool compact;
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
      ),
      builder: (photo, badge) => Stack(
        fit: StackFit.expand,
        children: [
          photo,
          if (!compact)
            Positioned(
              top: 12,
              left: 12,
              right: 12,
              child: Row(
                children: [
                  if (item.isVideo)
                    _Pill(
                      text: mediaDuration(item.durationMs),
                      icon: Icons.play_arrow_rounded,
                    )
                  else
                    badge,
                  Expanded(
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
          if (item.isVideo && !compact)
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
