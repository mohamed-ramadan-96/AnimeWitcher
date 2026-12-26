/// TV focus chrome and D-pad traversal for the anime details page.
///
/// The page is one long scroll of unlike sections — hero actions, genre
/// chips, episode controls, episode rows, info, news, extra tabs, comments
/// — and Flutter's geometric directional traversal does not walk it in
/// visual order: a Down press can leap over the episodes header and its
/// controls and land near the bottom, and the hero pills' only focus cue
/// was a faint overlay wash that disappears on their filled/glass fills.
///
/// [DetailsTvFocusRing] gives every focusable the same unmistakable cue the
/// home cards use (3px ring + tint), and [DetailsTvTraversal] walks the
/// page row by row, mirroring the home screen's deterministic sequence:
/// Down/Up move between visual rows, Left/Right walk the stops inside a
/// row without escaping it, and a row that is not built yet (the inner
/// episode list of a long series, a horizontal chip strip) is revealed by
/// scrolling its own scrollable instead of being skipped.
///
/// Both are inert off TV: the ring only paints under the directional
/// navigation heuristic the cards already use, and traversal only handles
/// keys when [DetailsTvTraversal.enabled] (the leanback device profile).
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../../../core/providers/device_info_provider.dart';

/// Paints the TV focus ring around [child] while a descendant holds focus.
///
/// The wrapper itself is a passive observer (never a traversal stop), so
/// wrapping a button does not add a second stop on the same rect, and it
/// never changes layout.
///
/// The ring is a double outline drawn *outside* the child's bounds: a
/// white outer line and a black inner line. A single themed ring inside
/// the bounds proved invisible on the hero actions — `onPrimary` (near
/// black) on the filled yellow Play pill reads as the pill's own edge
/// against the dark backdrop, and the accent ring on the dark glass
/// Add-to-list pill is swallowed by the glass fill. White-on-dark and
/// black-on-yellow cannot both vanish: on the yellow fill the black line
/// and the white halo read, on dark glass the white halo reads, and on a
/// light surface the black line reads. [ringColor] is kept for call-site
/// compatibility but no longer decides visibility.
class DetailsTvFocusRing extends ConsumerStatefulWidget {
  const DetailsTvFocusRing({
    super.key,
    required this.borderRadius,
    this.ringColor,
    this.scaleOnFocus = false,
    required this.child,
  });

  final BorderRadius borderRadius;
  final Color? ringColor;

  /// Grow the child slightly while focused (hero actions). A paint-only
  /// transform: layout and traversal rects do not move.
  final bool scaleOnFocus;
  final Widget child;

  @override
  ConsumerState<DetailsTvFocusRing> createState() =>
      _DetailsTvFocusRingState();
}

class _DetailsTvFocusRingState extends ConsumerState<DetailsTvFocusRing> {
  // Own node + hasFocus listener: hasFocus is true while any descendant
  // holds primary focus, which is exactly the passive-observer semantics
  // the ring needs, independent of Focus.onFocusChange delivery details.
  final FocusNode _node = FocusNode(
    canRequestFocus: false,
    skipTraversal: true,
  );
  bool _focused = false;

  @override
  void initState() {
    super.initState();
    _node.addListener(_syncFocus);
  }

  void _syncFocus() {
    final focused = _node.hasFocus;
    if (focused != _focused && mounted) {
      setState(() => _focused = focused);
    }
  }

