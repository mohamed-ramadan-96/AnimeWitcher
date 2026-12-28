import 'package:flutter/widgets.dart';

import '../../../../core/utils/layout_constants.dart';
import '../../../../core/utils/responsive_breakpoints.dart';
import '../../../../shared/widgets/multimedia_card.dart';

/// Keeps Home's loading shimmer and its ready poster rails the same size.
///
/// On TV ([tvRail]) rails keep the original portrait-poster card
/// shape, just smaller: ~6.25 visible across a 960-wide logical
/// screen (card ~138 wide), tight gaps. The wide 16:9 card pass was
/// rejected on device. Gated by the caller on the leanback profile
/// (context.isTv records it); the 960x540 TV is compact, so size
/// breakpoints must never decide this.
({
  double cardWidth,
  double listHeight,
  double spacing,
  double horizontalPadding,
})
homePosterRailLayout(
  BuildContext context, {
  required bool isPortrait,
  bool tvRail = false,
}) {
  if (tvRail) {
    const spacing = 10.0;
    const horizontalPadding = 16.0;
    final width = MediaQuery.sizeOf(context).width;
    // ~6.25 portrait cards visible: six readable posters, the last
    // one peeking at the edge invites scrolling.
    final cardWidth = (width - horizontalPadding * 2) / 6.25 - spacing;
    return (
      cardWidth: cardWidth,
      // Same portrait poster + caption extent as the old card.
      listHeight: MultimediaCardLayout.listHeight(
        cardWidth,
        isPortrait: true,
      ),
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
