import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../../widgets/drag_dismiss.dart';
import '../../../core/theme/app_theme.dart';
import '../../../data/models/media_item.dart';
import '../../../data/repositories/review_catalog.dart';
import '../../../data/services/review_rules.dart';
import '../../../widgets/app_ui.dart';

enum RuleAction { view, save, remove }

typedef RuleResult = ({ReviewRule rule, RuleAction action});

class RuleEditor extends StatefulWidget {
  const RuleEditor({super.key, required this.data, this.initial});
  final ReviewCatalog data;
  final ReviewRule? initial;
  @override
  State<RuleEditor> createState() => _RuleEditorState();
}

class _RuleEditorState extends State<RuleEditor> {
  late final _name = TextEditingController(text: widget.initial?.name);
  late final _size = TextEditingController(
    text: (widget.initial?.overMB ?? 0) > 0
        ? widget.initial!.overMB.toString()
        : '',
  );
  late final _id =
      widget.initial?.id ?? DateTime.now().microsecondsSinceEpoch.toString();
  late final _types = {...?widget.initial?.filters};
  late String? _album = widget.initial?.album;
  late RulePeriod _period = widget.initial?.period ?? RulePeriod.any;
  final _now = DateTime.now();
  ReviewRule get _rule => ReviewRule(
    id: _id,
    name: _name.text.trim(),
    period: _period,
    filters: Set.of(_types),
    album: _album,
    overMB: int.tryParse(_size.text) ?? 0,
  );
  late ReviewBucket _results = _rule.match(widget.data, _now);

  void _update(VoidCallback change) => setState(() {
    change();
    _results = _rule.match(widget.data, _now);
  });

  @override
  void dispose() {
    _size.dispose();
    _name.dispose();
    super.dispose();
  }

