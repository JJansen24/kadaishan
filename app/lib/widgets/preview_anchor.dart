import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

/// 缩略图随懒加载列表挂载和回收。只保留在树上的目标，不缓存滚动前的屏幕坐标。
class PreviewAnchor extends SingleChildRenderObjectWidget {
  const PreviewAnchor({super.key, required this.tag, required super.child});
  final Object tag;
  static final _targets = <Object, Set<PreviewAnchorBox>>{};

  static PreviewAnchorBox? find(Object? tag) {
    final boxes = _targets[tag];
    if (boxes == null) return null;
    for (final box in boxes.toList().reversed) {
      if (box.attached && box.hasSize && !box.size.isEmpty) return box;
    }
    return null;
  }

  @override
  PreviewAnchorBox createRenderObject(BuildContext context) =>
      PreviewAnchorBox(tag);
  @override
  void updateRenderObject(BuildContext context, PreviewAnchorBox renderObject) {
    renderObject.tag = tag;
  }
}

class PreviewAnchorBox extends RenderOpacity {
  PreviewAnchorBox(this._tag);
  Object _tag;
  set tag(Object next) {
    if (_tag == next) return;
    if (attached) _remove();
    _tag = next;
    if (attached) _add();
  }

  void _add() => (PreviewAnchor._targets[_tag] ??= {}).add(this);
  void _remove() {
    final boxes = PreviewAnchor._targets[_tag];
    boxes?.remove(this);
    if (boxes != null && boxes.isEmpty) PreviewAnchor._targets.remove(_tag);
    opacity = 1;
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _add();
  }

  @override
  void detach() {
    _remove();
    super.detach();
  }

  Rect? visibleTarget(Rect screen) {
    final rect = MatrixUtils.transformRect(
      getTransformTo(null),
      Offset.zero & size,
    );
    if (rect.isEmpty || !rect.isFinite) return null;
    var visible = screen.intersect(rect);
    for (var node = parent; node != null; node = node.parent) {
      if (node is RenderOffstage && node.offstage) return null;
      if (node is RenderAbstractViewport) {
        visible = visible.intersect(
          MatrixUtils.transformRect(
            node.getTransformTo(null),
            node.paintBounds,
          ),
        );
      }
    }
    return visible.contains(rect.center) ? rect : null;
  }
}
