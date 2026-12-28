import 'package:flutter/material.dart';

import '../../../../core/utils/layout_constants.dart';
import '../../../../core/utils/responsive_breakpoints.dart';
import '../../../../l10n/generated/app_localizations.dart';

/// Marks a section header's subtree so Home's D-pad coordinator can treat
/// the header actions as one row in the Up/Down sequence, instead of
/// geometric traversal skipping past the small view-all button at the
/// end edge.
class HomeSectionHeaderFocusScopeNode extends FocusNode {
  HomeSectionHeaderFocusScopeNode()
    : super(
        debugLabel: 'home section header',
        canRequestFocus: false,
        skipTraversal: true,
      );
}

/// Home rail header: title on the start edge (right in Arabic) and the
/// action — usually [HomeViewAllButton] — on the end edge (left).
class HomeSectionHeader extends StatefulWidget {
  const HomeSectionHeader({
    super.key,
    required this.title,
    this.action,
    this.showAccent = true,
    this.middle,
    this.topPadding,
    this.bottomPadding = LayoutConstants.spacingSm,
  });

  final String title;
  final Widget? action;
  final bool showAccent;
  final List<Widget>? middle;
  final double? topPadding;
  final double bottomPadding;

  @override
  State<HomeSectionHeader> createState() => _HomeSectionHeaderState();
}

class _HomeSectionHeaderState extends State<HomeSectionHeader> {
  final _focusScopeNode = HomeSectionHeaderFocusScopeNode();

  @override
  void dispose() {
    _focusScopeNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final title = widget.title;
    final action = widget.action;
    final showAccent = widget.showAccent;
    final middle = widget.middle;
    final topPadding = widget.topPadding;
    final bottomPadding = widget.bottomPadding;
    final isDesktop = context.isDesktop;
    final isTv = context.isTv;
    // Same inset as the rails below (TV rails inset 16), so the
    // title aligns with the first card.
    final horizontalPadding = isDesktop
        ? LayoutConstants.dashboardContentPadding
        : isTv
        ? 16.0
        : LayoutConstants.spacingMd;
    final titleSize = isDesktop ? 24.0 : isTv ? 16.0 : 20.0;
    final scaledTitle = MediaQuery.textScalerOf(context).scale(titleSize);
    final wrapTitle = scaledTitle > titleSize * 1.2;
    final heading = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Semantics(
          header: true,
          child: Text(
            title,
            textAlign: TextAlign.start,
            maxLines: wrapTitle ? null : (isDesktop ? 1 : 2),
            overflow: wrapTitle ? TextOverflow.visible : TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: titleSize,
              fontWeight: FontWeight.bold,
              color: Theme.of(context).colorScheme.onSurface,
            ),
          ),
        ),
        if (showAccent) ...[
          const SizedBox(height: 4),
          Container(
            width: isDesktop ? 30 : 20,
            height: 3,
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.primary,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
        ],
      ],
    );
    // Ordered traversal: title first, then middle/view-all actions, so
    // sequential focus reaches view-all instead of geometric traversal
    // skipping past the header row.
    final orderedHeading = FocusTraversalOrder(
      order: const NumericFocusOrder(0),
      child: heading,
    );
    final actions = <Widget>[
      for (final (index, headerAction) in [...?middle, ?action].indexed)
        FocusTraversalOrder(
          order: NumericFocusOrder(index + 1.0),
          child: headerAction,
        ),
    ];
    final inline = Row(
      children: [
        Expanded(child: orderedHeading),
        ...actions,
      ],
    );
    return Focus(
      focusNode: _focusScopeNode,
      canRequestFocus: false,
      skipTraversal: true,
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          horizontalPadding,
          topPadding ?? (isTv ? 10 : LayoutConstants.spacingLg),
          horizontalPadding,
          isTv ? 4 : bottomPadding,
        ),
        child: FocusTraversalGroup(
          policy: OrderedTraversalPolicy(),
          child: wrapTitle && actions.isNotEmpty
              ? LayoutBuilder(
                  builder: (context, slot) {
                    // Reserve roughly twelve ems for an enlarged title and
                    // its action. Sharing fewer made Arabic words break
                    // across lines.
                    if (slot.maxWidth >= 12 * scaledTitle) return inline;
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        orderedHeading,
                        Wrap(alignment: WrapAlignment.end, children: actions),
                      ],
                    );
                  },
                )
              : inline,
        ),
      ),
    );
  }
}

/// The same simple primary text action used by search section headings.
class HomeViewAllButton extends StatelessWidget {
  const HomeViewAllButton({super.key, required this.onTap, this.section});

  final VoidCallback onTap;
  final String? section;

  @override
  Widget build(BuildContext context) {
    final label = AppLocalizations.of(context)!.viewAll;
    final isTv = context.isTv;
    final primary = Theme.of(context).colorScheme.primary;
    return TextButton(
      // A clear ring on TV: the default focus wash is easy to miss on a
      // small text button at the far edge of a section header.
      style: isTv
          ? ButtonStyle(
              side: WidgetStateProperty.resolveWith(
                (states) => states.contains(WidgetState.focused)
                    ? BorderSide(color: primary, width: 1.5)
                    : null,
              ),
              backgroundColor: WidgetStateProperty.resolveWith(
                (states) => states.contains(WidgetState.focused)
                    ? primary.withValues(alpha: 0.18)
                    : null,
              ),
            )
          : null,
      onPressed: onTap,
      child: Text(
        label,
        semanticsLabel: section == null ? null : '$label، $section',
        style: isTv ? const TextStyle(fontSize: 13) : null,
      ),
    );
  }
}
