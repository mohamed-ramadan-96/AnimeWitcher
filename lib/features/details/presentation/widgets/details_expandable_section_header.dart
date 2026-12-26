import 'package:flutter/material.dart';

import '../../../../core/utils/responsive_breakpoints.dart';
import 'details_rotating_arrow.dart';
import 'details_tv_focus.dart';

/// Builds a section toggle that repaints its ink and arrow independently.
Widget buildDetailsExpandableSectionHeader({
  required Key toggleKey,
  required String title,
  required TextStyle? titleStyle,
  required bool expanded,
  required VoidCallback onTap,
  bool autofocus = false,
}) {
  return RepaintBoundary(
    child: DetailsTvFocusRing(
      borderRadius: BorderRadius.circular(14),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          key: toggleKey,
          autofocus: autofocus,
          onTap: onTap,
          borderRadius: BorderRadius.circular(14),
          child: Builder(
            builder: (context) => ConstrainedBox(
              // TV: the header bar keeps a full title height even if the
              // title's line metrics come up short; a compressed bar ate
              // the title. Off TV the constraint is inert.
              constraints: BoxConstraints(
                minHeight: context.isTv ? 56 : 0,
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Row(
                  children: <Widget>[
                    Flexible(child: Text(title, style: titleStyle)),
                    const SizedBox(width: 6),
                    DetailsRotatingArrow(
                      icon: Icons.keyboard_arrow_down_rounded,
                      flipped: expanded,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}
