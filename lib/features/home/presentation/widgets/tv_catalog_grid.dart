import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'tv_focus_info_panel.dart';

/// TV replacement for the shared catalogue grid on view-all pages.
///
/// The shared delegate treats a 960dp TV as a handset in landscape and
/// pins seven small columns; a remote also needs deterministic
/// row-by-row traversal instead of geometric guessing between cached
/// cells. This grid fixes the column count the caller asks for, walks
/// Left/Right within a row (never wrapping into the next), Up/Down by
/// exactly one row, grows the focused card (via CardsWrapper's TV
/// focus scale) and feeds the fixed info panel. Phones never build it:
/// callers gate on `context.isTv` and keep the shared grid otherwise.
class TvCatalogGrid extends StatefulWidget {
  const TvCatalogGrid({
    super.key,
    required this.itemCount,
    required this.itemBuilder,
    required this.columns,
    required this.childAspectRatio,
    this.scrollController,
    this.topInset = 0,
    this.footerCount = 0,
    this.footerBuilder,
  });

  final int itemCount;
  final IndexedWidgetBuilder itemBuilder;
  final int columns;
  final double childAspectRatio;
  final ScrollController? scrollController;

  /// Header offset the grid content starts below (see CatalogPage).
  final double topInset;

  /// Trailing non-card cells (loading shimmer, retry), never focus
  /// targets of the row walk except a focusable retry.
  final int footerCount;
  final IndexedWidgetBuilder? footerBuilder;

  static const double horizontalPadding = 48;
  static const double spacing = 16;

  @override
  State<TvCatalogGrid> createState() => _TvCatalogGridState();
}

class _TvCatalogGridState extends State<TvCatalogGrid> {
  final _scopeNode = FocusNode(
    debugLabel: 'tv catalog grid',
    canRequestFocus: false,
    skipTraversal: true,
  );
  final _infoNotifier = ValueNotifier<TvCardInfo?>(null);

  /// Wrapper node per built index. The wrapper itself is not a stop;
  /// its focusable descendant (the card) is.
  final _itemNodes = <int, FocusNode>{};
  bool _isRtl = true;
  bool _entryFocusDone = false;
  bool _revealInFlight = false;

  @override
  void dispose() {
    _scopeNode.dispose();
    _infoNotifier.dispose();
    super.dispose();
  }

  int? _focusedIndex() {
    for (final entry in _itemNodes.entries) {
      if (entry.value.hasFocus) return entry.key;
    }
    return null;
  }

  FocusNode? _cardNode(int index) {
    final wrapper = _itemNodes[index];
    if (wrapper == null) return null;
    for (final node in wrapper.descendants) {
      if (node.canRequestFocus && !node.skipTraversal) return node;
    }
    return null;
  }

