import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/providers/device_info_provider.dart';
import '../../../../core/utils/layout_constants.dart';
import '../../../../core/utils/responsive_breakpoints.dart';
import '../../../../shared/widgets/artwork_status_bar_band.dart';

/// The artwork and its loading placeholder share one responsive frame.
class HomeHeroFrame extends ConsumerWidget {
  const HomeHeroFrame({super.key, required this.builder});

  final Widget Function(BuildContext context, double height) builder;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final size = MediaQuery.sizeOf(context);
    final profile = ref.watch(deviceProfileProvider).asData?.value;
    final isTv = profile?.isTv ?? context.isTv;
    final isWide =
        isTv || profile?.isLargeScreen == true || context.isTabletOrLarger;
    final isCompactLandscape =
        context.isHandsetLandscape ||
        (context.isDesktopLandscape && size.height < 560);
    final isPortraitPhone =
        !isWide &&
        ResponsiveBreakpoints.isHandset(context) &&
        size.height > size.width;
    // TV: ~40% of the screen. The 27% slim banner cropped the
    // backdrop to a sliver (faces cut); the desktop 60% showcase
    // left no room for rows. 40% keeps both.
    final height = isTv
        ? size.height * 0.40
        : context.isDesktop
        ? size.height * (isCompactLandscape ? 0.72 : 0.60)
        : isCompactLandscape
        ? size.height * 0.72
        : isPortraitPhone
        ? size.width *
              LayoutConstants.detailsBannerHeightMobile /
              LayoutConstants.detailsSdpReferenceWidth
        : size.width * 9 / 16;

    return ColoredBox(
      color: Theme.of(context).scaffoldBackgroundColor,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (isPortraitPhone) const ArtworkStatusBarBand(),
          SizedBox(
            width: double.infinity,
            height: height,
            child: builder(context, height),
          ),
        ],
      ),
    );
  }
}
