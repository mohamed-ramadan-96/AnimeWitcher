import 'package:flutter/material.dart';

import '../../core/utils/responsive_breakpoints.dart';

/// Thin single focus ring for TV controls whose own focus overlay is
/// invisible at couch distance (glass icon buttons, the search field).
///
/// One 1.5px accent line hugging just outside the child's bounds —
/// visible from the sofa via the accent colour, without the bulk of
/// the old double outline. No painter, no clip, no layout shift.
/// Inert off TV, so phone and desktop layouts are untouched.
class TvFocusRing extends StatelessWidget {
  const TvFocusRing({
    super.key,
    required this.focusNode,
    required this.borderRadius,
    required this.child,
  });

  /// The node the wrapped control itself focuses with; the ring listens
  /// to it directly instead of adding a traversal stop of its own.
  final FocusNode focusNode;
  final BorderRadius borderRadius;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (!context.isTv) return child;
    final corner = borderRadius.topLeft.x;
    return ListenableBuilder(
      listenable: focusNode,
      builder: (context, _) {
        final show = focusNode.hasFocus;
        return Stack(
          clipBehavior: Clip.none,
          fit: StackFit.passthrough,
          children: [
            child,
            if (show)
              Positioned.fill(
                left: -2,
                top: -2,
                right: -2,
                bottom: -2,
                child: IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(corner + 2),
                      border: Border.all(
                        color: Theme.of(context).colorScheme.primary,
                        width: 1.5,
                      ),
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}