  void _focusCard(int index) {
    final node = _cardNode(index);
    if (node == null) return;
    node.requestFocus();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || node.context == null) return;
      // Keep the focused row above the info panel and dock.
      Scrollable.ensureVisible(
        node.context!,
        alignment: 0.35,
        duration: const Duration(milliseconds: 150),
        curve: Curves.easeOutCubic,
      );
    });
  }

  /// Moves to [target], stepping further by [delta] past cells with no
  /// focusable card (e.g. the current-work tile in franchise lists) and
  /// scroll-revealing a row that is not built yet.
  Future<void> _moveTo(int target, int delta) async {
    final total = widget.itemCount + widget.footerCount;
    var index = target;
    while (index >= 0 && index < total) {
      if (_itemNodes.containsKey(index)) {
        if (_cardNode(index) != null) {
          _focusCard(index);
          return;
        }
        index += delta;
        continue;
      }
      // Not built: scroll one row toward it and retry from the new
      // layout, instead of letting geometric traversal jump elsewhere.
      final controller = widget.scrollController;
      if (_revealInFlight || controller == null || !controller.hasClients) {
        return;
      }
      _revealInFlight = true;
      try {
        final position = controller.position;
        final rowExtent = _rowExtent();
        final step = (delta > 0 ? 1 : -1) * rowExtent;
        final destination = (position.pixels + step).clamp(
          position.minScrollExtent,
          position.maxScrollExtent,
        );
        if ((destination - position.pixels).abs() < 1) return;
        await controller.animateTo(
          destination,
          duration: const Duration(milliseconds: 150),
          curve: Curves.easeOutCubic,
        );
        await WidgetsBinding.instance.endOfFrame;
        if (!mounted) return;
      } finally {
        _revealInFlight = false;
      }
      // Retry the same target now that the row should be built; the
      // loop re-checks focusability and bounds.
      if (!_itemNodes.containsKey(index)) return;
    }
  }

  double _rowExtent() {
    for (final node in _itemNodes.values) {
      final renderObject = node.context?.findRenderObject();
      if (renderObject is RenderBox && renderObject.hasSize) {
        return renderObject.size.height + TvCatalogGrid.spacing;
      }
    }
    return 300;
  }

  KeyEventResult _onGridKey(FocusNode _, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final index = _focusedIndex();
    if (index == null) return KeyEventResult.ignored;
    final columns = widget.columns;
    final total = widget.itemCount + widget.footerCount;
    switch (event.logicalKey) {
      case LogicalKeyboardKey.arrowLeft:
      case LogicalKeyboardKey.arrowRight:
        final arrowLeft = event.logicalKey == LogicalKeyboardKey.arrowLeft;
        // Reading order runs right-to-left in RTL, so Left advances.
        final step = arrowLeft == _isRtl ? 1 : -1;
        final column = index % columns;
        final nextColumn = column + step;
        // Row ends are walls: never wrap into the row above/below.
        if (nextColumn >= 0 && nextColumn < columns) {
          final target = index + step;
          if (target >= 0 && target < total) {
            _moveTo(target, step).ignore();
          }
        }
        return KeyEventResult.handled;
      case LogicalKeyboardKey.arrowDown:
        final target = index + columns;
        if (target < total) {
          _moveTo(target, columns).ignore();
        } else if (index ~/ columns < (total - 1) ~/ columns) {
          // Partial last row: land on its final card rather than
          // staying put with cards still below.
          _moveTo(total - 1, -1).ignore();
        }
        return KeyEventResult.handled;
      case LogicalKeyboardKey.arrowUp:
        final target = index - columns;
        if (target >= 0) {
          _moveTo(target, -columns).ignore();
        } else {
          // First row: Up leaves the grid for the page header (back).
          FocusManager.instance.primaryFocus?.focusInDirection(
            TraversalDirection.up,
          );
        }
        return KeyEventResult.handled;
      default:
        return KeyEventResult.ignored;
    }
  }

  /// Landing spot when the page first becomes visible: the first card,
  /// not the header back button (which TvEntryFocus would otherwise
  /// pick) and not wherever focus was on the page underneath. Runs
  /// once per grid mount, so returning from a details page keeps the
  /// restored card and later page loads never steal focus back.
  void _maybeEntryFocus() {
    if (_entryFocusDone || widget.itemCount == 0) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _entryFocusDone) return;
      if (ModalRoute.of(context)?.isCurrent == false) return;
      final primary = FocusManager.instance.primaryFocus;
      if (primary != null && _scopeNode.descendants.contains(primary)) {
        _entryFocusDone = true;
        return;
      }
      for (var index = 0; index < widget.itemCount; index++) {
        if (_cardNode(index) != null) {
          _entryFocusDone = true;
          _focusCard(index);
          return;
        }
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    _isRtl = Directionality.of(context) == TextDirection.rtl;
    _maybeEntryFocus();
    final total = widget.itemCount + widget.footerCount;
    return TvFocusInfoScope(
      notifier: _infoNotifier,
      child: Stack(
        children: [
          Focus(
            focusNode: _scopeNode,
            canRequestFocus: false,
            skipTraversal: true,
            onKeyEvent: _onGridKey,
            child: GridView.builder(
              controller: widget.scrollController,
              // One row of cache past the viewport: enough for the
              // next D-pad step, without decoding a wall of posters
              // on a 2GB TV.
              cacheExtent: 320,
              padding: EdgeInsets.fromLTRB(
                TvCatalogGrid.horizontalPadding,
                widget.topInset + 16,
                TvCatalogGrid.horizontalPadding,
                TvFocusInfoPanel.reservedHeight,
              ),
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: widget.columns,
                childAspectRatio: widget.childAspectRatio,
                crossAxisSpacing: TvCatalogGrid.spacing,
                mainAxisSpacing: TvCatalogGrid.spacing,
              ),
              itemCount: total,
              itemBuilder: (context, index) {
                final child = index < widget.itemCount
                    ? widget.itemBuilder(context, index)
                    : widget.footerBuilder?.call(
                            context,
                            index - widget.itemCount,
                          ) ??
                          const SizedBox.shrink();
                return _TvGridItem(
                  index: index,
                  register: (node) => _itemNodes[index] = node,
                  unregister: (node) {
                    if (identical(_itemNodes[index], node)) {
                      _itemNodes.remove(index);
                    }
                  },
                  child: child,
                );
              },
            ),
          ),
          Positioned(
            left: TvCatalogGrid.horizontalPadding,
            right: TvCatalogGrid.horizontalPadding,
            bottom: TvFocusInfoPanel.bottomOffset,
            child: TvFocusInfoPanel(notifier: _infoNotifier),
          ),
        ],
      ),
    );
  }
}

class _TvGridItem extends StatefulWidget {
  const _TvGridItem({
    required this.index,
    required this.register,
    required this.unregister,
    required this.child,
  });

  final int index;
  final ValueChanged<FocusNode> register;
  final ValueChanged<FocusNode> unregister;
  final Widget child;

  @override
  State<_TvGridItem> createState() => _TvGridItemState();
}

class _TvGridItemState extends State<_TvGridItem> {
  final _node = FocusNode(
    debugLabel: 'tv grid item',
    canRequestFocus: false,
    skipTraversal: true,
  );

  @override
  void initState() {
    super.initState();
    widget.register(_node);
  }

  @override
  void didUpdateWidget(covariant _TvGridItem oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.index != widget.index) {
      oldWidget.unregister(_node);
      widget.register(_node);
    }
  }

  @override
  void dispose() {
    widget.unregister(_node);
    _node.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Focus(
    focusNode: _node,
    canRequestFocus: false,
    skipTraversal: true,
    includeSemantics: false,
    child: widget.child,
  );
}

/// Column count for TV catalogue grids: large cards, five across for
/// portrait posters and three for landscape artwork at 960dp, scaling
/// gently with wider logical viewports instead of multiplying columns.
int tvCatalogColumns(BuildContext context, {required bool isPortrait}) {
  final width = MediaQuery.sizeOf(context).width;
  final targetCardWidth = isPortrait ? 165.0 : 280.0;
  final usable = width - TvCatalogGrid.horizontalPadding * 2;
  final columns = ((usable + TvCatalogGrid.spacing) /
          (targetCardWidth + TvCatalogGrid.spacing))
      .floor();
  return math.max(2, math.min(isPortrait ? 6 : 4, columns));
}
