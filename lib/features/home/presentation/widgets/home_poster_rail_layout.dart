import 'package:flutter/widgets.dart';

import '../../../../core/utils/layout_constants.dart';
import '../../../../core/utils/responsive_breakpoints.dart';
import '../../../../shared/widgets/multimedia_card.dart';

/// Keeps Home's loading shimmer and its ready poster rails the same size.
///
/// On TV ([tvLandscape]) rails are wide 16:9 backdrop cards, ~5.9
/// visible across a 960-wide logical screen (card ~147 wide — the
/// first density pass at 8.5/row made cards and their episode badges
/// unreadable from the couch), tight gaps, title-only caption. Gated
/// by the caller on the leanback profile (context.isTv records it);
/// the 960x540 TV is compact, so size breakpoints must never decide
/// this.
({
  double cardWidth,
  double listHeight,
  double spacing,
  double horizontalPadding,
})
homePosterRailLayout(
  BuildContext context, {
  required bool isPortrait,
  bool tvLandscape = false,
}) {
  if (tvLandscape) {
    const spacing = 10.0;
    const horizontalPadding = 16.0;
    final width = MediaQuery.sizeOf(context).width;
    // ~5.9 cards visible: six readable cards, the last one peeking
    // at the edge invites scrolling.
    final cardWidth = (width - horizontalPadding * 2) / 5.9 - spacing;
    return (
      cardWidth: cardWidth,
      // 16:9 artwork + one title line (6 top pad + 13*1.2).
      listHeight: cardWidth * 9 / 16 + 23,
      spacing: spacing,
      horizontalPadding: horizontalPadding,
    );
  }
  final isDesktop = context.isDesktop;
  final isHandsetLandscape = context.isHandsetLandscape;
  final spacing = isDesktop
      ? LayoutConstants.spacingLg
      : isHandsetLandscape
      ? ResponsiveBreakpoints.handsetLandscapeGridMaxSpacing
      : LayoutConstants.spacingSm;
  final horizontalPadding = isDesktop
      ? LayoutConstants.dashboardContentPadding
      : LayoutConstants.spacingMd;
  final cardWidth = MultimediaCardLayout.cardWidth(
    context,
    isPortrait: isPortrait,
    horizontalPadding: horizontalPadding,
    spacing: spacing,
  );
  return (
    cardWidth: cardWidth,
    listHeight: MultimediaCardLayout.listHeight(
      cardWidth,
      isPortrait: isPortrait,
      isDesktop: isDesktop,
    ),
    spacing: spacing,
    horizontalPadding: horizontalPadding,
  );
}
