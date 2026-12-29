part of 'journey_timeline.dart';

Future<void> openFootprintVisit(
  BuildContext context,
  FootprintRegion region,
  int index,
  Future<int> Function(List<String>)? onCommit,
  Future<void> Function() refresh, {
  String? initialPlace,
  List<MediaItem>? focusItems,
  String? focusLabel,
  ValueChanged<double>? onExtent,
}) async {
  final deleted = <String>{};
  Widget content([ScrollController? scroll]) => _VisitSheet(
    region: region,
    ink: _inks[index % _inks.length],
    onCommit: onCommit,
    deleted: deleted,
    initialPlace: initialPlace,
    focusItems: focusItems,
    focusLabel: focusLabel,
    scroll: scroll,
  );
  await showModalBottomSheet<void>(
    context: context,
    useSafeArea: true,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    enableDrag: onExtent == null,
    barrierColor: onExtent == null ? context.c.scrim : Colors.black12,
    builder: (_) => onExtent == null
        ? FractionallySizedBox(heightFactor: .96, child: content())
        : NotificationListener<DraggableScrollableNotification>(
            onNotification: (n) {
              if (n.depth == 0) onExtent(n.extent);
              return false;
            },
            child: DraggableScrollableSheet(
              expand: false,
              minChildSize: .18,
              initialChildSize: .55,
              maxChildSize: .94,
              snap: true,
              snapSizes: const [.55],
              shouldCloseOnMinExtent: false,
              snapAnimationDuration: const Duration(milliseconds: 240),
              builder: (_, scroll) => content(scroll),
            ),
          ),
  );
  if (deleted.isNotEmpty && context.mounted) await refresh();
}

class _VisitSheet extends StatefulWidget {
  const _VisitSheet({
    required this.region,
    required this.ink,
    required this.onCommit,
    required this.deleted,
    this.initialPlace,
    this.focusItems,
    this.focusLabel,
    this.scroll,
  });
  final FootprintRegion region;
  final Color ink;
  final Future<int> Function(List<String>)? onCommit;
  final Set<String> deleted;
  final String? initialPlace;
  final List<MediaItem>? focusItems;
  final String? focusLabel;
  final ScrollController? scroll;

  @override
  State<_VisitSheet> createState() => _VisitSheetState();
}

class _VisitSheetState extends State<_VisitSheet> {
  static const _focusKey = '__cluster_focus__';

  String? _place;
  MediaFilter _filter = MediaFilter.all;
  final _places = <String, List<MediaItem>>{};
  List<MediaItem> _focusList = const [];
  late List<MediaItem> _all, _shown;
  late int _videos;
  AlbumLayout _layout = AlbumLayout();
  bool _opening = false;
  bool _gridReady = false;
  Timer? _readyFallback;
  Animation<double>? _routeAnim;

  bool get _hasFocus => _focusList.isNotEmpty;

