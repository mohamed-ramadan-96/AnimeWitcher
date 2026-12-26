import 'package:flutter/material.dart';
import 'package:animewitcher/core/utils/localized_text.dart';

import 'search_action_buttons.dart';
import 'search_glass_surface.dart';

/// TV voice-search mic, sized and surfaced like the sort/filter actions
/// beside it. The focus ring mirrors [SearchGlassSurface]'s focused
/// border (2dp accent) so the remote's position reads across the room;
/// the InkWell focus overlay is suppressed to avoid a double ring.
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
        child: ListenableBuilder(
          listenable: focusNode,
          builder: (context, _) {
            final focused = focusNode.hasFocus;
            return AnimatedContainer(
              duration: const Duration(milliseconds: 140),
              width: SearchGlassSurface.height,
              height: SearchGlassSurface.height,
              decoration: BoxDecoration(
                color: colors.surfaceContainerHighest.withValues(alpha: 0.6),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: focused ? colors.primary : Colors.transparent,
                  width: 2,
                ),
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
            );
          },
        ),
      ),
    );
  }
}