  @override
  void dispose() {
    _node.removeListener(_syncFocus);
    _node.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Gate on the real leanback device profile, NOT the context.isTv
    // heuristic (directional navigation mode / zero top padding): on the
    // user's Haier TV that heuristic is false while leanback is true, so
    // traversal (profile-gated) moved focus but the ring never painted.
    final isTv = ref.watch(
      deviceProfileProvider.select(
        (state) => state.asData?.value.isTv ?? false,
      ),
    );
    final show = _focused && isTv;
    Widget child = widget.child;
    if (widget.scaleOnFocus) {
      child = AnimatedScale(
        scale: show ? 1.05 : 1.0,
        duration: const Duration(milliseconds: 140),
        curve: Curves.easeOutCubic,
        child: child,
      );
    }
    final corner = widget.borderRadius.topLeft.x;
    final stack = Stack(
        // Passthrough on TV: the child receives the slot's constraints
        // directly, so a control in a tight/expanded slot fills it and
        // the ring spans exactly the visible control. The default loose
        // fit loosened tight slots, leaving the control intrinsic-sized
        // at the start edge with empty slot space beside it — the ring
        // then either spanned the empty space or, shrink-wrapped onto
        // the control, turned that space into an uneven gap in the row.
        // Slots are sized to their control instead (see the hero row).
        fit: isTv ? StackFit.passthrough : StackFit.loose,
        clipBehavior: Clip.none,
        children: [
          child,
          if (show) ...[
            Positioned.fill(
              left: -6,
              top: -6,
              right: -6,
              bottom: -6,
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(corner + 6),
                    border: Border.all(color: Colors.white, width: 3.5),
                  ),
                ),
              ),
            ),
            Positioned.fill(
              left: -2.5,
              top: -2.5,
              right: -2.5,
              bottom: -2.5,
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(corner + 2.5),
                    border: Border.all(color: Colors.black, width: 3),
                  ),
                ),
              ),
            ),
          ],
        ],
    );
    return Focus(
      focusNode: _node,
      canRequestFocus: false,
      skipTraversal: true,
      includeSemantics: false,
      // Plain Stack + bordered boxes outside the child's bounds: no
      // painter, no clip, nothing that can cover or hide the child.
      // White outer line reads on dark glass/backdrop, black inner line
      // reads on the yellow fill; both cannot vanish at once.
      child: stack,
    );
  }
}

/// One focusable stop, in page-content coordinates.
class _DetailsStop {
  const _DetailsStop({
    required this.node,
    required this.rect,
    required this.bandTop,
    required this.bandBottom,
    required this.pinnedTop,
  });

  final FocusNode node;

  /// Global rect at collection time (for horizontal order and visibility).
  final Rect rect;

  /// Vertical band in content coordinates: the global top plus the page
  /// scroll offset, so rows keep their order wherever the page is scrolled.
  /// The fixed back/report row is pinned above everything and the episode
  /// selection dock below everything, wherever the page currently sits.
  final double bandTop;
  final double bandBottom;
  final bool pinnedTop;

  double get centerX => rect.center.dx;
  double get area => rect.width * rect.height;
}

/// A visual row of stops whose vertical bands overlap.
class _DetailsRow {
  _DetailsRow(_DetailsStop stop)
    : stops = [stop],
      top = stop.bandTop,
      bottom = stop.bandBottom;

  final List<_DetailsStop> stops;
  double top;
  double bottom;

  bool get pinnedTop => stops.first.pinnedTop;

  bool overlaps(_DetailsStop stop) {
    final overlap =
        (bottom < stop.bandBottom ? bottom : stop.bandBottom) -
        (top > stop.bandTop ? top : stop.bandTop);
    if (overlap <= 0) return false;
    final stopHeight = stop.bandBottom - stop.bandTop;
    final rowHeight = bottom - top;
    final smaller = stopHeight < rowHeight ? stopHeight : rowHeight;
    // A stop nested inside a taller one (an episode card's download chip
    // inside the card body) belongs to the card's row; two stacked rows
    // that merely touch at an edge do not merge.
    return overlap > smaller * 0.35;
  }

  void add(_DetailsStop stop) {
    stops.add(stop);
    if (stop.bandTop < top) top = stop.bandTop;
    if (stop.bandBottom > bottom) bottom = stop.bandBottom;
  }
}

