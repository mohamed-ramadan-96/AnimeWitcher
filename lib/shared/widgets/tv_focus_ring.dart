import 'package:flutter/material.dart';

import '../../core/utils/responsive_breakpoints.dart';

/// Double-outline focus ring for TV controls whose own focus overlay is
/// invisible at couch distance (glass icon buttons, the search field).
///
/// Same treatment as the details page ring: a white outer line reads on
/// dark glass/backdrop, a black inner line reads on the yellow accent;
/// both cannot vanish at once. Painted outside the child's bounds with
/// plain bordered boxes — no painter, no clip. Inert off TV, so phone
/// and desktop layouts are untouched.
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
            if (show) ...[
              Positioned.fill(
                left: -5,
                top: -5,
                right: -5,
                bottom: -5,
                child: IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(corner + 5),
                      border: Border.all(color: Colors.white, width: 3),
                    ),
                  ),
                ),
              ),
              Positioned.fill(
                left: -2,
                top: -2,
                right: -2,
                bottom: -2,
                child: IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(corner + 2),
                      border: Border.all(color: Colors.black, width: 2.5),
                    ),
                  ),
                ),
              ),
            ],
          ],
        );
      },
    );
  }
}
