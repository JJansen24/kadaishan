import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:video_player/video_player.dart';

import '../../core/user_preferences.dart';
import '../../core/theme/app_theme.dart';
import '../../data/models/media_item.dart';
import '../../widgets/media_thumb.dart';
import 'preview_actions.dart';
import 'pull_to_close.dart';

/// 每次只为明确点开的本地视频创建播放器。列表与隐藏卡片只展示封面。
class VideoViewerPage extends StatefulWidget {
  const VideoViewerPage({
    super.key,
    required this.item,
    this.onDelete,
    this.onKeep,
    this.position,
    this.onScrubbing,
    this.readyToPlay = true,
    this.showBottomBar = true,
    this.onChromeVisible,
    this.onHasTransport,
    this.onScrubPreviewing,
    this.onBindPause,
  });
  final MediaItem item;
  final String? position;
  final VoidCallback? onDelete, onKeep;

  /// 当用户触碰或拖动底部播放进度条区域时回调 true，供外层分页器立即锁住横向切页。
  final ValueChanged<bool>? onScrubbing;

  /// 是否允许立即初始化播放器。分页器滑动惯性未停稳时暂置 false，
  /// 待翻页落稳后再初始化，避免在横向滑动动画中途抢占主线程造成掉帧。
  final bool readyToPlay;

  /// 是否由本页自行渲染底部操作栏。在 [MediaPager] 中置 false，改由外层固定不动。
  final bool showBottomBar;

  /// 通知外层分页器同步显隐固定底部操作栏（例如下拉退出时）。
  final ValueChanged<bool>? onChromeVisible;

  /// 通知外层分页器当前视频播控条是否已就绪（播控条已内嵌页码，避免双份页码重叠）。
  final ValueChanged<bool>? onHasTransport;

  /// 通知外层分页器是否正在拖动进度条预览，用于柔和压暗底部固定操作栏。
  final ValueChanged<bool>? onScrubPreviewing;

  /// 供外层固定操作栏在分享等动作前暂停当前视频。
  final ValueChanged<VoidCallback?>? onBindPause;

  @override
  State<VideoViewerPage> createState() => _VideoViewerPageState();
}

/// 分页器中非当前页的视频轻量封面：
/// 与 [VideoViewerPage] 共享完全一致的全屏居中几何舞台，
/// 但不创建任何播放器实例，保证左右滑动进入视频页时画面 0px 跳变。
class VideoSlidePreview extends StatelessWidget {
  const VideoSlidePreview({
    super.key,
    required this.item,
    this.position,
    this.onDelete,
    this.onKeep,
    this.showBottomBar = true,
  });

  final MediaItem item;
  final String? position;
  final VoidCallback? onDelete, onKeep;
  final bool showBottomBar;

