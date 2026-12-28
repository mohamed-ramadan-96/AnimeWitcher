import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
// [ScrollDirection] is defined in the rendering layer and is not re-exported
// by material.dart, so it must be imported explicitly.
import 'package:flutter/rendering.dart'
    show RenderBox, ScrollCacheExtent, ScrollDirection;
import 'package:flutter/services.dart';

import '../../core/utils/responsive_breakpoints.dart';
import 'tv_side_rail_entry.dart';

/// Marks a rail's subtree so a page-level D-pad coordinator (Home) can
/// treat the whole rail as one row instead of guessing from card rects,
/// which also contain nested stops such as a news card's icon actions.
class PagedRailFocusScopeNode extends FocusNode {
  PagedRailFocusScopeNode()
    : super(
        debugLabel: 'paged rail',
        canRequestFocus: false,
        skipTraversal: true,
      );
}

/// A horizontal list whose cards snap into view whenever the user lifts
/// their finger.
///
/// Drop-in replacement for [ListView.builder] (uniform stride) and
/// [ListView.separated] (separator stride). Once a drag ends, the rail
/// computes the nearest card extent and animates the list so that card's
/// leading edge aligns with the viewport's content padding.
///
/// Pass [itemExtent] = cardWidth + trailingGap so the snap unit matches the
/// natural stride of the underlying ListView. When [separatorBuilder] is
/// provided, [itemExtent] must still equal cardWidth + sepWidth; this widget
/// does not auto-measure separators.
class PagedRail extends StatefulWidget {
  /// Width of every card including its trailing gap. Snaps to multiples of
  /// this value.
  final double itemExtent;

  /// Total item count. Standard [ListView] semantic.
  final int itemCount;

  /// Builder for each card.
  final IndexedWidgetBuilder itemBuilder;

  /// Locate an existing keyed item after a reorder, excluding separators.
  final ChildIndexGetter? findItemIndexCallback;

  /// Builder for separators between cards. Pass null for a uniform list.
  final IndexedWidgetBuilder? separatorBuilder;

  /// Padding applied to the scrollable content. Snaps respect padding by
  /// clamping to [ScrollMetrics.minScrollExtent].
  final EdgeInsets padding;

  /// External controller (lets parents drive the rail from header arrows).
  final ScrollController? controller;

  /// Physics for the underlying scroll view. Defaults to
  /// [BouncingScrollPhysics] for a natural iOS/Android feel.
  final ScrollPhysics? physics;

  /// Whether the list is reversed (useful for RTL datasets).
  final bool reverse;

  /// Clipping of the underlying scroll view. Defaults to [Clip.hardEdge];
  /// pass [Clip.none] when cards paint shadows or hover effects that must
  /// bleed outside the viewport bounds.
  final Clip clipBehavior;

  /// Logical pixels of items to build ahead of each viewport edge.
  final double cacheExtent;

  /// Duration of the snap-back animation after a drag release.
  final Duration snapDuration;

  /// Curve of the snap-back animation.
  final Curve snapCurve;

  const PagedRail({
    super.key,
    required this.itemExtent,
    required this.itemCount,
    required this.itemBuilder,
    this.findItemIndexCallback,
    this.separatorBuilder,
    this.padding = EdgeInsets.zero,
    this.controller,
    this.physics = const BouncingScrollPhysics(),
    this.reverse = false,
    this.clipBehavior = Clip.hardEdge,
    this.cacheExtent = 1200,
    this.snapDuration = const Duration(milliseconds: 280),
    this.snapCurve = Curves.easeOutCubic,
  });

  @override
  State<PagedRail> createState() => _PagedRailState();
}

class _PagedRailState extends State<PagedRail> {
  late ScrollController _controller;
  final _focusScopeNode = PagedRailFocusScopeNode();

  // Captured in build, where inherited lookups are legal, for key handling.
  bool _isTv = false;
  bool _isRtl = false;
  bool _revealInFlight = false;