/// Deterministic D-pad traversal + entry focus for the details page.
///
/// Entry focus lands on [entryFocusNode] (the hero Watch pill) once
/// [entryReady] — the pill is disabled until the episode catalog lands, and
/// a plain `autofocus` never re-fires when it enables, which left focus on
/// the route scope or the back button. Until then the first hero action
/// holds focus so the remote always has a visible stop; if the viewer has
/// already moved by the time the catalog lands, focus is left where it is.
class DetailsTvTraversal extends StatefulWidget {
  const DetailsTvTraversal({
    super.key,
    required this.enabled,
    required this.scrollController,
    required this.entryFocusNode,
    required this.entryReady,
    required this.entryKey,
    required this.child,
  });

  /// Android TV (leanback profile). Off TV this is a pass-through.
  final bool enabled;

  /// The page scroll view's controller, for content coordinates and for
  /// revealing rows that are not built yet.
  final ScrollController scrollController;

  /// The hero Watch pill's focus node.
  final FocusNode entryFocusNode;

  /// The episode catalog has settled (loaded or failed), so the entry pill
  /// is either enabled or never will be for this title.
  final bool entryReady;

  /// Identity of the title on show; a change re-arms entry focus.
  final Object entryKey;

  final Widget child;

  @override
  State<DetailsTvTraversal> createState() => DetailsTvTraversalState();
}

class DetailsTvTraversalState extends State<DetailsTvTraversal> {
  final _scopeNode = FocusNode(
    debugLabel: 'details TV traversal',
    canRequestFocus: false,
    skipTraversal: true,
  );

  bool _entrySettled = false;
  bool _entryScheduled = false;
  FocusNode? _placedNode;
  bool _navInFlight = false;

  @override
  void initState() {
    super.initState();
    _scheduleEntry();
  }