  @override
  void initState() {
    super.initState();
    _place = widget.focusItems != null && widget.focusItems!.isNotEmpty
        ? _focusKey
        : widget.initialPlace;
    _group();
    // 兜底定时器：确保任意环境下弹窗打开后至多 240ms 内渲染缩略图
    _readyFallback = Timer(const Duration(milliseconds: 240), _markGridReady);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_gridReady || _routeAnim != null) return;
    final disableAnim = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final anim = ModalRoute.of(context)?.animation;
    if (disableAnim ||
        anim == null ||
        anim.status == AnimationStatus.completed) {
      _markGridReady();
      return;
    }
    _routeAnim = anim;
    anim.addStatusListener(_onRouteAnimStatus);
  }

  void _onRouteAnimStatus(AnimationStatus status) {
    if (status == AnimationStatus.completed) _markGridReady();
  }

  void _markGridReady() {
    _readyFallback?.cancel();
    _readyFallback = null;
    _routeAnim?.removeStatusListener(_onRouteAnimStatus);
    if (!mounted || _gridReady) return;
    setState(() => _gridReady = true);
  }

  @override
  void dispose() {
    _readyFallback?.cancel();
    _routeAnim?.removeStatusListener(_onRouteAnimStatus);
    super.dispose();
  }

  void _group() {
    final region = widget.region;
    _places.clear();
    _all = region.items
        .where((e) => !widget.deleted.contains(e.id))
        .toList(growable: false);
    final rawFocus = widget.focusItems;
    _focusList = rawFocus == null
        ? const []
        : rawFocus
              .where((e) => !widget.deleted.contains(e.id))
              .toList(growable: false);
    for (final item in _all) {
      final caption = region.captions[item.id];
      final name = caption == null || caption == region.name || caption == '旅途'
          ? '其他地点'
          : caption;
      (_places[name] ??= []).add(item);
    }
    if (_place == _focusKey) {
      if (!_hasFocus) {
        _place = _places.containsKey(widget.initialPlace)
            ? widget.initialPlace
            : null;
      }
    } else if (!_places.containsKey(_place)) {
      _place = null;
    }
    _select();
  }

  List<MediaItem> get _local =>
      _place == _focusKey ? _focusList : (_places[_place] ?? _all);
  void _select() {
    final items = _local;
    _videos = items.where((i) => i.isVideo).length;
    _shown = _filter == MediaFilter.all
        ? items
        : items
              .where((i) => i.isVideo == (_filter == MediaFilter.video))
              .toList(growable: false);
    _layout = AlbumLayout();
  }

  void _change(String? place, MediaFilter filter) {
    if (place == _place && filter == _filter) return;
    if (Preference.haptics.read(context)) HapticFeedback.selectionClick();
    setState(() {
      _place = place;
      _filter = filter;
      _select();
    });
  }

  String get _title {
    final region = widget.region;
    if (_place == _focusKey) {
      final spot = widget.focusLabel ?? widget.initialPlace ?? region.name;
      return _local.length == 1 ? '在$spot的那一刻' : '在$spot的 ${_local.length} 个瞬间';
    }
    if (_place != null) {
      return _local.length == 1
          ? '在$_place的那一刻'
          : '在$_place的 ${_local.length} 个瞬间';
    }
    if (_all.isEmpty) return region.name;
    int season(DateTime t) => (t.month % 12) ~/ 3;
    final first = _all.last.createdAt, last = _all.first.createdAt;
    if (last.difference(first).inDays < 95 && season(first) == season(last)) {
      final name = const ['冬天', '春天', '夏天', '秋天'][season(first)];
      return '${region.name}的$name';
    }
    return '在${region.name}的日子';
  }

  Future<void> _review() async {
    final library = context.getInheritedWidgetOfExactType<PreviewLibrary>();
    if (_opening || _shown.isEmpty || library == null) return;
    _opening = true;
    final items = _shown;
    final title = _title;
    final before = widget.deleted.length;
    try {
      if (!library.trash.isLoaded) await library.trash.load();
      if (!mounted || ModalRoute.isCurrentOf(context) != true) return;
      await Navigator.of(context).push<void>(
        PageRouteBuilder<void>(
          fullscreenDialog: true,
          transitionDuration: const Duration(milliseconds: 350),
          reverseTransitionDuration: const Duration(milliseconds: 250),
          transitionsBuilder: (context, animation, secondary, child) {
            if (MediaQuery.disableAnimationsOf(context)) return child;
            return SlideTransition(
              position: Tween(begin: const Offset(0, 1), end: Offset.zero)
                  .chain(CurveTween(curve: Curves.easeOutCubic))
                  .animate(animation),
              child: child,
            );
          },
          pageBuilder: (_, _, _) => JourneyReview(
            title: title,
            items: items,
            library: library,
            deleted: widget.deleted,
            onCommit: widget.onCommit,
          ),
        ),
      );
      if (mounted && before != widget.deleted.length) setState(_group);
    } finally {
      _opening = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final bottom = MediaQuery.paddingOf(context).bottom;
    final hasPlaces =
        _hasFocus ||
        (_places.isNotEmpty &&
            (_places.length > 1 || !_places.containsKey('其他地点')));
    final compact = MediaQuery.sizeOf(context).height < 480;
    final enabled = _shown.isNotEmpty;
    return RepaintBoundary(
      child: Material(
        color: c.sheet,
        clipBehavior: Clip.antiAlias,
        shape: c.sheetShape(32),
        elevation: context.isDark ? 14 : 0,
        shadowColor: c.shadow,
        child: LayoutBuilder(
          builder: (context, box) => Stack(
            children: [
              if (widget.scroll != null)
                _grid(bottom, hasPlaces: hasPlaces)
              else
                Column(
                  children: [
                    _header(context, compact),
                    if (hasPlaces || (enabled && !compact))
                      _placeStrip(context, hasPlaces),
                    Expanded(child: enabled ? _grid(bottom) : _empty(context)),
                  ],
                ),
              if (widget.scroll == null || box.maxHeight > 275)
                Positioned(
                  right: 14,
                  bottom: bottom + (compact ? 12 : 48),
                  child: Column(
                    children: [
                      _VisitButton(
                        label: '整理当前回忆',
                        icon: Icons.photo_library_rounded,
                        onTap:
                            enabled &&
                                context
                                        .getInheritedWidgetOfExactType<
                                          PreviewLibrary
                                        >() !=
                                    null
                            ? _review
                            : null,
                      ),
                      const SizedBox(height: 10),
                      _VisitButton(
                        label: '关闭足迹详情',
                        icon: Icons.close_rounded,
                        onTap: () => Navigator.pop(context),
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

  Widget _header(BuildContext context, bool compact) {
    final c = context.c;
    final region = widget.region;
    final ink = context.isDark
        ? Color.lerp(widget.ink, Colors.white, .55)!
        : widget.ink;
    final date = _local.isEmpty ? region.lastVisit : _local.first.createdAt;
    final side = compact ? 60.0 : (context.sw * .25).clamp(78.0, 112.0);
    final entries = <MediaFilter, String>{
      MediaFilter.all: '全部',
      MediaFilter.photo: '${_local.length - _videos} 张照片',
      MediaFilter.video: '$_videos 段视频',
    };
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topRight,
          end: Alignment.bottomRight,
          colors: [
            context.isDark
                ? c.popover
                : Color.alphaBlend(widget.ink.withValues(alpha: .24), c.sheet),
            c.sheet,
          ],
        ),
      ),
      child: Column(
        children: [
          const SizedBox(height: 10),
          Container(
            width: 40,
            height: 4,
            decoration: BoxDecoration(
              color: c.ink3.withValues(alpha: .52),
              borderRadius: BorderRadius.circular(4),
            ),
          ),
          Padding(
            padding: EdgeInsets.fromLTRB(
              20,
              compact ? 0 : 9,
              18,
              compact ? 0 : 6,
            ),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (!compact)
                        Text(
                          _place == _focusKey
                              ? '${region.name} · 地图选中点位  ·  ${_month(date)}'
                              : _place == null
                              ? '旅行相册  ·  ${_month(date)}'
                              : '${region.name}  ·  ${_month(date)}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: ink,
                            fontSize: 12,
                            letterSpacing: .55,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      SizedBox(height: compact ? 0 : 5),
                      AnimatedSwitcher(
                        duration: const Duration(milliseconds: 200),
                        layoutBuilder: (current, previous) => Stack(
                          alignment: Alignment.centerLeft,
                          children: [...previous, ?current],
                        ),
                        child: Text(
                          _title,
                          key: ValueKey(_title),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: c.ink,
                            fontSize: compact
                                ? 19
                                : context.sw < 360
                                ? 23
                                : 27,
                            fontWeight: FontWeight.w900,
                            height: 1.17,
                          ),
                        ),
                      ),
                      Row(
                        children: [
                          Text(
                            '${_local.length} 条回忆',
                            style: TextStyle(
                              color: c.ink2,
                              fontWeight: FontWeight.w600,
                              fontSize: 14,
                              fontFeatures: AppText.tnum,
                            ),
                          ),
                          const SizedBox(width: 10),
                          Flexible(
                            child: AppPillDropdown<MediaFilter>(
                              tooltip: '筛选照片和视频',
                              compact: true,
                              highlighted: _filter != MediaFilter.all,
                              label: switch (_filter) {
                                MediaFilter.photo => '图片',
                                MediaFilter.video => '视频',
                                _ => '全部',
                              },
                              onSelected: (v) => _change(_place, v),
                              options: [
                                for (final e in entries.entries)
                                  AppMenuOption(
                                    value: e.key,
                                    label: e.value,
                                    icon: switch (e.key) {
                                      MediaFilter.photo => Icons.photo_outlined,
                                      MediaFilter.video =>
                                        Icons.videocam_outlined,
                                      _ => Icons.photo_library_outlined,
                                    },
                                    selected: e.key == _filter,
                                  ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                Transform.rotate(
                  angle: .14,
                  child: SizedBox.square(
                    dimension: side,
                    child: CustomPaint(
                      painter: _SealPainter(ink),
                      child: Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              _seals[region.name] ?? '游',
                              style: TextStyle(
                                fontSize: side * .36,
                                height: 1.06,
                                fontWeight: FontWeight.w900,
                                color: ink,
                              ),
                            ),
                            Text(
                              '${date.year}',
                              style: TextStyle(
                                fontSize: side * .11,
                                fontWeight: FontWeight.bold,
                                letterSpacing: 2,
                                color: ink,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _placeStrip(BuildContext context, bool hasPlaces) {
    final c = context.c;
    final stripKeys = <String?>[
      if (_hasFocus) _focusKey,
      null,
      ..._places.keys,
    ];
    return SizedBox(
      height: 54,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(16, 4, 10, 12),
        child: Row(
          children: [
            if (_shown.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: OutlinedButton.icon(
                  icon: const Icon(Icons.route_rounded, size: 17),
                  label: const Text('旅程'),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: c.accentDeep,
                    side: BorderSide(color: c.accentDeep.withValues(alpha: .5)),
                  ),
                  onPressed: () => Navigator.push<void>(
                    context,
                    MaterialPageRoute(
                      builder: (_) => TripStories(
                        region: widget.region,
                        items: _shown,
                        name: _place == _focusKey
                            ? widget.region.name
                            : _place ?? widget.region.name,
                      ),
                    ),
                  ),
                ),
              ),
            if (hasPlaces)
              for (final name in stripKeys)
                Builder(
                  builder: (ctx) {
                    final selected = name == _place;
                    final label = name == _focusKey
                        ? '当前点位 (${_focusList.length})'
                        : (name ?? '全部');
                    return Semantics(
                      selected: selected,
                      button: true,
                      child: GestureDetector(
                        onTap: () {
                          _change(name, _filter);
                          Scrollable.ensureVisible(
                            ctx,
                            alignment: .5,
                            duration: const Duration(milliseconds: 240),
                            curve: Curves.easeOutCubic,
                          );
                        },
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 180),
                          alignment: Alignment.center,
                          margin: const EdgeInsets.only(right: 7),
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          decoration: BoxDecoration(
                            color: selected
                                ? (context.isDark ? c.accent : c.ink)
                                : c.popover,
                            borderRadius: BorderRadius.circular(22),
                            border: Border.all(
                              color: selected
                                  ? (context.isDark ? c.accent : c.ink)
                                  : c.glassLine,
                            ),
                          ),
                          child: Text(
                            label,
                            style: TextStyle(
                              color: selected
                                  ? (context.isDark ? c.accentText : c.paper)
                                  : c.ink,
                              fontSize: 14,
                              fontWeight: selected
                                  ? FontWeight.w800
                                  : FontWeight.w500,
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                ),
          ],
        ),
      ),
    );
  }

  Widget _empty(BuildContext context) {
    final c = context.c;
    final type = _filter == MediaFilter.video ? '视频' : '照片';
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 58),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.photo_library_outlined, color: c.ink3, size: 38),
              const SizedBox(height: 12),
              Text(
                _local.isEmpty
                    ? '这段旅程已整理完'
                    : '在${_place == _focusKey ? (widget.focusLabel ?? widget.region.name) : (_place ?? widget.region.name)}没有拍下$type',
                textAlign: TextAlign.center,
                style: AppText.sub(c),
              ),
              if (_local.isNotEmpty)
                TextButton(
                  onPressed: () => _change(_place, MediaFilter.all),
                  child: const Text('看看全部回忆'),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _grid(double bottom, {bool hasPlaces = false}) {
    final c = context.c;
    final items = _shown;
    final layout = _layout;
    return LayoutBuilder(
      builder: (context, box) {
        const margin = 15.0;
        final width = (box.maxWidth - margin * 2 - AlbumLayout.gap) / 2;
        return CustomScrollView(
          key: PageStorageKey((_place, _filter)),
          primary: false,
          controller: widget.scroll,
          physics: widget.scroll == null
              ? null
              : const AlwaysScrollableScrollPhysics(
                  parent: ClampingScrollPhysics(),
                ),
          scrollCacheExtent: ScrollCacheExtent.viewport(
            DeviceProfile.lowEnd ? .75 : 1.25,
          ),
          slivers: [
            if (widget.scroll != null) ...[
              SliverToBoxAdapter(child: _header(context, box.maxHeight < 240)),
              if (hasPlaces || items.isNotEmpty)
                SliverToBoxAdapter(child: _placeStrip(context, hasPlaces)),
              if (items.isEmpty)
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: _empty(context),
                ),
            ],
            if (items.isNotEmpty)
              SliverPadding(
                padding: EdgeInsets.fromLTRB(margin, 0, margin, bottom + 110),
                sliver: SliverGrid.builder(
                  gridDelegate: AlbumGridDelegate(layout, items),
                  itemCount: items.length,
                  addAutomaticKeepAlives: false,
                  itemBuilder: (context, index) {
                    if (!_gridReady) {
                      return DecoratedBox(
                        decoration: BoxDecoration(
                          color: c.ink.withValues(alpha: 0.055),
                          borderRadius: BorderRadius.circular(16),
                        ),
                      );
                    }
                    final item = items[index];
                    return Semantics(
                      label: '${item.isVideo ? "视频" : "照片"} ${index + 1}',
                      button: true,
                      child: GestureDetector(
                        onTap: () => Navigator.of(context).push<void>(
                          PreviewRoute(
                            builder: (_) => MediaPager(
                              items: items,
                              initial: index,
                              heroPrefix: 'journey',
                            ),
                          ),
                        ),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(16),
                          child: MediaThumb(
                            item: item,
                            size: DeviceProfile.px(width, cap: 600),
                            heroTag: 'journey-${item.id}',
                            priority: () => layout.priority(index),
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
          ],
        );
      },
    );
  }
}

class _VisitButton extends StatelessWidget {
  const _VisitButton({
    required this.label,
    required this.icon,
    required this.onTap,
  });
  final String label;
  final IconData icon;
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return AnimatedOpacity(
      duration: const Duration(milliseconds: 180),
      opacity: onTap == null ? .4 : 1,
      child: Material(
        color: c.popover.withValues(alpha: 0.98),
        elevation: 6,
        shadowColor: c.shadow.withValues(alpha: 0.45),
        shape: CircleBorder(side: BorderSide(color: c.rim)),
        clipBehavior: Clip.antiAlias,
        child: IconButton(
          tooltip: label,
          onPressed: onTap,
          icon: Icon(icon, size: 22, color: c.ink),
        ),
      ),
    );
  }
}
