import 'package:flutter/material.dart';

/// Gives a TV screen a landing spot when it becomes the visible one.
///
/// The shell keeps every branch mounted in an [IndexedStack], so a plain
/// `autofocus: true` on a branch screen would fire while the branch is
/// still hidden at startup — and, once mounted, autofocus never fires
/// again when the user actually switches to that tab. This wrapper watches
/// the branch's [TickerMode] instead: the shell disables tickers for the
/// hidden branches, so a disabled-to-enabled flip is exactly "this screen
/// just became visible". On that flip (and on first mount when already
/// visible, e.g. a pushed route) it moves focus to the first focusable
/// descendant, unless focus is already inside [child].
///
/// Only enable this on TV ([enabled]); on touch devices it is inert and
/// the child behaves exactly as before.
class TvEntryFocus extends StatefulWidget {
  const TvEntryFocus({
    super.key,
    required this.enabled,
    this.preferredFocusNode,
    required this.child,
  });

  /// Whether entry focus applies at all (Android TV). Flipping this to
  /// true while visible also triggers the entry focus, since the device
  /// profile that reports TV may resolve after the screen mounts.
  final bool enabled;

  /// Landing spot when the first focusable descendant is not the right
  /// one (Search: the body cards mount before the header field in the
  /// overlay stack, but the field is where a viewer starts). Falls back
  /// to the first descendant when unmounted or unfocusable.
  final FocusNode? preferredFocusNode;
  final Widget child;

  @override
  State<TvEntryFocus> createState() => _TvEntryFocusState();
}

class _TvEntryFocusState extends State<TvEntryFocus> {
  final _node = FocusNode(
    debugLabel: 'TV entry focus',
    canRequestFocus: false,
    skipTraversal: true,
  );
  bool _visible = false;
  bool _scheduled = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // TickerMode is how the shell marks the visible branch; a pushed route
    // has no disabled TickerMode above it and simply reads as visible.
    final visible = TickerMode.of(context);
    if (visible && !_visible) _scheduleEntryFocus();
    _visible = visible;
  }

  @override
  void didUpdateWidget(covariant TvEntryFocus oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.enabled && !oldWidget.enabled && _visible) {
      _scheduleEntryFocus();
    }
  }

  void _scheduleEntryFocus() {
    if (_scheduled) return;
    _scheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      if (!mounted || !widget.enabled || !_visible) return;
      // A branch can become visible while its own navigator still shows a
      // pushed page over this screen; that page keeps the focus.
      if (ModalRoute.of(context)?.isCurrent == false) return;
      final primary = FocusManager.instance.primaryFocus;
      if (primary != null && _node.descendants.contains(primary)) return;
      final preferred = widget.preferredFocusNode;
      if (preferred != null &&
          preferred.context != null &&
          preferred.canRequestFocus) {
        preferred.requestFocus();
        return;
      }
      for (final descendant in _node.descendants) {
        if (descendant.canRequestFocus && !descendant.skipTraversal) {
          descendant.requestFocus();
          return;
        }
      }
    });
  }

  @override
  void dispose() {
    _node.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Focus(
      focusNode: _node,
      canRequestFocus: false,
      skipTraversal: true,
      includeSemantics: false,
      child: widget.child,
    );
  }
}