  @override
  void didUpdateWidget(covariant DetailsTvTraversal oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.entryKey != widget.entryKey) {
      _entrySettled = false;
      _placedNode = null;
    }
    if (!_entrySettled) _scheduleEntry();
  }

  @override
  void dispose() {
    _scopeNode.dispose();
    super.dispose();
  }

  // ---------------------------------------------------------------------
  // Entry focus
  // ---------------------------------------------------------------------

  void _scheduleEntry() {
    if (_entryScheduled || _entrySettled) return;
    _entryScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _entryScheduled = false;
      if (mounted) _tryEntry();
    });
  }

  void _tryEntry() {
    if (!widget.enabled || _entrySettled) return;
    // A dialog or pushed page over the details keeps the focus; entry is
    // retried on the next rebuild, and returning restores focus inside.
    if (ModalRoute.of(context)?.isCurrent == false) return;
    final primary = FocusManager.instance.primaryFocus;
    final inside =
        primary != null && _scopeNode.descendants.contains(primary);
    if (inside && primary != _placedNode) {
      // The viewer (or focus restoration) already chose a stop.
      _entrySettled = true;
      return;
    }
    if (widget.entryReady) {
      _entrySettled = true;
      if (widget.entryFocusNode.canRequestFocus &&
          widget.entryFocusNode.context != null) {
        widget.entryFocusNode.requestFocus();
        return;
      }
      // No playable episodes: the placed hero action stays the landing
      // spot instead of leaving focus on the route scope.
      if (inside) return;
    }
    if (_placedNode != null && inside) return;
    final fallback = _entryFallbackStop();
    if (fallback != null) {
      _placedNode = fallback.node;
      fallback.node.requestFocus();
    }
  }

  /// First stop of the first content row (the hero actions), in reading
  /// order — Watch when it is enabled, otherwise Add to list.
  _DetailsStop? _entryFallbackStop() {
    for (final row in _collectRows()) {
      if (row.pinnedTop) continue;
      final pool = _topLevelStops(row);
      if (pool.isEmpty) continue;
      final rtl = Directionality.of(context) == TextDirection.rtl;
      pool.sort(
        (a, b) => rtl
            ? b.centerX.compareTo(a.centerX)
            : a.centerX.compareTo(b.centerX),
      );
      return pool.first;
    }
    return null;
  }

  // ---------------------------------------------------------------------
  // Row collection
  // ---------------------------------------------------------------------

  Rect? _nodeRect(FocusNode node) {
    final renderObject = node.context?.findRenderObject();
    if (renderObject is RenderBox && renderObject.hasSize) {
      return renderObject.localToGlobal(Offset.zero) & renderObject.size;
    }
    return null;
  }

  List<_DetailsRow> _collectRows() {
    final controller = widget.scrollController;
    final offset = controller.hasClients ? controller.offset : 0.0;
    final viewportHeight = MediaQuery.sizeOf(context).height;
    final stops = <_DetailsStop>[];
    for (final node in _scopeNode.descendants) {
      if (!node.canRequestFocus || node.skipTraversal) continue;
      final rect = _nodeRect(node);
      if (rect == null || rect.isEmpty) continue;
      // Stops outside the page scroll view are the fixed chrome: the
      // back/report row at the top and the selection dock at the bottom.
      // Pin them to the ends so scrolling never interleaves the dock with
      // the episode rows it floats over.
      final inPageScroll =
          node.context != null &&
          Scrollable.maybeOf(node.context!, axis: Axis.vertical) != null;
      final pinnedTop = !inPageScroll && rect.center.dy < viewportHeight / 2;
      final pinnedBottom = !inPageScroll && !pinnedTop;
      final bandTop = pinnedTop
          ? rect.top - offset
          : pinnedBottom
          ? 1e9 + rect.top
          : rect.top + offset;
      stops.add(
        _DetailsStop(
          node: node,
          rect: rect,
          bandTop: bandTop,
          bandBottom: bandTop + rect.height,
          pinnedTop: pinnedTop,
        ),
      );
    }
    stops.sort((a, b) {
      final byTop = a.bandTop.compareTo(b.bandTop);
      return byTop != 0 ? byTop : a.rect.left.compareTo(b.rect.left);
    });
    final rows = <_DetailsRow>[];
    for (final stop in stops) {
      _DetailsRow? row;
      for (final candidate in rows) {
        if (candidate.overlaps(stop)) {
          row = candidate;
          break;
        }
      }
      if (row == null) {
        rows.add(_DetailsRow(stop));
      } else {
        row.add(stop);
      }
    }
    rows.sort((a, b) => a.top.compareTo(b.top));
    return rows;
  }

  int _rowIndexOf(List<_DetailsRow> rows, FocusNode primary) =>
      rows.indexWhere((row) => row.stops.any((stop) => stop.node == primary));

  /// Stops not nested inside another stop of the same row (an episode card
  /// body, not its download/comments chips). Down/Up land on these, so a
  /// row is entered at its main control; the nested stops are reached with
  /// Left/Right inside the row.
  List<_DetailsStop> _topLevelStops(_DetailsRow row) {
    final top = row.stops
        .where(
          (stop) => !row.stops.any(
            (other) =>
                other != stop &&
                other.area > stop.area &&
                other.rect.contains(stop.rect.center),
          ),
        )
        .toList();
    return top.isEmpty ? [...row.stops] : top;
  }

  _DetailsStop _rowEntryStop(_DetailsRow row, double fromCenterX) {
    final pool = _topLevelStops(row);
    pool.sort((a, b) {
      final byDistance = (a.centerX - fromCenterX).abs().compareTo(
        (b.centerX - fromCenterX).abs(),
      );
      return byDistance != 0 ? byDistance : b.area.compareTo(a.area);
    });
    return pool.first;
  }

  void _focusStop(_DetailsStop stop) {
    stop.node.requestFocus();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || stop.node.context == null) return;
      if (stop.pinnedTop) {
        // The back/report row floats over the artwork; returning to it
        // returns the page to the top so the hero is on screen again.
        final controller = widget.scrollController;
        if (controller.hasClients && controller.offset > 1) {
          controller.animateTo(
            0,
            duration: const Duration(milliseconds: 180),
            curve: Curves.easeOutCubic,
          );
        }
        return;
      }
      _ensureStopVisible(stop, attemptsLeft: 3);
    });
  }

  /// Scrolls [stop] comfortably into view and keeps verifying until the
  /// page settles. One check is not enough on this page: the stop can
  /// pass the margin test mid-animation (a previous ensureVisible still
  /// running, key repeat) and then be carried under the floating back
  /// bar, and content above it can still change height as details land
  /// (a one-line synopsis replacing the catalog's longer text shrinks
  /// the hero story and lifts the episodes header with it). Re-check
  /// after each settle while focus stays on the stop; a stop the viewer
  /// has already left is never chased.
  void _ensureStopVisible(_DetailsStop stop, {required int attemptsLeft}) {
    if (!mounted || stop.node.context == null) return;
    if (FocusManager.instance.primaryFocus != stop.node) return;
    final rect = _nodeRect(stop.node);
    if (rect == null) return;
    final size = MediaQuery.sizeOf(context);
    // Comfortably visible, not merely inside the screen rect: a stop
    // whose top sits under the floating back bar (or a hair below the
    // viewport edge) counted as "fully visible" before, so no scroll
    // happened and the episodes header stayed clipped to a thin strip
    // with its title eaten. Require real margin on both ends.
    const topMargin = 88.0;
    const bottomMargin = 32.0;
    final comfortablyVisible =
        rect.top >= topMargin &&
        rect.bottom <= size.height - bottomMargin &&
        rect.left >= 0 &&
        rect.right <= size.width;
    final controller = widget.scrollController;
    final scrolling =
        controller.hasClients &&
        controller.position.isScrollingNotifier.value;
    if (comfortablyVisible && !scrolling) return;
    if (attemptsLeft <= 0) return;
    void recheck() {
      // Let the scroll (and any content-height change riding it) settle,
      // then verify against the screen again.
      Future<void>.delayed(const Duration(milliseconds: 190), () {
        if (mounted) {
          _ensureStopVisible(stop, attemptsLeft: attemptsLeft - 1);
        }
      });
    }

    if (comfortablyVisible) {
      // Visible now, but the page is still moving under it.
      recheck();
      return;
    }
    Scrollable.ensureVisible(
      stop.node.context!,
      alignment: 0.25,
      duration: const Duration(milliseconds: 150),
      curve: Curves.easeOutCubic,
    ).then((_) {
      // ensureVisible aligns within the nearest scrollable's viewport,
      // which the floating chrome can still overlap. Verify against the
      // screen and nudge the page scroll so the whole stop, ring
      // included, clears the margins.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || stop.node.context == null) return;
        if (FocusManager.instance.primaryFocus != stop.node) return;
        final settled = _nodeRect(stop.node);
        if (settled == null) return;
        if (!controller.hasClients) return;
        final position = controller.position;
        var delta = 0.0;
        if (settled.top < topMargin) {
          delta = settled.top - topMargin;
        } else if (settled.bottom > size.height - bottomMargin &&
            settled.height <= size.height - topMargin - bottomMargin) {
          delta = settled.bottom - (size.height - bottomMargin);
        }
        if (delta.abs() >= 1) {
          final target = (position.pixels + delta).clamp(
            position.minScrollExtent,
            position.maxScrollExtent,
          );
          if ((target - position.pixels).abs() >= 1) {
            position.animateTo(
              target,
              duration: const Duration(milliseconds: 150),
              curve: Curves.easeOutCubic,
            );
          }
        }
        recheck();
      });
    });
  }

  // ---------------------------------------------------------------------
  // Movement
  // ---------------------------------------------------------------------

  /// Move focus one step, for controls whose own key handling runs before
  /// this scope's (the episode search field). Returns whether it moved.
  bool moveFocus(TraversalDirection direction) {
    if (!widget.enabled) return false;
    return switch (direction) {
      TraversalDirection.down => _moveVertical(down: true),
      TraversalDirection.up => _moveVertical(down: false),
      TraversalDirection.left => _moveHorizontal(left: true),
      TraversalDirection.right => _moveHorizontal(left: false),
    };
  }

  ScrollableState? _nearestScrollable(FocusNode node, Axis axis) {
    final context = node.context;
    if (context == null) return null;
    return Scrollable.maybeOf(context, axis: axis);
  }

  /// The inner vertical scrollable holding [node] (a long series' episode
  /// list), or null when the node scrolls with the page itself.
  ScrollableState? _innerVerticalScrollable(FocusNode node) {
    final scrollable = _nearestScrollable(node, Axis.vertical);
    if (scrollable == null) return null;
    final controller = widget.scrollController;
    if (controller.hasClients &&
        identical(scrollable.position, controller.position)) {
      return null;
    }
    return scrollable;
  }

  bool _canScroll(ScrollPosition position, {required bool down}) => down
      ? position.pixels < position.maxScrollExtent - 1
      : position.pixels > position.minScrollExtent + 1;

  bool _moveVertical({required bool down}) {
    final primary = FocusManager.instance.primaryFocus;
    if (primary == null || !_scopeNode.descendants.contains(primary)) {
      return false;
    }
    if (_navInFlight) return true;
    final rows = _collectRows();
    final index = _rowIndexOf(rows, primary);
    if (index < 0) return false;
    final current = rows[index];
    final targetIndex = index + (down ? 1 : -1);
    final target = targetIndex >= 0 && targetIndex < rows.length
        ? rows[targetIndex]
        : null;
    final fromCenterX =
        current.stops.firstWhere((stop) => stop.node == primary).centerX;

    // A long series keeps its episodes in an inner list: rows past the
    // built cache are not in [rows], so the next collected row would be
    // the info section below the list. Scroll the inner list to reveal
    // the next episode row instead of leaping over the unbuilt ones.
    final inner = _innerVerticalScrollable(primary);
    if (inner != null && _canScroll(inner.position, down: down)) {
      final targetInsideInner =
          target != null &&
          target.stops.any(
            (stop) => identical(_innerVerticalScrollable(stop.node), inner),
          );
      if (!targetInsideInner) {
        _revealVertical(
          down: down,
          position: inner.position,
          fromNode: primary,
          fromTop: current.top,
          fromCenterX: fromCenterX,
          onlyInside: inner,
        ).ignore();
        return true;
      }
    }

    if (target != null) {
      _focusStop(_rowEntryStop(target, fromCenterX));
      return true;
    }

    // No built row that way: reveal by scrolling, rather than jumping to
    // whatever geometric traversal finds (the dock, or the bottom).
    final scrollable =
        inner ?? _nearestScrollable(primary, Axis.vertical);
    if (scrollable != null && _canScroll(scrollable.position, down: down)) {
      _revealVertical(
        down: down,
        position: scrollable.position,
        fromNode: primary,
        fromTop: current.top,
        fromCenterX: fromCenterX,
      ).ignore();
      return true;
    }
    if (down) {
      // Last row: geometric Down reaches the shell dock, whose Up returns.
      primary.focusInDirection(TraversalDirection.down);
    }
    return true;
  }

  Future<void> _revealVertical({
    required bool down,
    required ScrollPosition position,
    required FocusNode fromNode,
    required double fromTop,
    required double fromCenterX,
    ScrollableState? onlyInside,
  }) async {
    if (_navInFlight) return;
    _navInFlight = true;
    try {
      for (var attempt = 0; attempt < 6; attempt++) {
        if (!mounted) return;
        final step = position.viewportDimension * 0.7;
        final target = (position.pixels + (down ? step : -step)).clamp(
          position.minScrollExtent,
          position.maxScrollExtent,
        );
        if ((target - position.pixels).abs() < 1) break;
        await position.animateTo(
          target,
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOutCubic,
        );
        await WidgetsBinding.instance.endOfFrame;
        if (!mounted) return;
        // Coordinates shift as the scrollable moves, so the next row is
        // found by identity: the row after/before the one focus is on,
        // or — if that row was evicted from the cache — the first/last
        // row the scrollable now builds.
        final rows = _collectRows();
        bool inside(_DetailsRow row) =>
            onlyInside == null ||
            row.stops.any(
              (stop) =>
                  identical(_innerVerticalScrollable(stop.node), onlyInside),
            );
        final index = _rowIndexOf(rows, fromNode);
        _DetailsRow? next;
        if (index >= 0) {
          final targetIndex = index + (down ? 1 : -1);
          if (targetIndex >= 0 && targetIndex < rows.length) {
            final candidate = rows[targetIndex];
            // Inside an inner list, only a row of that list counts; the
            // section below it is reached once the list is exhausted.
            if (inside(candidate)) next = candidate;
          }
        } else if (onlyInside != null) {
          final insideRows = rows.where(inside).toList();
          if (insideRows.isNotEmpty) {
            next = down ? insideRows.first : insideRows.last;
          }
        } else {
          // Page-content coordinates are stable under page scrolling.
          for (final row in rows) {
            if (down ? row.top <= fromTop + 1 : row.top >= fromTop - 1) {
              continue;
            }
            next = row;
            if (down) break;
          }
        }
        if (next != null) {
          _focusStop(_rowEntryStop(next, fromCenterX));
          return;
        }
        if (!_canScroll(position, down: down)) break;
      }
      // Scrolled to the limit with nothing new built: fall back to the
      // adjacent collected row (leaving an inner list for the section
      // below it, for example).
      if (!mounted) return;
      final primary = FocusManager.instance.primaryFocus;
      if (primary == null) return;
      final rows = _collectRows();
      final index = _rowIndexOf(rows, primary);
      final targetIndex = index + (down ? 1 : -1);
      if (index >= 0 && targetIndex >= 0 && targetIndex < rows.length) {
        _focusStop(_rowEntryStop(rows[targetIndex], fromCenterX));
      } else if (down) {
        primary.focusInDirection(TraversalDirection.down);
      }
    } finally {
      _navInFlight = false;
    }
  }

  bool _moveHorizontal({required bool left}) {
    final primary = FocusManager.instance.primaryFocus;
    if (primary == null || !_scopeNode.descendants.contains(primary)) {
      return false;
    }
    if (_navInFlight) return true;
    final rows = _collectRows();
    final index = _rowIndexOf(rows, primary);
    if (index < 0) return false;
    final row = rows[index];
    // Physical left-to-right; stops sharing an x (an episode card's
    // stacked actions) order bottom-to-top so Left from the card body
    // reaches the top action first in RTL, where actions sit at the left.
    final sorted = [...row.stops]
      ..sort((a, b) {
        final byX = a.centerX.compareTo(b.centerX);
        return byX != 0 ? byX : b.rect.center.dy.compareTo(a.rect.center.dy);
      });
    final at = sorted.indexWhere((stop) => stop.node == primary);
    final next = at + (left ? -1 : 1);
    if (at >= 0 && next >= 0 && next < sorted.length) {
      _focusStop(sorted[next]);
      return true;
    }
    // Row edge: reveal more of a horizontal strip (season chips, a
    // scrollable tab bar) instead of escaping into another row. PagedRail
    // rows handle their own Left/Right before this scope sees the key.
    final scrollable = _nearestScrollable(primary, Axis.horizontal);
    // Never reveal through a pager: at a poster-grid edge the nearest
    // horizontal scrollable is the extra-tabs PageView, and scrolling it
    // switched tabs while focus stayed on the old page's card.
    if (scrollable != null &&
        scrollable.widget.controller is! PageController &&
        at >= 0) {
      final position = scrollable.position;
      final axisIsLeft = position.axisDirection == AxisDirection.left;
      final canReveal = left == axisIsLeft
          ? position.pixels < position.maxScrollExtent - 1
          : position.pixels > position.minScrollExtent + 1;
      if (canReveal) {
        _revealHorizontal(
          left: left,
          position: position,
          from: sorted[at],
        ).ignore();
      }
    }
    return true;
  }

  Future<void> _revealHorizontal({
    required bool left,
    required ScrollPosition position,
    required _DetailsStop from,
  }) async {
    if (_navInFlight) return;
    _navInFlight = true;
    try {
      // Stops built before the reveal; the one to land on is the nearest
      // stop the scroll builds that was not there before.
      final known = _collectRows()
          .expand((row) => row.stops)
          .map((stop) => stop.node)
          .toSet();
      for (var attempt = 0; attempt < 6; attempt++) {
        if (!mounted) return;
        final step = position.viewportDimension * 0.7;
        final axisIsLeft = position.axisDirection == AxisDirection.left;
        final forward = left == axisIsLeft;
        final target = (position.pixels + (forward ? step : -step)).clamp(
          position.minScrollExtent,
          position.maxScrollExtent,
        );
        if ((target - position.pixels).abs() < 1) break;
        await position.animateTo(
          target,
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOutCubic,
        );
        await WidgetsBinding.instance.endOfFrame;
        if (!mounted) return;
        final rows = _collectRows();
        final index = _rowIndexOf(rows, from.node);
        if (index < 0) return;
        final row = rows[index];
        final fromStop = row.stops.firstWhere(
          (stop) => stop.node == from.node,
        );
        final candidates = row.stops
            .where((stop) => !known.contains(stop.node))
            .toList();
        if (candidates.isNotEmpty) {
          candidates.sort(
            (a, b) => (a.centerX - fromStop.centerX).abs().compareTo(
              (b.centerX - fromStop.centerX).abs(),
            ),
          );
          _focusStop(candidates.first);
          return;
        }
      }
    } finally {
      _navInFlight = false;
    }
  }

  KeyEventResult _onKeyEvent(FocusNode _, KeyEvent event) {
    if (!widget.enabled ||
        (event is! KeyDownEvent && event is! KeyRepeatEvent)) {
      return KeyEventResult.ignored;
    }
    final primary = FocusManager.instance.primaryFocus;
    if (primary == null) return KeyEventResult.ignored;
    // Left/Right belong to the caret while typing; Up/Down leave the field
    // through its own handler, which routes back into [moveFocus].
    final inTextField =
        primary.context?.findAncestorWidgetOfExactType<EditableText>() !=
        null;
    switch (event.logicalKey) {
      case LogicalKeyboardKey.arrowDown:
        return _moveVertical(down: true)
            ? KeyEventResult.handled
            : KeyEventResult.ignored;
      case LogicalKeyboardKey.arrowUp:
        return _moveVertical(down: false)
            ? KeyEventResult.handled
            : KeyEventResult.ignored;
      case LogicalKeyboardKey.arrowLeft:
        if (inTextField) return KeyEventResult.ignored;
        return _moveHorizontal(left: true)
            ? KeyEventResult.handled
            : KeyEventResult.ignored;
      case LogicalKeyboardKey.arrowRight:
        if (inTextField) return KeyEventResult.ignored;
        return _moveHorizontal(left: false)
            ? KeyEventResult.handled
            : KeyEventResult.ignored;
      default:
        return KeyEventResult.ignored;
    }
  }

  @override
  Widget build(BuildContext context) {
    return Focus(
      focusNode: _scopeNode,
      canRequestFocus: false,
      skipTraversal: true,
      includeSemantics: false,
      onKeyEvent: _onKeyEvent,
      child: widget.child,
    );
  }
}
