import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// Keeps the messages on screen in place when a newer one arrives while the
/// user is reading older history. The list is reversed, so a new row at the
/// bottom would otherwise push everything up.
///
/// Rows are identified by a [ValueKey] of type [String].
class ScrollAnchor extends StatefulWidget {
  const ScrollAnchor({
    super.key,
    required this.controller,
    required this.newestId,
    required this.enabled,
    required this.child,
  });

  final ScrollController controller;

  /// Id of the newest row. A change means a row was added at the bottom.
  final String newestId;

  /// False when the new row should be scrolled to instead, as after sending.
  final bool enabled;
  final Widget child;

  @override
  State<ScrollAnchor> createState() => _ScrollAnchorState();
}

class _ScrollAnchorState extends State<ScrollAnchor> {
  @override
  void didUpdateWidget(ScrollAnchor oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.enabled ||
        widget.newestId == oldWidget.newestId ||
        !widget.controller.hasClients ||
        widget.controller.offset <= 0) {
      return;
    }
    // The list has not been laid out with the new row yet.
    final before = _rowOffsets();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !widget.controller.hasClients) return;
      final after = _rowOffsets();
      for (final MapEntry(key: row, value: offset) in before.entries) {
        final moved = after[row];
        if (moved == null) continue;
        if (moved != offset) {
          // Unlike jumpTo, this does not interrupt a drag.
          widget.controller.position.correctBy(moved - offset);
          _viewport()?.markNeedsLayout();
        }
        return;
      }
    });
  }

  /// Distance of every built row from the bottom of the list, by key. Does not
  /// depend on the scroll position, and is safe to read while the list is
  /// being rebuilt.
  Map<String, double> _rowOffsets() {
    final offsets = <String, double>{};
    void visit(Element element) {
      final key = element.widget.key;
      if (key is ValueKey<String>) {
        final offset = _sliverOffset(element.renderObject);
        if (offset != null) offsets[key.value] = offset;
        return;
      }
      element.visitChildren(visit);
    }

    (context as Element).visitChildren(visit);
    return offsets;
  }

  double? _sliverOffset(RenderObject? object) {
    for (var node = object; node != null; node = node.parent) {
      final data = node.parentData;
      if (data is SliverMultiBoxAdaptorParentData) return data.layoutOffset;
    }
    return null;
  }

  RenderObject? _viewport() {
    RenderObject? found;
    void visit(RenderObject object) {
      if (found != null) return;
      if (object is RenderViewportBase) {
        found = object;
        return;
      }
      object.visitChildren(visit);
    }

    final root = context.findRenderObject();
    if (root != null) visit(root);
    return found;
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