  @override
  Widget build(BuildContext context) {
    final safeBottom = MediaQuery.paddingOf(context).bottom;
    return Scaffold(
      backgroundColor: ModalRoute.of(context) is PreviewRoute
          ? Colors.transparent
          : Colors.black,
      body: Stack(
        fit: StackFit.expand,
        children: [
          Positioned.fill(
            child: _VideoStageFrame(
              item: item,
              ratio: item.orientatedAspectRatio,
              badge: MediaInfo(item),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  MediaThumb(
                    item: item,
                    size: MediaViewSize.fullscreen(context),
                    fit: BoxFit.contain,
                    showVideoBadge: false,
                    darkPlaceholder: true,
                  ),
                  Center(
                    child: Container(
                      width: 54,
                      height: 54,
                      decoration: BoxDecoration(
                        color: const Color(0x66141416),
                        shape: BoxShape.circle,
                        border: Border.all(color: Colors.white24),
                      ),
                      child: const Icon(
                        Icons.play_arrow_rounded,
                        color: Colors.white,
                        size: 34,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (showBottomBar) ...[
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: IgnorePointer(
                child: Container(
                  height: safeBottom + 132,
                  decoration: const BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        Color(0x00000000),
                        Color(0x52000000),
                        Color(0xA8000000),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            Positioned(
              left: 0,
              right: 0,
              bottom: safeBottom + 14,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (position != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: Text(
                        position!,
                        style: const TextStyle(
                          color: Colors.white,
                          fontFeatures: AppText.tnum,
                        ),
                      ),
                    ),
                  PreviewActions(
                    item: item,
                    onDelete: onDelete,
                    onKeep: onKeep,
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// 统一的居中媒体内容框：按真实旋转后比例在全屏正中展示，
/// 角标锚定于内容框右上内侧且自动避开刘海/状态栏。
class _VideoStageFrame extends StatelessWidget {
  const _VideoStageFrame({
    required this.item,
    required this.ratio,
    required this.child,
    required this.badge,
  });

  final MediaItem item;
  final double ratio;
  final Widget child;
  final Widget badge;

  @override
  Widget build(BuildContext context) {
    final effectiveRatio = ratio.isFinite && ratio > 0 ? ratio : 1.0;
    final safeTop = MediaQuery.paddingOf(context).top;
    return LayoutBuilder(
      builder: (context, constraints) {
        final fitted = applyBoxFit(
          BoxFit.contain,
          Size(effectiveRatio, 1),
          constraints.biggest,
        );
        final frameTop = (constraints.maxHeight - fitted.destination.height) / 2;
        final badgeTop = math.max(0.0, safeTop - frameTop) + 12.0;
        return Center(
          child: AspectRatio(
            aspectRatio: effectiveRatio,
            child: Stack(
              fit: StackFit.expand,
              children: [
                child,
                Positioned(
                  right: 14,
                  left: 14,
                  top: badgeTop,
                  child: Align(
                    alignment: Alignment.topRight,
                    child: FittedBox(fit: BoxFit.scaleDown, child: badge),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _VideoViewerPageState extends State<VideoViewerPage>
    with WidgetsBindingObserver {
  VideoPlayerController? _player;
  bool _failed = false;
  bool _dragging = false;
  bool _scrubbing = false;
  bool _scrubPreviewing = false;
  bool _foreground = true;
  bool _surfaceReady = false;
  bool _showSpinner = false;
  bool _openingStarted = false;
  bool _reportedTransport = false;
  int _generation = 0;
  Timer? _spinnerTimer;

  void _notifyTransport(bool hasTransport) {
    if (_reportedTransport == hasTransport) return;
    _reportedTransport = hasTransport;
    widget.onHasTransport?.call(hasTransport);
  }

  void _setDragging(bool dragging) {
    if (_dragging == dragging) return;
    setState(() => _dragging = dragging);
    widget.onChromeVisible?.call(!dragging);
  }

  void _setScrubbing(bool active) {
    if (_scrubbing == active) return;
    _scrubbing = active;
    widget.onScrubbing?.call(active);
  }

  void _setScrubPreviewing(bool active) {
    if (_scrubPreviewing == active) return;
    setState(() => _scrubPreviewing = active);
    widget.onScrubPreviewing?.call(active);
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.onBindPause?.call(() => _player?.pause());
    if (widget.readyToPlay) {
      _open();
    }
  }

  @override
  void didUpdateWidget(VideoViewerPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.item.id != widget.item.id) {
      _openingStarted = false;
      _surfaceReady = false;
      _showSpinner = false;
      _spinnerTimer?.cancel();
      if (widget.readyToPlay) {
        _open();
      }
    } else if (!oldWidget.readyToPlay &&
        widget.readyToPlay &&
        !_openingStarted) {
      _open();
    }
  }

  void _armSpinnerDelay(int generation) {
    _spinnerTimer?.cancel();
    _showSpinner = false;
    // 短于 240ms 就绪的本地视频全程不闪加载圈，避免切页时一闪一灭的跳脱感。
    _spinnerTimer = Timer(const Duration(milliseconds: 240), () {
      if (!mounted || generation != _generation) return;
      final p = _player;
      if (!_failed && (p == null || !p.value.isInitialized)) {
        setState(() => _showSpinner = true);
      }
    });
  }

  Future<void> _open() async {
    _openingStarted = true;
    final generation = ++_generation;
    final old = _player;
    _player = null;
    _surfaceReady = false;
    if (_failed) setState(() => _failed = false);
    _armSpinnerDelay(generation);
    await old?.dispose();
    bool active() => mounted && generation == _generation;
    try {
      final raw = await widget.item.asset.getMediaUrl();
      if (!active()) return;
      if (raw == null || !raw.startsWith('content://')) {
        throw StateError('无法访问此视频');
      }
      final player = VideoPlayerController.contentUri(
        Uri.parse(raw),
        videoPlayerOptions: VideoPlayerOptions(
          mixWithOthers: true,
          allowBackgroundPlayback: true,
        ),
      );
      _player = player;
      await player.initialize().timeout(const Duration(seconds: 15));
      if (!mounted || !active()) return;
      await player.setVolume(Preference.videoSound.read(context) ? 1 : 0);
      if (!active()) return;
      _spinnerTimer?.cancel();
      _showSpinner = false;
      setState(() {});
      _notifyTransport(!player.value.hasError);
      if (mounted &&
          _foreground &&
          Preference.videoAutoplay.read(context) &&
          ModalRoute.of(context)?.isCurrent == true) {
        await player.play();
      }
      if (!active()) return;
      // 等首帧提交纹理后再淡入 VideoPlayer，底下高清封面托底彻底消除黑闪。
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (active() && !_surfaceReady) {
          setState(() => _surfaceReady = true);
        }
      });
    } catch (_) {
      if (!active()) return;
      _spinnerTimer?.cancel();
      _showSpinner = false;
      final failed = _player;
      _player = null;
      _notifyTransport(false);
      setState(() => _failed = true);
      await failed?.dispose();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // 自行处理生命周期，避免插件回到前台自动恢复有声播放。
    _foreground = state == AppLifecycleState.resumed;
    if (!_foreground) _player?.pause();
  }

  @override
  void dispose() {
    _spinnerTimer?.cancel();
    _spinnerTimer = null;
    widget.onBindPause?.call(null);
    if (_reportedTransport) {
      _reportedTransport = false;
      widget.onHasTransport?.call(false);
    }
    if (_scrubPreviewing) {
      _scrubPreviewing = false;
      widget.onScrubPreviewing?.call(false);
    }
    if (_dragging) {
      _dragging = false;
      widget.onChromeVisible?.call(true);
    }
    if (_scrubbing) {
      _scrubbing = false;
      widget.onScrubbing?.call(false);
    }
    _generation++;
    WidgetsBinding.instance.removeObserver(this);
    _player?.dispose();
    super.dispose();
  }

  double _resolveRatio(VideoPlayerValue? value) {
    final meta = widget.item.orientatedAspectRatio;
    final validMeta = meta.isFinite && meta > 0 ? meta : 1.0;
    if (value == null || !value.isInitialized) return validMeta;
    final actual = value.aspectRatio;
    if (!actual.isFinite || actual <= 0) return validMeta;
    // 吸收编码器 16px 对齐带来的极小浮点差（< 3%），杜绝初始化瞬间画面微颤。
    if ((actual - validMeta).abs() / validMeta < 0.03) return validMeta;
    return actual;
  }

  Widget _controls(Widget child) => IgnorePointer(
    ignoring: _dragging,
    child: AnimatedOpacity(
      opacity: _dragging ? 0 : 1,
      duration: const Duration(milliseconds: 150),
      child: child,
    ),
  );

  // 角标和画面共用同一个内容矩形，横屏和竖屏都不把黑边算进去。
  Widget _frame(double ratio, Widget content) => PullToClose(
    onDragging: _setDragging,
    child: _VideoStageFrame(
      item: widget.item,
      ratio: ratio,
      badge: _controls(
        MediaInfo(widget.item, beforeOpen: () => _player?.pause()),
      ),
      child: content,
    ),
  );

  Widget _coverThumb(BuildContext context) => MediaThumb(
    item: widget.item,
    size: MediaViewSize.fullscreen(context),
    fit: BoxFit.contain,
    showVideoBadge: false,
    darkPlaceholder: true,
  );

  Widget _buildBottomOverlay({
    required BuildContext context,
    required double safeBottom,
    required VideoPlayerController? readyPlayer,
  }) {
    final hasTransport = readyPlayer != null;
    if (!widget.showBottomBar) {
      if (!hasTransport) return const SizedBox.shrink();
      // 外层 MediaPager 固定渲染底部操作栏（高度 58dp，位于 safeBottom + 14），
      // 播控条自带柔和托底渐变紧贴于固定操作栏正上方 6dp 处悬浮，互不挤压也不被蒙灰。
      return Stack(
        children: [
          Positioned(
            left: 0,
            right: 0,
            bottom: safeBottom + 72,
            child: IgnorePointer(
              child: AnimatedOpacity(
                opacity: _dragging ? 0 : 1,
                duration: const Duration(milliseconds: 150),
                child: Container(
                  height: 132,
                  decoration: const BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [Color(0x00000000), Color(0x5E000000)],
                    ),
                  ),
                ),
              ),
            ),
          ),
          Positioned(
            left: 0,
            right: 0,
            bottom: safeBottom + 78,
            child: _controls(
              _Transport(
                player: readyPlayer,
                positionLabel: widget.position,
                onToggle: () => _toggle(readyPlayer),
                onScrubbing: _setScrubbing,
                onPreviewing: _setScrubPreviewing,
              ),
            ),
          ),
        ],
      );
    }
    return Stack(
      children: [
        // 仅作视觉托底的底部柔黑渐变，不阻挡上方画面点击与下拉退出。
        Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          child: IgnorePointer(
            child: AnimatedOpacity(
              opacity: _dragging ? 0 : 1,
              duration: const Duration(milliseconds: 150),
              child: Container(
                height: safeBottom + (hasTransport ? 204 : 132),
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      Color(0x00000000),
                      Color(0x5A000000),
                      Color(0xB8000000),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
        Positioned(
          left: 0,
          right: 0,
          bottom: safeBottom + 14,
          child: _controls(
            Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (hasTransport)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: _Transport(
                      player: readyPlayer,
                      positionLabel: widget.position,
                      onToggle: () => _toggle(readyPlayer),
                      onScrubbing: _setScrubbing,
                      onPreviewing: _setScrubPreviewing,
                    ),
                  )
                else if (widget.position != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Text(
                      widget.position!,
                      style: const TextStyle(
                        color: Colors.white,
                        fontFeatures: AppText.tnum,
                      ),
                    ),
                  ),
                AnimatedOpacity(
                  opacity: _scrubPreviewing ? 0.35 : 1,
                  duration: const Duration(milliseconds: 140),
                  child: PreviewActions(
                    item: widget.item,
                    beforeShare: () => _player?.pause(),
                    onDelete: widget.onDelete,
                    onKeep: widget.onKeep,
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final player = _player;
    final c = context.c;
    final safeBottom = MediaQuery.paddingOf(context).bottom;
    final initialized = player != null && player.value.isInitialized;
    final bg = ModalRoute.of(context) is PreviewRoute
        ? Colors.transparent
        : Colors.black;

    if (!initialized) {
      return Scaffold(
        backgroundColor: bg,
        body: Stack(
          fit: StackFit.expand,
          children: [
            Positioned.fill(
              child: _frame(
                _resolveRatio(null),
                Stack(
                  fit: StackFit.expand,
                  children: [
                    _coverThumb(context),
                    if (_failed)
                      Center(child: _retry())
                    else ...[
                      Center(
                        child: IgnorePointer(
                          child: AnimatedOpacity(
                            opacity: !widget.readyToPlay && !_showSpinner
                                ? 1
                                : 0,
                            duration: const Duration(milliseconds: 140),
                            curve: Curves.easeOut,
                            child: Container(
                              width: 54,
                              height: 54,
                              decoration: BoxDecoration(
                                color: const Color(0x66141416),
                                shape: BoxShape.circle,
                                border: Border.all(color: Colors.white24),
                              ),
                              child: const Icon(
                                Icons.play_arrow_rounded,
                                color: Colors.white,
                                size: 34,
                              ),
                            ),
                          ),
                        ),
                      ),
                      if (_showSpinner)
                        Center(
                          child: Container(
                            width: 48,
                            height: 48,
                            padding: const EdgeInsets.all(11),
                            decoration: const BoxDecoration(
                              color: Color(0x70141416),
                              shape: BoxShape.circle,
                            ),
                            child: CircularProgressIndicator(
                              strokeWidth: 2.4,
                              color: c.accent,
                            ),
                          ),
                        ),
                    ],
                  ],
                ),
              ),
            ),
            _buildBottomOverlay(
              context: context,
              safeBottom: safeBottom,
              readyPlayer: null,
            ),
          ],
        ),
      );
    }

    return Scaffold(
      backgroundColor: bg,
      body: ValueListenableBuilder(
        valueListenable: player,
        child: VideoPlayer(player),
        builder: (context, value, video) {
          final hasError = value.hasError;
          return Stack(
            fit: StackFit.expand,
            children: [
              Positioned.fill(
                child: hasError
                    ? _frame(
                        _resolveRatio(null),
                        Stack(
                          fit: StackFit.expand,
                          children: [
                            _coverThumb(context),
                            Center(child: _retry()),
                          ],
                        ),
                      )
                    : GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () => _toggle(player),
                        child: _frame(
                          _resolveRatio(value),
                          Stack(
                            fit: StackFit.expand,
                            children: [
                              // 同尺寸高清封面始终垫底，消除首帧黑闪与切帧空洞。
                              _coverThumb(context),
                              AnimatedOpacity(
                                opacity: _surfaceReady ? 1 : 0,
                                duration: const Duration(milliseconds: 140),
                                curve: Curves.easeOut,
                                child: video!,
                              ),
                              if (value.isBuffering)
                                Center(
                                  child: Container(
                                    width: 48,
                                    height: 48,
                                    padding: const EdgeInsets.all(11),
                                    decoration: const BoxDecoration(
                                      color: Color(0x70141416),
                                      shape: BoxShape.circle,
                                    ),
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2.4,
                                      color: c.accent,
                                    ),
                                  ),
                                )
                              else if (!value.isPlaying && !_scrubPreviewing)
                                Center(
                                  child: Container(
                                    width: 58,
                                    height: 58,
                                    decoration: BoxDecoration(
                                      color: const Color(0x7A141416),
                                      shape: BoxShape.circle,
                                      border: Border.all(color: Colors.white24),
                                    ),
                                    child: const Icon(
                                      Icons.play_arrow_rounded,
                                      color: Colors.white,
                                      size: 36,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
              ),
              _buildBottomOverlay(
                context: context,
                safeBottom: safeBottom,
                readyPlayer: hasError ? null : player,
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _retry() => TextButton.icon(
    style: TextButton.styleFrom(
      foregroundColor: Colors.white,
      backgroundColor: Colors.black54,
    ),
    onPressed: _open,
    icon: const Icon(Icons.refresh_rounded),
    label: const Text('无法播放，点击重试'),
  );

  Future<void> _toggle(VideoPlayerController player) async {
    if (player.value.isPlaying) return player.pause();
    if (player.value.isCompleted) await player.seekTo(Duration.zero);
    if (mounted && _foreground && player == _player) await player.play();
  }
}

class _Transport extends StatefulWidget {
  const _Transport({
    required this.player,
    required this.onToggle,
    required this.onScrubbing,
    required this.onPreviewing,
    this.positionLabel,
  });
  final VideoPlayerController player;
  final String? positionLabel;
  final VoidCallback onToggle;
  final ValueChanged<bool> onScrubbing;
  final ValueChanged<bool> onPreviewing;

  @override
  State<_Transport> createState() => _TransportState();
}

class _TransportState extends State<_Transport> {
  double? _scrubMs;
  bool _wasPlaying = false;
  bool _seeking = false;
  bool _panelTouched = false;
  int _activePointers = 0;
  Timer? _seekThrottle;
  double? _pendingSeekMs;

  @override
  void dispose() {
    _seekThrottle?.cancel();
    super.dispose();
  }

  void _syncPagingLock() {
    widget.onScrubbing(_panelTouched || _scrubMs != null);
  }

  void _onPointerDown(PointerDownEvent _) {
    _activePointers++;
    if (!_panelTouched) {
      _panelTouched = true;
      _syncPagingLock();
    }
  }

  void _onPointerDone(PointerEvent _) {
    _activePointers = math.max(0, _activePointers - 1);
    if (_activePointers == 0 && _panelTouched) {
      _panelTouched = false;
      _syncPagingLock();
    }
  }

  void _scheduleLiveSeek(double targetMs) {
    _pendingSeekMs = targetMs;
    if (_seekThrottle != null) return;
    _seekThrottle = Timer(const Duration(milliseconds: 90), () {
      _seekThrottle = null;
      final next = _pendingSeekMs;
      if (next == null || !mounted || _seeking) return;
      _pendingSeekMs = null;
      _performSeek(next);
    });
  }

  Future<void> _performSeek(double targetMs) async {
    _seeking = true;
    try {
      await widget.player.seekTo(Duration(milliseconds: targetMs.round()));
    } finally {
      _seeking = false;
    }
  }

  void _handleScrubStart(double targetMs) {
    final p = widget.player;
    if (Preference.haptics.read(context)) HapticFeedback.selectionClick();
    _wasPlaying = p.value.isPlaying;
    if (_wasPlaying) p.pause();
    setState(() => _scrubMs = targetMs);
    widget.onPreviewing(true);
    _syncPagingLock();
    _scheduleLiveSeek(targetMs);
  }

  void _handleScrubUpdate(double targetMs) {
    setState(() => _scrubMs = targetMs);
    _scheduleLiveSeek(targetMs);
  }

  Future<void> _handleScrubEnd(double targetMs) async {
    _seekThrottle?.cancel();
    _seekThrottle = null;
    _pendingSeekMs = null;
    final resume = _wasPlaying;
    _wasPlaying = false;
    setState(() => _scrubMs = targetMs);
    await _performSeek(targetMs);
    if (!mounted) return;
    setState(() => _scrubMs = null);
    widget.onPreviewing(false);
    _syncPagingLock();
    if (resume) {
      await widget.player.play();
    }
  }

  Future<void> _handleQuickTapSeek(double targetMs) async {
    if (Preference.haptics.read(context)) HapticFeedback.selectionClick();
    setState(() => _scrubMs = targetMs);
    _syncPagingLock();
    await _performSeek(targetMs);
    if (!mounted) return;
    setState(() => _scrubMs = null);
    _syncPagingLock();
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.player;
    final v = p.value;
    final maxMs = math.max(0.0, v.duration.inMilliseconds.toDouble());
    final currentMs = (_scrubMs ?? v.position.inMilliseconds.toDouble()).clamp(
      0.0,
      maxMs,
    );
    final bufferedMs = v.buffered.isEmpty
        ? 0.0
        : v.buffered.last.end.inMilliseconds.toDouble().clamp(0.0, maxMs);
    final isSpeedBoost = (v.playbackSpeed - 1.0).abs() > 0.05;
    final isScrubbing = _scrubMs != null;
    final speedLabel =
        '${v.playbackSpeed == 1
            ? '1'
            : v.playbackSpeed == 2
            ? '2'
            : '1.5'}×';

    // 无界极简悬浮播控区：摒弃突兀的灰色大圆角方盒，保留第 0ms 锁死外层 PageView
    // 与横向手势兜底吸收，像系统原生相册一样自然融入暗黑沉浸预览。
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: _onPointerDown,
      onPointerUp: _onPointerDone,
      onPointerCancel: _onPointerDone,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        dragStartBehavior: DragStartBehavior.down,
        onHorizontalDragStart: (_) {},
        onHorizontalDragUpdate: (_) {},
        onHorizontalDragEnd: (_) {},
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 2, 18, 0),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // 第一行：极简纯白细轨道进度条 + 左右等宽时间刻度（46dp 隐形宽容触控热区）
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  ConstrainedBox(
                    constraints: const BoxConstraints(minWidth: 36),
                    child: Text(
                      mediaDuration(currentMs.round()),
                      maxLines: 1,
                      softWrap: false,
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: isScrubbing
                            ? FontWeight.w700
                            : FontWeight.w500,
                        fontFeatures: AppText.tnum,
                        color: isScrubbing ? Colors.white : Colors.white70,
                      ),
                    ),
                  ),
                  Expanded(
                    child: VideoScrubBar(
                      positionMs: currentMs,
                      durationMs: maxMs,
                      bufferedMs: bufferedMs,
                      activeColor: Colors.white,
                      scrubbing: isScrubbing,
                      onScrubStart: _handleScrubStart,
                      onScrubUpdate: _handleScrubUpdate,
                      onScrubEnd: _handleScrubEnd,
                      onTapSeek: _handleQuickTapSeek,
                    ),
                  ),
                  ConstrainedBox(
                    constraints: const BoxConstraints(minWidth: 36),
                    child: Text(
                      mediaDuration(v.duration.inMilliseconds),
                      maxLines: 1,
                      softWrap: false,
                      textAlign: TextAlign.right,
                      style: const TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w500,
                        fontFeatures: AppText.tnum,
                        color: Colors.white54,
                      ),
                    ),
                  ),
                ],
              ),
              // 第二行：左右对称极简控制行（左播放/暂停 · 正中融合页码 · 右轻量倍速与音量）
              AnimatedOpacity(
                opacity: isScrubbing ? 0.32 : 1,
                duration: const Duration(milliseconds: 140),
                child: SizedBox(
                  height: 36,
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      if (widget.positionLabel != null)
                        IgnorePointer(
                          child: Text(
                            widget.positionLabel!,
                            style: const TextStyle(
                              color: Colors.white70,
                              fontSize: 13,
                              fontWeight: FontWeight.w500,
                              fontFeatures: AppText.tnum,
                            ),
                          ),
                        ),
                      Row(
                        children: [
                          IconButton(
                            onPressed: widget.onToggle,
                            tooltip: v.isPlaying ? '暂停' : '播放',
                            constraints: const BoxConstraints.tightFor(
                              width: 38,
                              height: 36,
                            ),
                            padding: EdgeInsets.zero,
                            icon: Icon(
                              v.isPlaying
                                  ? Icons.pause_rounded
                                  : Icons.play_arrow_rounded,
                              color: Colors.white,
                              size: 25,
                            ),
                          ),
                          const Spacer(),
                          Material(
                            color: isSpeedBoost
                                ? Colors.white
                                : Colors.transparent,
                            shape: StadiumBorder(
                              side: BorderSide(
                                color: isSpeedBoost
                                    ? Colors.white
                                    : Colors.white30,
                              ),
                            ),
                            clipBehavior: Clip.antiAlias,
                            child: InkWell(
                              onTap: () {
                                if (Preference.haptics.read(context)) {
                                  HapticFeedback.selectionClick();
                                }
                                p.setPlaybackSpeed(switch (v.playbackSpeed) {
                                  1.0 => 1.5,
                                  1.5 => 2.0,
                                  _ => 1.0,
                                });
                              },
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 9,
                                  vertical: 3.5,
                                ),
                                child: Text(
                                  speedLabel,
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w700,
                                    fontFeatures: AppText.tnum,
                                    color: isSpeedBoost
                                        ? Colors.black
                                        : Colors.white,
                                  ),
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 4),
                          IconButton(
                            tooltip: v.volume == 0 ? '开启声音' : '静音',
                            constraints: const BoxConstraints.tightFor(
                              width: 36,
                              height: 36,
                            ),
                            padding: EdgeInsets.zero,
                            onPressed: () {
                              if (Preference.haptics.read(context)) {
                                HapticFeedback.selectionClick();
                              }
                              p.setVolume(v.volume == 0 ? 1 : 0);
                            },
                            icon: Icon(
                              v.volume == 0
                                  ? Icons.volume_off_rounded
                                  : Icons.volume_up_rounded,
                              color: v.volume == 0
                                  ? Colors.white54
                                  : Colors.white,
                              size: 20,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 高宽容度自定义视频进度条：
/// - 48dp 大触控热区 + Pan 全方向接管，手指微偏或斜向滑动都能稳稳拉动，绝不误切下一页；
/// - 拖动时轨道平滑加粗、圆点带发光晕放大，上方弹出跟随钳位的时间提示气泡；
/// - 兼顾点击直达与拖动实时预览。
class VideoScrubBar extends StatefulWidget {
  const VideoScrubBar({
    super.key,
    required this.positionMs,
    required this.durationMs,
    required this.activeColor,
    required this.onScrubStart,
    required this.onScrubUpdate,
    required this.onScrubEnd,
    required this.onTapSeek,
    this.bufferedMs = 0,
    this.scrubbing = false,
  });

  final double positionMs;
  final double durationMs;
  final double bufferedMs;
  final Color activeColor;
  final bool scrubbing;
  final ValueChanged<double> onScrubStart;
  final ValueChanged<double> onScrubUpdate;
  final ValueChanged<double> onScrubEnd;
  final ValueChanged<double> onTapSeek;

  @override
  State<VideoScrubBar> createState() => _VideoScrubBarState();
}

class _VideoScrubBarState extends State<VideoScrubBar> {
  static const double _horizontalPad = 10;
  bool _pressed = false;
  bool _panning = false;
  double _lastTargetMs = 0;

  double _msFromLocalDx(double dx, double totalWidth) {
    if (widget.durationMs <= 0) return 0;
    final usable = math.max(1.0, totalWidth - _horizontalPad * 2);
    final ratio = ((dx - _horizontalPad) / usable).clamp(0.0, 1.0);
    return ratio * widget.durationMs;
  }

  @override
  Widget build(BuildContext context) {
    final maxMs = widget.durationMs;
    final progress = maxMs > 0
        ? (widget.positionMs / maxMs).clamp(0.0, 1.0)
        : 0.0;
    final buffered = maxMs > 0
        ? (widget.bufferedMs / maxMs).clamp(0.0, 1.0)
        : 0.0;
    final active = widget.scrubbing || _panning || _pressed;

    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final usable = math.max(1.0, width - _horizontalPad * 2);
        final thumbX = _horizontalPad + usable * progress;
        final trackHeight = active ? 6.0 : 3.0;
        final thumbDiameter = active ? 16.0 : 10.0;

        // 拖动时上方悬浮时间气泡，水平位置钳位在轨道范围内绝不越界
        const bubbleWidth = 98.0;
        final bubbleLeft = (thumbX - bubbleWidth / 2)
            .clamp(2.0, math.max(2.0, width - bubbleWidth - 2.0))
            .toDouble();

        return Semantics(
          slider: true,
          label: '视频播放进度',
          value: mediaDuration(widget.positionMs.round()),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            dragStartBehavior: DragStartBehavior.down,
            onTapUp: (details) {
              if (_pressed) setState(() => _pressed = false);
              if (maxMs <= 0) return;
              final ms = _msFromLocalDx(details.localPosition.dx, width);
              _lastTargetMs = ms;
              widget.onTapSeek(ms);
            },
            onPanDown: (_) {
              if (maxMs <= 0 || _pressed) return;
              setState(() => _pressed = true);
            },
            onPanStart: (details) {
              if (maxMs <= 0) return;
              final ms = _msFromLocalDx(details.localPosition.dx, width);
              _panning = true;
              _pressed = true;
              _lastTargetMs = ms;
              widget.onScrubStart(ms);
            },
            onPanUpdate: (details) {
              if (!_panning || maxMs <= 0) return;
              final ms = _msFromLocalDx(details.localPosition.dx, width);
              _lastTargetMs = ms;
              widget.onScrubUpdate(ms);
            },
            onPanEnd: (_) {
              final wasPanning = _panning;
              _panning = false;
              if (_pressed) setState(() => _pressed = false);
              if (wasPanning) widget.onScrubEnd(_lastTargetMs);
            },
            onPanCancel: () {
              final wasPanning = _panning;
              _panning = false;
              if (_pressed) setState(() => _pressed = false);
              if (wasPanning) widget.onScrubEnd(_lastTargetMs);
            },
            child: SizedBox(
              height: 46,
              width: double.infinity,
              child: Stack(
                clipBehavior: Clip.none,
                alignment: Alignment.centerLeft,
                children: [
                  // 轨道底槽 + 缓冲层 + 进度层
                  Positioned(
                    left: _horizontalPad,
                    right: _horizontalPad,
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 140),
                      curve: Curves.easeOutCubic,
                      height: trackHeight,
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.20),
                        borderRadius: BorderRadius.circular(99),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          if (buffered > progress)
                            FractionallySizedBox(
                              alignment: Alignment.centerLeft,
                              widthFactor: buffered,
                              child: ColoredBox(
                                color: Colors.white.withValues(alpha: 0.28),
                              ),
                            ),
                          FractionallySizedBox(
                            alignment: Alignment.centerLeft,
                            widthFactor: progress,
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                color: widget.activeColor,
                                borderRadius: BorderRadius.circular(99),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),

                  // 拖动时的柔和白光晕 + 精致实体圆点
                  Positioned(
                    left: thumbX - thumbDiameter / 2,
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 140),
                      curve: Curves.easeOutCubic,
                      width: thumbDiameter,
                      height: thumbDiameter,
                      decoration: BoxDecoration(
                        color: Colors.white,
                        shape: BoxShape.circle,
                        boxShadow: [
                          BoxShadow(
                            color: active
                                ? widget.activeColor.withValues(alpha: 0.40)
                                : const Color(0x55000000),
                            blurRadius: active ? 10 : 3,
                            spreadRadius: active ? 2.5 : 0,
                          ),
                        ],
                      ),
                    ),
                  ),

                  // 拖动时浮现在圆点正上方的时间指示胶囊
                  Positioned(
                    left: bubbleLeft,
                    top: -32,
                    width: bubbleWidth,
                    child: IgnorePointer(
                      child: AnimatedOpacity(
                        opacity: active ? 1 : 0,
                        duration: const Duration(milliseconds: 120),
                        curve: Curves.easeOut,
                        child: AnimatedScale(
                          scale: active ? 1 : 0.88,
                          duration: const Duration(milliseconds: 140),
                          curve: Curves.easeOutCubic,
                          child: Center(
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 5,
                              ),
                              decoration: BoxDecoration(
                                color: const Color(0xEB18181B),
                                borderRadius: BorderRadius.circular(99),
                                border: Border.all(color: Colors.white24),
                                boxShadow: const [
                                  BoxShadow(
                                    color: Color(0x52000000),
                                    blurRadius: 12,
                                    offset: Offset(0, 4),
                                  ),
                                ],
                              ),
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Text.rich(
                                  TextSpan(
                                    children: [
                                      TextSpan(
                                        text: mediaDuration(
                                          widget.positionMs.round(),
                                        ),
                                        style: const TextStyle(
                                          color: Colors.white,
                                          fontSize: 12,
                                          fontWeight: FontWeight.w800,
                                          fontFeatures: AppText.tnum,
                                        ),
                                      ),
                                      TextSpan(
                                        text:
                                            ' / ${mediaDuration(maxMs.round())}',
                                        style: const TextStyle(
                                          color: Colors.white60,
                                          fontSize: 11,
                                          fontWeight: FontWeight.w600,
                                          fontFeatures: AppText.tnum,
                                        ),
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
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
