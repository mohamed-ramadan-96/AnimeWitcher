import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../shared/widgets/apple_liquid_glass.dart';
import '../../../../shared/widgets/app_search_field.dart';
import '../../../../shared/widgets/tv_focus_ring.dart';
import 'search_action_buttons.dart';
import 'search_glass_surface.dart';
import 'search_toolbar_field.dart';

import 'package:animewitcher/core/utils/window_controls_inset.dart';

/// Redesigned static widescreen/desktop search control bar.
class SearchHeaderBar extends ConsumerStatefulWidget {
  final TextEditingController textController;
  // The screen can supply its text-only projection to ignore caret updates.
  final ValueListenable<String>? displayText;
  final FocusNode searchFocusNode;
  final FocusNode clearButtonFocusNode;
  final ValueChanged<String> onSubmitted;
  final ValueChanged<String> onChanged;
  final WidgetBuilder actions;

  /// Optional TV voice-search mic, between the field and [actions] so
  /// Right from an empty field lands on it and Right again reaches
  /// sort/filter. Null everywhere else; the bar then lays out as before.
  final Widget? voiceAction;
  final bool isCompact;

  static double extentForField(double fieldExtent) =>
      kToolbarHeight + fieldExtent - AppSearchField.height;

  const SearchHeaderBar({
    super.key,
    required this.textController,
    this.displayText,
    required this.searchFocusNode,
    required this.clearButtonFocusNode,
    required this.onSubmitted,
    required this.onChanged,
    required this.actions,
    this.voiceAction,
    this.isCompact = false,
  });

  @override
  ConsumerState<SearchHeaderBar> createState() => _SearchHeaderBarState();
}

class _SearchHeaderBarState extends ConsumerState<SearchHeaderBar> {
  @override
  Widget build(BuildContext context) {
    final isCompact = widget.isCompact;
    final fieldExtent = AppSearchField.accessibleExtentOf(context);
    // Keep the row's full two-action width even when one action is hidden.
    // Expanded search then consumes that freed slot (characters have no sort).
    final fullActionWidth = SearchActionButtons.groupWidthForHeight(
      SearchGlassSurface.height,
    );
    // Wide toolbar ink paints behind the blur. Keep the stationary editor
    // isolated while the sort button animates.
    final field = buildSearchToolbarField(
      context,
      fieldRef: ref,
      fieldDirection: Directionality.of(context),
      fieldExtent: fieldExtent,
      textController: widget.textController,
      displayText: widget.displayText,
      searchFocusNode: widget.searchFocusNode,
      clearButtonFocusNode: widget.clearButtonFocusNode,
      onChanged: widget.onChanged,
      onSubmitted: widget.onSubmitted,
      isolateEditorPaint: true,
    );
    return Padding(
      padding: EdgeInsets.symmetric(
        horizontal: 24 + windowControlsSymmetricInset,
      ),
      child: SizedBox(
        height: SearchHeaderBar.extentForField(fieldExtent),
        child: Center(
          child: ConstrainedBox(
            constraints: BoxConstraints(
              // The mic slot (gap + one glass square) widens the bar
              // instead of squeezing the field.
              maxWidth: isCompact
                  ? 360
                  : 460 +
                        12 +
                        fullActionWidth +
                        (widget.voiceAction == null
                            ? 0
                            : 4 + SearchGlassSurface.height),
            ),
            child: Directionality(
              textDirection: TextDirection.ltr,
              child: Row(
                children: [
                  // The field's own focused border is borderless; on TV
                  // the ring is how the viewer knows the caret is here.
                  Expanded(
                    child: TvFocusRing(
                      focusNode: widget.searchFocusNode,
                      borderRadius: BorderRadius.circular(99),
                      child: field,
                    ),
                  ),
                  if (!isCompact && widget.voiceAction != null) ...[
                    const SizedBox(width: 4),
                    widget.voiceAction!,
                  ],
                  if (!isCompact) ...[
                    const SizedBox(width: 4),
                    widget.actions(context),
                    SizedBox(
                      // Details pins its native toolbar 34pt inside the iOS
                      // safe-area trailing edge. Search is an inline platform
                      // view, so include that same safe-area inset explicitly.
                      width: appleUsesPersistentLiquidGlassHeader
                          ? 10 + MediaQuery.paddingOf(context).right
                          : 8,
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