  /// True while a programmatic snap-back animation is in flight. Without
  /// this flag, the snap-back would trigger another snap-back (because
  /// [UserScrollNotification.direction] becomes idle on completion) and
  /// we'd recurse forever.
  bool _snapping = false;
  int? _dragPointer;

  @override
  void initState() {
    super.initState();
    _controller = widget.controller ?? ScrollController();
  }

  @override
  void didUpdateWidget(PagedRail oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.controller != oldWidget.controller) {
      if (oldWidget.controller == null) _controller.dispose();
      _controller = widget.controller ?? ScrollController();
    }
  }

  @override
  void dispose() {
    _focusScopeNode.dispose();
    if (widget.controller == null) _controller.dispose();
    super.dispose();
  }

  Rect? _nodeRect(FocusNode node) {
    final renderObject = node.context?.findRenderObject();
    if (renderObject is RenderBox && renderObject.hasSize) {
      return renderObject.localToGlobal(Offset.zero) & renderObject.size;
    }
    return null;
  }

  /// The rail's focusable stops in reading order. A card that contains
  /// smaller stops (a news card's icon actions) comes first, then its
  /// contained stops in reading direction, then the next card — so
  /// Left/Right walk stop by stop and never jump to another row, which
  /// geometric traversal did whenever a cached off-screen card or a
  /// nested icon happened to line up better.
  List<FocusNode> _focusSequence() {
    final candidates = <(FocusNode, Rect)>[];
    for (final node in _focusScopeNode.descendants) {
      if (!node.canRequestFocus || node.skipTraversal) continue;
      final rect = _nodeRect(node);
      if (rect != null && !rect.isEmpty) candidates.add((node, rect));
    }
    double groupCenterX(Rect rect) {
      var centerX = rect.center.dx;
      var bestArea = rect.width * rect.height;
      for (final (_, other) in candidates) {
        final area = other.width * other.height;
        if (area > bestArea && other.contains(rect.center)) {
          bestArea = area;
          centerX = other.center.dx;
        }
      }
      return centerX;
    }

    final decorated = [
      for (final (node, rect) in candidates)
        (node: node, rect: rect, groupX: groupCenterX(rect)),
    ];
    decorated.sort((a, b) {
      final byGroup = _isRtl
          ? b.groupX.compareTo(a.groupX)
          : a.groupX.compareTo(b.groupX);
      if (byGroup != 0) return byGroup;
      // Same card: the card itself (largest) before its contained stops,
      // then contained stops in reading direction.
      final byArea = (b.rect.width * b.rect.height).compareTo(
        a.rect.width * a.rect.height,
      );
      if (byArea != 0) return byArea;
      return _isRtl
          ? b.rect.center.dx.compareTo(a.rect.center.dx)
          : a.rect.center.dx.compareTo(b.rect.center.dx);
    });
    return [for (final entry in decorated) entry.node];
  }

  void _focusRailNode(FocusNode node) {
    node.requestFocus();
    // CardsWrapper centres itself on focus; a plain InkWell card (news)
    // does not, so reveal a stop that is clipped by the rail viewport.
    final rect = _nodeRect(node);
    final railRect = _nodeRect(_focusScopeNode);
    final renderObject = node.context?.findRenderObject();
    if (rect == null ||
        railRect == null ||
        renderObject is! RenderBox ||
        !_controller.hasClients) {
      return;
    }
    if (rect.left < railRect.left - 1 || rect.right > railRect.right + 1) {
      _controller.position.ensureVisible(
        renderObject,
        alignment: 0.5,
        duration: const Duration(milliseconds: 150),
        curve: Curves.easeOutCubic,
      );
    }
  }

  /// The next stop is not built yet (beyond the TV cache extent): scroll
  /// one stride toward it, then step from the still-mounted current stop.
  Future<void> _revealNextStop({
    required FocusNode current,
    required int step,
    required bool revealLeft,
  }) async {
    if (_revealInFlight || !_controller.hasClients) return;
    _revealInFlight = true;
    try {
      final position = _controller.position;
      final axisIsLeft = position.axisDirection == AxisDirection.left;
      final delta = (revealLeft == axisIsLeft ? 1 : -1) * widget.itemExtent;
      final target = (position.pixels + delta).clamp(
        position.minScrollExtent,
        position.maxScrollExtent,
      );
      if ((target - position.pixels).abs() < 1) return;
      await _controller.animateTo(
        target,
        duration: const Duration(milliseconds: 150),
        curve: Curves.easeOutCubic,
      );
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted) return;
      final sequence = _focusSequence();
      final index = sequence.indexOf(current);
      if (index >= 0) {
        final next = index + step;
        if (next >= 0 && next < sequence.length) {
          _focusRailNode(sequence[next]);
        }
      } else if (sequence.isNotEmpty) {
        // The current stop was evicted by the scroll; land on the stop
        // nearest the rail's centre rather than dropping focus.
        final railRect = _nodeRect(_focusScopeNode);
        if (railRect == null) return;
        var best = sequence.first;
        var bestDistance = double.infinity;
        for (final node in sequence) {
          final rect = _nodeRect(node);
          if (rect == null) continue;
          final distance = (rect.center.dx - railRect.center.dx).abs();
          if (distance < bestDistance) {
            bestDistance = distance;
            best = node;
          }
        }
        _focusRailNode(best);
      }
    } finally {
      _revealInFlight = false;
    }
  }

  KeyEventResult _onRailKey(FocusNode _, KeyEvent event) {
    if (!_isTv ||
        (event is! KeyDownEvent && event is! KeyRepeatEvent) ||
        (event.logicalKey != LogicalKeyboardKey.arrowLeft &&
            event.logicalKey != LogicalKeyboardKey.arrowRight)) {
      return KeyEventResult.ignored;
    }
    final primary = FocusManager.instance.primaryFocus;
    if (primary == null) return KeyEventResult.ignored;
    final sequence = _focusSequence();
    final index = sequence.indexOf(primary);
    if (index < 0) return KeyEventResult.ignored;
    final arrowLeft = event.logicalKey == LogicalKeyboardKey.arrowLeft;
    // Reading order runs right-to-left in an RTL rail, so Left advances.
    final step = arrowLeft == _isRtl ? 1 : -1;
    final next = index + step;
    if (next >= 0 && next < sequence.length) {
      _focusRailNode(sequence[next]);
      return KeyEventResult.handled;
    }
    // End of the built stops: reveal the next card if the rail can still
    // scroll that way, otherwise stay put. Either way the key is consumed
    // so focus cannot escape into the row above or below.
    var canReveal = false;
    if (_controller.hasClients) {
      final position = _controller.position;
      final axisIsLeft = position.axisDirection == AxisDirection.left;
      canReveal = arrowLeft == axisIsLeft
          ? position.pixels < position.maxScrollExtent - 1
          : position.pixels > position.minScrollExtent + 1;
      if (canReveal) {
        _revealNextStop(current: primary, step: step, revealLeft: arrowLeft)
            .ignore();
      }
    }
    // At the rail's reading-start edge (rightmost poster in RTL,
    // leftmost in LTR) with nothing left to reveal that way, the arrow
    // toward the TV side rail enters it — the same edge the rail sits
    // on. In dock mode there is no TvSideRailEntry scope, and on a
    // pushed page (details) the shell refuses, so the key stays
    // consumed exactly as before.
    if (!canReveal && step < 0) {
      TvSideRailEntry.tryEnter(context);
    }
    return KeyEventResult.handled;
  }

  void _snapToNearest() {
    if (!_controller.hasClients) return;
    if (_snapping) return;
    if (widget.itemExtent <= 0) return;

    final position = _controller.position;
    final px = position.pixels;
    // The final page is often shorter than one stride. Rounding a completed
    // drag back to the prior card would clip the trailing item's controls.
    if (position.extentAfter < 0.5) return;

    final stride = widget.itemExtent;
    final rawPx = (px / stride).roundToDouble() * stride;
    final clamped = rawPx.clamp(
      position.minScrollExtent,
      position.maxScrollExtent,
    );
    if ((clamped - px).abs() < 0.5) return;

    _snapping = true;
    _controller
        .animateTo(
          clamped,
          duration: widget.snapDuration,
          curve: widget.snapCurve,
        )
        .whenComplete(() {
          if (mounted) _snapping = false;
        });
  }

  bool _onUserScroll(UserScrollNotification notification) {
    if (notification.direction == ScrollDirection.idle) {
      // Defer to post-frame so position is settled by the time we read it.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _snapToNearest();
      });
    }
    return false;
  }

  // Dragging the rail sideways with the mouse held down. The listener is
  // raw rather than a recognizer in the gesture arena, which is what lets a
  // card underneath still take a plain click: a tap is dropped as soon as the
  // pointer travels further than a mouse's hair-thin slop, so a drag scrolls
  // and a click opens.
  void _onPointerDown(PointerDownEvent event) {
    if (event.kind != PointerDeviceKind.mouse ||
        event.buttons & kPrimaryMouseButton == 0) {
      return;
    }
    _dragPointer = event.pointer;
  }

  void _onPointerMove(PointerMoveEvent event) {
    if (_dragPointer != event.pointer ||
        event.buttons & kPrimaryMouseButton == 0 ||
        !_controller.hasClients) {
      return;
    }

    final position = _controller.position;
    final delta = position.axisDirection == AxisDirection.right
        ? -event.delta.dx
        : event.delta.dx;
    final target = (_controller.offset + delta).clamp(
      position.minScrollExtent,
      position.maxScrollExtent,
    );
    if ((target - _controller.offset).abs() >= 0.1) {
      _controller.jumpTo(target);
    }
  }

  void _finishMouseDrag(PointerEvent event) {
    if (_dragPointer != event.pointer) return;
    _dragPointer = null;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _snapToNearest();
    });
  }

  @override
  Widget build(BuildContext context) {
    _isTv = context.isTv;
    _isRtl = Directionality.of(context) == TextDirection.rtl;
    // On TV every built off-screen card is a D-pad focus candidate and a
    // poster decode the 2GB box pays for, so cap how far ahead rails
    // build (callers ask for up to 1200) to one stride past the viewport:
    // the next card is mounted for traversal, and the explicit Left/Right
    // handling scroll-reveals anything further. Phones/desktops keep the
    // caller's extent.
    final cacheExtent = context.isTv
        ? math.min(widget.cacheExtent, widget.itemExtent)
        : widget.cacheExtent;
    final Widget listView = widget.separatorBuilder != null
        ? ListView.separated(
            controller: _controller,
            scrollDirection: Axis.horizontal,
            itemCount: widget.itemCount,
            separatorBuilder: widget.separatorBuilder!,
            findItemIndexCallback: widget.findItemIndexCallback,
            padding: widget.padding,
            physics: widget.physics,
            reverse: widget.reverse,
            clipBehavior: widget.clipBehavior,
            scrollCacheExtent: ScrollCacheExtent.pixels(cacheExtent),
            itemBuilder: widget.itemBuilder,
          )
        : ListView.builder(
            controller: _controller,
            scrollDirection: Axis.horizontal,
            itemCount: widget.itemCount,
            itemExtent: widget.itemExtent,
            findChildIndexCallback: widget.findItemIndexCallback,
            padding: widget.padding,
            physics: widget.physics,
            reverse: widget.reverse,
            clipBehavior: widget.clipBehavior,
            scrollCacheExtent: ScrollCacheExtent.pixels(cacheExtent),
            itemBuilder: widget.itemBuilder,
          );

    return Focus(
      focusNode: _focusScopeNode,
      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: _onRailKey,
      child: Listener(
        behavior: HitTestBehavior.translucent,
        onPointerDown: _onPointerDown,
        onPointerMove: _onPointerMove,
        onPointerUp: _finishMouseDrag,
        onPointerCancel: _finishMouseDrag,
        child: NotificationListener<UserScrollNotification>(
          onNotification: _onUserScroll,
          child: listView,
        ),
      ),
    );
  }
}
