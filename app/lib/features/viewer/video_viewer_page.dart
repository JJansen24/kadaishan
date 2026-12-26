import 'dart:async';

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
  });
  final MediaItem item;
  final String? position;
  final VoidCallback? onDelete, onKeep;

  @override
  State<VideoViewerPage> createState() => _VideoViewerPageState();
}

class _VideoViewerPageState extends State<VideoViewerPage>
    with WidgetsBindingObserver {
  VideoPlayerController? _player;
  bool _failed = false;
  bool _dragging = false;
  bool _foreground = true;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _open();
  }

  Future<void> _open() async {
    final generation = ++_generation;
    final old = _player;
    _player = null;
    if (_failed) setState(() => _failed = false);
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
      setState(() {});
      if (mounted &&
          _foreground &&
          Preference.videoAutoplay.read(context) &&
          ModalRoute.of(context)?.isCurrent == true) {
        await player.play();
      }
    } catch (_) {
      if (!active()) return;
      final failed = _player;
      _player = null;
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
    _generation++;
    WidgetsBinding.instance.removeObserver(this);
    _player?.dispose();
    super.dispose();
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
    onDragging: (dragging) => setState(() => _dragging = dragging),
    child: Center(
      child: AspectRatio(
        aspectRatio: ratio.isFinite && ratio > 0 ? ratio : 1,
        child: Stack(
          fit: StackFit.expand,
          children: [
            content,
            Positioned(
              right: 14,
              left: 14,
              top: 12,
              child: Align(
                alignment: Alignment.topRight,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: _controls(
                    MediaInfo(widget.item, beforeOpen: () => _player?.pause()),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final player = _player;
    final c = context.c;
    return Scaffold(
      backgroundColor: ModalRoute.of(context) is PreviewRoute
          ? Colors.transparent
          : Colors.black,
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: player == null || !player.value.isInitialized
                  ? _frame(
                      widget.item.aspectRatio,
                      Stack(
                        fit: StackFit.expand,
                        children: [
                          MediaThumb(
                            item: widget.item,
                            size: MediaViewSize.fullscreen(context),
                            fit: BoxFit.contain,
                            showVideoBadge: false,
                          ),
                          const ColoredBox(color: Colors.black45),
                          Center(
                            child: _failed
                                ? _retry()
                                : CircularProgressIndicator(color: c.accent),
                          ),
                        ],
                      ),
                    )
                  : ValueListenableBuilder(
                      valueListenable: player,
                      child: VideoPlayer(player),
                      builder: (context, value, video) {
                        if (value.hasError) {
                          return _frame(
                            widget.item.aspectRatio,
                            Center(child: _retry()),
                          );
                        }
                        return Column(
                          children: [
                            Expanded(
                              child: GestureDetector(
                                behavior: HitTestBehavior.opaque,
                                onTap: () => _toggle(player),
                                child: _frame(
                                  value.aspectRatio,
                                  Stack(
                                    fit: StackFit.expand,
                                    children: [
                                      video!,
                                      if (value.isBuffering)
                                        Center(
                                          child: CircularProgressIndicator(
                                            color: c.accent,
                                          ),
                                        )
                                      else if (!value.isPlaying)
                                        const Center(
                                          child: CircleAvatar(
                                            radius: 30,
                                            backgroundColor: Colors.black54,
                                            child: Icon(
                                              Icons.play_arrow_rounded,
                                              color: Colors.white,
                                              size: 40,
                                            ),
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                            _controls(
                              _Transport(
                                player: player,
                                onToggle: () => _toggle(player),
                              ),
                            ),
                          ],
                        );
                      },
                    ),
            ),
            _controls(
              Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (widget.position != null)
                    Text(
                      widget.position!,
                      style: const TextStyle(color: Colors.white),
                    ),
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 12),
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
          ],
        ),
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
  const _Transport({required this.player, required this.onToggle});
  final VideoPlayerController player;
  final VoidCallback onToggle;

  @override
  State<_Transport> createState() => _TransportState();
}

class _TransportState extends State<_Transport> {
  double? _scrub;
  @override
  Widget build(BuildContext context) {
    final p = widget.player;
    final v = p.value;
    final maxMs = v.duration.inMilliseconds.toDouble();
    final position = (_scrub ?? v.position.inMilliseconds.toDouble()).clamp(
      0.0,
      maxMs,
    );
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: IconTheme(
        data: const IconThemeData(color: Colors.white),
        child: Row(
          children: [
            IconButton(
              onPressed: widget.onToggle,
              tooltip: v.isPlaying ? '暂停' : '播放',
              icon: Icon(
                v.isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
              ),
            ),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SliderTheme(
                    data: SliderTheme.of(context).copyWith(
                      trackHeight: 3,
                      thumbShape: const RoundSliderThumbShape(
                        enabledThumbRadius: 6,
                      ),
                    ),
                    child: Slider(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 9,
                      ),
                      activeColor: context.c.accent,
                      inactiveColor: Colors.white24,
                      value: position,
                      max: maxMs,
                      onChanged: (value) => setState(() => _scrub = value),
                      onChangeEnd: (value) async {
                        await p.seekTo(Duration(milliseconds: value.round()));
                        if (mounted) setState(() => _scrub = null);
                      },
                    ),
                  ),
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      '${mediaDuration(position.round())}  /  ${mediaDuration(v.duration.inMilliseconds)}',
                      style: const TextStyle(
                        fontSize: 12,
                        fontFeatures: AppText.tnum,
                        color: Colors.white70,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            TextButton(
              style: TextButton.styleFrom(
                foregroundColor: Colors.white,
                minimumSize: const Size(46, 44),
                padding: EdgeInsets.zero,
              ),
              onPressed: () => p.setPlaybackSpeed(switch (v.playbackSpeed) {
                1.0 => 1.5,
                1.5 => 2.0,
                _ => 1.0,
              }),
              child: Text(
                '${v.playbackSpeed == 1
                    ? '1'
                    : v.playbackSpeed == 2
                    ? '2'
                    : '1.5'}×',
              ),
            ),
            IconButton(
              tooltip: v.volume == 0 ? '开启声音' : '静音',
              onPressed: () => p.setVolume(v.volume == 0 ? 1 : 0),
              icon: Icon(
                v.volume == 0
                    ? Icons.volume_off_outlined
                    : Icons.volume_up_outlined,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
