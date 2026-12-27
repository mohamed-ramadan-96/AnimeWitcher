import 'package:flutter/widgets.dart';

import '../../../../core/utils/layout_constants.dart';
import '../../../../core/utils/responsive_breakpoints.dart';
import '../../../../shared/widgets/multimedia_card.dart';

/// Keeps Home's loading shimmer and its ready poster rails the same size.
///
/// On TV ([tvLandscape]) rails are Netflix-style: wide 16:9 backdrop
/// cards, ~8.5 visible across a 960-wide logical screen, tight gaps,
/// title-only caption. Gated by the caller on the leanback profile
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
  bool tvLandscape = false,
}) {
  if (tvLandscape) {
    const spacing = 8.0;
    const horizontalPadding = 16.0;
    final width = MediaQuery.sizeOf(context).width;
    // 8.5 cards visible: the half card at the edge invites scrolling.
    final cardWidth = (width - horizontalPadding * 2) / 8.5 - spacing;
    return (
      cardWidth: cardWidth,
      // 16:9 artwork + one compact title line (6 top pad + 12*1.2).
      listHeight: cardWidth * 9 / 16 + 21,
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