  Future<void> _chooseAlbum() async {
    FocusScope.of(context).unfocus();
    final chosen = await showAppSheet<String>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      shape: context.c.sheetShape(26),
      builder: (ctx) {
        final data = widget.data;
        return _AlbumPicker(data: data, selected: _album);
      },
    );
    if (!mounted || chosen == null) return;
    _update(() => _album = chosen.isEmpty ? null : chosen);
  }

  void _finish(RuleAction action) =>
      Navigator.pop<RuleResult>(context, (rule: _rule, action: action));

  Future<void> _remove() async {
    final ok = await showAppConfirmDialog(
      context: context,
      title: '删除这条规则？',
      message: '只移除快捷入口，照片、视频和整理记录都会保留。',
      confirmLabel: '删除规则',
      destructive: true,
    );
    if (mounted && ok == true) _finish(RuleAction.remove);
  }

  Widget _label(String text) => Padding(
    padding: const EdgeInsets.only(top: 18, bottom: 9),
    child: Text(
      text,
      style: TextStyle(
        color: context.c.ink,
        fontWeight: FontWeight.w600,
        fontSize: 15,
      ),
    ),
  );
  Widget _chip(String text, bool selected, VoidCallback tap) {
    final c = context.c;
    return ChoiceChip(
      label: Text(text),
      selected: selected,
      onSelected: (_) => tap(),
      showCheckmark: false,
      shape: const StadiumBorder(),
      side: BorderSide(color: selected ? c.accent : c.glassLine),
      backgroundColor: c.glass,
      selectedColor: c.accent.withValues(alpha: .24),
      labelStyle: TextStyle(
        fontSize: 14,
        color: selected ? c.accentDeep : c.ink,
        fontWeight: selected ? FontWeight.w700 : FontWeight.w400,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final editing = widget.initial != null;
    final missing = _album != null && !widget.data.albums.containsKey(_album);
    return Scaffold(
      backgroundColor: c.paper,
      appBar: AppBar(
        title: Text(editing ? '编辑规则' : '新建规则', style: AppText.h1Small(c)),
        actions: [
          if (editing)
            IconButton(
              onPressed: _remove,
              tooltip: '删除规则',
              icon: Icon(Icons.delete_outline_rounded, color: c.danger),
            ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: ListView(
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 18),
                children: [
                  if (!editing)
                    Wrap(
                      spacing: 8,
                      children: [
                        ActionChip(
                          avatar: const Icon(Icons.movie_outlined, size: 17),
                          label: const Text('大视频'),
                          onPressed: () => _update(() {
                            _types
                              ..clear()
                              ..add(MediaFilter.video);
                            _period = RulePeriod.any;
                            _size.text = '100';
                          }),
                        ),
                        ActionChip(
                          avatar: const Icon(
                            Icons.screenshot_rounded,
                            size: 17,
                          ),
                          label: const Text('半年前截图和录屏'),
                          onPressed: () => _update(() {
                            _types
                              ..clear()
                              ..addAll([
                                MediaFilter.screenshot,
                                MediaFilter.recording,
                              ]);
                            _period = RulePeriod.older180;
                            _size.clear();
                          }),
                        ),
                      ],
                    ),
                  TextField(
                    controller: _name,
                    maxLength: 24,
                    decoration: const InputDecoration(
                      labelText: '规则名称（选填）',
                      hintText: '例如，微信里的旧截图',
                      counterText: '',
                    ),
                  ),
                  const SizedBox(height: 14),
                  ListTile(
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(18),
                    ),
                    tileColor: c.glass,
                    leading: Icon(Icons.folder_outlined, color: c.positive),
                    title: Text(
                      _album == null
                          ? '全部相簿'
                          : widget.data.albums[_album]?.title ?? '相簿不可用，请重新选择',
                    ),
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap: _chooseAlbum,
                  ),
                  _label('媒体类型 · 可多选'),
                  Wrap(
                    spacing: 8,
                    runSpacing: 2,
                    children: [
                      _chip('不限', _types.isEmpty, () => _update(_types.clear)),
                      for (final f in ReviewRule.types)
                        _chip(
                          f.label,
                          _types.contains(f),
                          () => _update(() {
                            if (!_types.remove(f)) {
                              if (f == MediaFilter.photo) {
                                _types.removeAll([
                                  MediaFilter.screenshot,
                                  MediaFilter.gif,
                                  MediaFilter.selfie,
                                ]);
                              }
                              if (f == MediaFilter.video) {
                                _types.remove(MediaFilter.recording);
                              }
                              if (f == MediaFilter.recording) {
                                _types.remove(MediaFilter.video);
                              }
                              if ([
                                MediaFilter.screenshot,
                                MediaFilter.gif,
                                MediaFilter.selfie,
                              ].contains(f)) {
                                _types.remove(MediaFilter.photo);
                              }
                              _types.add(f);
                            }
                          }),
                        ),
                    ],
                  ),
                  _label('拍摄时间'),
                  Wrap(
                    spacing: 8,
                    runSpacing: 2,
                    children: [
                      for (final p in RulePeriod.values)
                        _chip(
                          p.label,
                          p == _period,
                          () => _update(() => _period = p),
                        ),
                    ],
                  ),
                  _label('文件大小'),
                  TextField(
                    controller: _size,
                    keyboardType: TextInputType.number,
                    inputFormatters: [
                      FilteringTextInputFormatter.digitsOnly,
                      LengthLimitingTextInputFormatter(6),
                    ],
                    onChanged: (_) => _update(() {}),
                    decoration: const InputDecoration(
                      prefixText: '超过  ',
                      hintText: '留空不限',
                      suffixText: 'MB',
                    ),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    children: [
                      for (final n in [0, 10, 50, 100, 200])
                        _chip(
                          n == 0 ? '不限' : '$n MB',
                          _rule.overMB == n,
                          () => _update(() => _size.text = n == 0 ? '' : '$n'),
                        ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Text(
                    '不同条件同时满足才会列出。已看、收藏、受保护相簿和待删项目自动跳过。',
                    style: AppText.sub(c),
                  ),
                ],
              ),
            ),
            Material(
              color: c.sheet,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 10),
                child: Column(
                  children: [
                    Text(
                      _results.total == 0
                          ? '暂时没有匹配项，可以保存后再看'
                          : '符合条件 ${_results.total} 项 · ${formatBytes(_results.bytes)}',
                      style: TextStyle(
                        color: c.ink,
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton(
                            onPressed: _results.total == 0
                                ? null
                                : () => _finish(RuleAction.view),
                            child: const Text('仅本次查看'),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: FilledButton(
                            onPressed: missing
                                ? null
                                : () => _finish(RuleAction.save),
                            child: Text(editing ? '保存修改' : '保存规则'),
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
    );
  }
}

class _AlbumPicker extends StatefulWidget {
  const _AlbumPicker({required this.data, required this.selected});
  final ReviewCatalog data;
  final String? selected;
  @override
  State<_AlbumPicker> createState() => _AlbumPickerState();
}

class _AlbumPickerState extends State<_AlbumPicker> {
  String query = '';
  @override
  Widget build(BuildContext ctx) {
    final albums = widget.data.findAlbums(query);
    return FractionallySizedBox(
      heightFactor: .8,
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          18,
          18,
          18,
          MediaQuery.viewInsetsOf(ctx).bottom,
        ),
        child: Column(
          children: [
            TextField(
              decoration: const InputDecoration(
                hintText: '搜索相簿',
                prefixIcon: Icon(Icons.search_rounded),
              ),
              onChanged: (v) => setState(() => query = v),
            ),
            Expanded(
              child: ListView.builder(
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                itemCount: albums.length + 1,
                itemBuilder: (_, i) {
                  final item = i == 0 ? null : albums[i - 1];
                  return ListTile(
                    title: Text(item?.value.title ?? '全部相簿'),
                    subtitle: item == null
                        ? null
                        : Text('${item.value.entries.length} 项待整理'),
                    trailing: item?.key == widget.selected
                        ? Icon(Icons.check_rounded, color: ctx.c.positive)
                        : null,
                    onTap: () => Navigator.pop(ctx, item?.key ?? ''),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
