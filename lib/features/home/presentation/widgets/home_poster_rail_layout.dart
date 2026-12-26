import 'package:flutter/widgets.dart';

import '../../../../core/utils/layout_constants.dart';
import '../../../../core/utils/responsive_breakpoints.dart';
import '../../../../shared/widgets/multimedia_card.dart';

/// Keeps Home's loading shimmer and its ready poster rails the same size.
({
  double cardWidth,
  double listHeight,
  double spacing,
  double horizontalPadding,
})
homePosterRailLayout(BuildContext context, {required bool isPortrait}) {
  final isDesktop = context.isDesktop;
  final isHandsetLandscape = context.isHandsetLandscape;
  // TV: fewer, larger cards. A 960dp TV otherwise resolves as a handset
  // in landscape (seven ~126dp posters, unreadable from a sofa). Size
  // from the viewport so about five and a half portrait posters show —
  // the half card is the "more this way" cue — and about three and a
  // half landscape cards. Phones/desktops keep the shared sizing.
  if (context.isTv) {
    const spacing = 16.0;
    const horizontalPadding = 48.0;
    final visible = isPortrait ? 5.5 : 3.4;
    final width = MediaQuery.sizeOf(context).width;
    final cardWidth =
        (width - horizontalPadding * 2 - spacing * (visible - 1)) / visible;
    return (
      cardWidth: cardWidth,
      listHeight: MultimediaCardLayout.listHeight(
        cardWidth,
        isPortrait: isPortrait,
        isDesktop: true,
      ),
      spacing: spacing,
      horizontalPadding: horizontalPadding,
    );
  }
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
