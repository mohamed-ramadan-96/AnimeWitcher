import 'package:flutter/material.dart';
import 'package:animewitcher/core/utils/localized_text.dart';

import 'search_action_buttons.dart';
import '../../../../shared/widgets/tv_focus_ring.dart';
import 'search_glass_surface.dart';

/// TV voice-search mic, sized and surfaced like the sort/filter actions
/// beside it. Focus carries the same double-outline ring as the rest of
/// the header row; the InkWell focus overlay is suppressed so the two
/// do not double up.
class VoiceSearchButton extends StatelessWidget {
  const VoiceSearchButton({
    super.key,
    required this.focusNode,
    required this.busy,
    required this.onPressed,
  });

  final FocusNode focusNode;

  /// A recognition session is open; the mic becomes a spinner but stays
  /// focusable so D-pad focus is never dropped mid-session.
  final bool busy;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final tint = searchActionInk(colors, colors.primary);
    final tooltip = appText(
      context,
      english: 'Voice search',
      arabic: 'بحث صوتي',
    );
    return Tooltip(
      message: tooltip,
      excludeFromSemantics: true,
      child: Semantics(
        excludeSemantics: true,
        button: true,
        label: tooltip,
        value: busy
            ? appText(
                context,
                english: 'Listening…',
                arabic: 'جارٍ الاستماع…',
              )
            : null,
        onTap: onPressed,
        child: TvFocusRing(
          focusNode: focusNode,
          borderRadius: BorderRadius.circular(14),
          child: Container(
            width: SearchGlassSurface.height,
            height: SearchGlassSurface.height,
            decoration: BoxDecoration(
              color: colors.surfaceContainerHighest.withValues(alpha: 0.6),
              borderRadius: BorderRadius.circular(14),
            ),
            child: InkWell(
              focusNode: focusNode,
              borderRadius: BorderRadius.circular(14),
              excludeFromSemantics: true,
              focusColor: Colors.transparent,
              onTap: onPressed,
              child: Center(
                child: busy
                    ? SizedBox.square(
                        dimension: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: tint,
                        ),
                      )
                    : Icon(Icons.mic_rounded, size: 22, color: tint),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
