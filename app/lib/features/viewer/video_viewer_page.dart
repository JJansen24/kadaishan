import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:video_player/video_player.dart';

import '../../core/theme/app_theme.dart';
import '../../data/models/media_item.dart';
import '../../widgets/media_thumb.dart';

/// 每次只为明确点开的本地视频创建播放器。列表与隐藏卡片只展示封面。
class VideoViewerPage extends StatefulWidget {
  const VideoViewerPage({
    super.key,
    required this.item,
    this.canDecide = false,
  });
  final MediaItem item;
  final bool canDecide;

  @override
  State<VideoViewerPage> createState() => _VideoViewerPageState();
}

enum VideoAction { keep, mark }

class _VideoViewerPageState extends State<VideoViewerPage>
    with WidgetsBindingObserver {
  VideoPlayerController? _player;
  bool _failed = false;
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
      if (!active()) return;
      await player.setVolume(0);
      if (!active()) return;
      setState(() {});
      if (mounted && _foreground && ModalRoute.of(context)?.isCurrent == true) {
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

  void _close([VideoAction? action]) {
    if (ModalRoute.of(context)?.isCurrent != true) return;
    _generation++;
    _player?.pause();
    Navigator.pop(context, action);
  }

  @override
  Widget build(BuildContext context) {
    final player = _player;
    final c = context.c;
    final date = widget.item.createdAt;
    return Scaffold(
      backgroundColor: const Color(0xff081210),
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Row(
                children: [
                  IconButton(
                    tooltip: '关闭',
                    onPressed: _close,
                    icon: const Icon(Icons.close_rounded, color: Colors.white),
                  ),
                  Expanded(
                    child: Text(
                      '${date.year} 年 ${date.month} 月 ${date.day} 日',
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w600,
                        fontSize: 16,
                      ),
                    ),
                  ),
                  Text(
                    '${widget.item.width} × ${widget.item.height}',
                    style: const TextStyle(color: Colors.white70, fontSize: 12),
                  ),
                  const SizedBox(width: 10),
                ],
              ),
            ),
            Expanded(
              child: player == null || !player.value.isInitialized
                  ? Stack(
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
                    )
                  : ValueListenableBuilder(
                      valueListenable: player,
                      child: Center(
                        child: AspectRatio(
                          aspectRatio: player.value.aspectRatio,
                          child: VideoPlayer(player),
                        ),
                      ),
                      builder: (context, value, video) {
                        if (value.hasError) return Center(child: _retry());
                        return Column(
                          children: [
                            Expanded(
                              child: GestureDetector(
                                behavior: HitTestBehavior.opaque,
                                onTap: () => _toggle(player),
                                child: Stack(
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
                            _Transport(
                              player: player,
                              onToggle: () => _toggle(player),
                            ),
                          ],
                        );
                      },
                    ),
            ),
            if (widget.canDecide)
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 6, 18, 14),
                child: Row(
                  children: [
                    Expanded(
                      child: FilledButton.icon(
                        onPressed: () => _close(VideoAction.mark),
                        style: FilledButton.styleFrom(
                          minimumSize: const Size.fromHeight(48),
                          backgroundColor: const Color(0xff42262b),
                          foregroundColor: const Color(0xffffb5ba),
                        ),
                        icon: const Icon(Icons.delete_outline_rounded),
                        label: const Text('待删'),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: FilledButton.icon(
                        onPressed: () => _close(VideoAction.keep),
                        style: FilledButton.styleFrom(
                          minimumSize: const Size.fromHeight(48),
                          backgroundColor: c.accent,
                          foregroundColor: c.accentText,
                        ),
                        icon: const Icon(Icons.check_rounded),
                        label: const Text('保留'),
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
