import 'package:flutter/material.dart';

import '../../../../core/domain/entity/multimedia_item.dart';
import '../../../../core/utils/catalog_rating.dart';
import '../../../../core/utils/catalog_title.dart';
import '../../../../core/utils/localized_text.dart';
import '../../../../core/utils/responsive_breakpoints.dart';

/// What the fixed TV info panel shows for the currently focused card.
///
/// Only fields the catalogue payload already carries are filled in; a
/// missing rating/episode count/synopsis stays missing instead of being
/// invented or fetched per focus move.
class TvCardInfo {
  const TvCardInfo({
    required this.source,
    required this.title,
    this.meta,
    this.synopsis,
  });

  /// Identity of the reporting card instance, so a card losing focus can
  /// tell whether the panel still shows *its* info before clearing it
  /// (focus-out of the old card and focus-in of the next can arrive in
  /// either order).
  final Object source;
  final String title;

  /// One short line: rating, year, episode count/badge, type.
  final String? meta;
  final String? synopsis;
}

/// Hands the panel's notifier to every card reporter below it. Provided by
/// Home and by the TV view-all grid; absent elsewhere, where reporters are
/// inert.
class TvFocusInfoScope extends InheritedWidget {
  const TvFocusInfoScope({
    super.key,
    required this.notifier,
    required super.child,
  });

  final ValueNotifier<TvCardInfo?> notifier;

  static ValueNotifier<TvCardInfo?>? maybeOf(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<TvFocusInfoScope>()
          ?.notifier;

  @override
  bool updateShouldNotify(TvFocusInfoScope oldWidget) =>
      notifier != oldWidget.notifier;
}

/// Reports focus inside [child] to the enclosing [TvFocusInfoScope].
///
/// The wrapper focus node itself is never a traversal stop
/// (`canRequestFocus: false, skipTraversal: true`), so rail/grid D-pad
/// sequences are unchanged. Off TV, or without a scope, the child is
/// returned untouched — phones see no extra node at all.
class TvCardInfoReporter extends StatefulWidget {
  const TvCardInfoReporter({
    super.key,
    required this.title,
    this.meta,
    this.synopsis,
    this.scaleOnFocus = false,
    required this.child,
  });

  /// Builds the panel text from a catalogue item's already-loaded fields.
  factory TvCardInfoReporter.fromItem({
    Key? key,
    required BuildContext context,
    required MultimediaItem item,
    required Widget child,
  }) {
    final metaParts = <String>[];
    final rating = preferredCatalogRating(item);
    if (rating != null) {
      metaParts.add('★ ${formatCatalogRatingScore(rating.score)}');
    } else if (item.score != null && item.score! > 0) {
      metaParts.add('★ ${formatCatalogRatingScore(item.score!)}');
    }
    final year = item.year;
    if (year != null && year > 0) metaParts.add('$year');
    final episodeCount = item.episodes?.length ?? 0;
    if (episodeCount > 0) {
      metaParts.add(
        appText(
          context,
          english: '$episodeCount episodes',
          arabic: '$episodeCount حلقة',
        ),
      );
    } else if (item.catalogEpisodeNumber != null) {
      final number = item.catalogEpisodeNumber!;
      final label = number == number.roundToDouble()
          ? '${number.toInt()}'
          : '$number';
      metaParts.add(
        appText(context, english: 'Episode $label', arabic: 'الحلقة $label'),
      );
    } else if ((item.episodeBadge ?? '').trim().isNotEmpty) {
      metaParts.add(item.episodeBadge!.trim());
    }
    final type = item.catalogType?.trim() ?? '';
    if (type.isNotEmpty) metaParts.add(type);
    return TvCardInfoReporter(
      key: key,
      title: catalogDisplayTitle(context, item),
      meta: metaParts.isEmpty ? null : metaParts.join(' · '),
      synopsis: plainSynopsis(item.description),
      child: child,
    );
  }

  final String title;
  final String? meta;
  final String? synopsis;

  /// Grow the child slightly while focused. Only for cards that do not
  /// already scale through CardsWrapper (e.g. the news InkWell card);
  /// catalogue cards leave this off to avoid scaling twice.
  final bool scaleOnFocus;
  final Widget child;

  /// Description text with markup stripped, capped for the one-line
  /// panel. Shared with cards that build their own meta line.
  static String? plainSynopsis(String? raw) {
    if (raw == null) return null;
    final text = raw
        .replaceAll(RegExp(r'<[^>]+>'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    if (text.isEmpty) return null;
    // The panel shows one line; keep the string short so focus moves
    // never lay out a full synopsis.
    return text.length <= 240 ? text : '${text.substring(0, 240)}…';
  }

  @override
  State<TvCardInfoReporter> createState() => _TvCardInfoReporterState();
}

class _TvCardInfoReporterState extends State<TvCardInfoReporter> {
  final Object _source = Object();
  ValueNotifier<TvCardInfo?>? _notifier;
  bool _focused = false;

  void _onFocusChange(bool hasFocus) {
    if (widget.scaleOnFocus && _focused != hasFocus && mounted) {
      setState(() => _focused = hasFocus);
    }
    final notifier = _notifier;
    if (notifier == null) return;
    if (hasFocus) {
      notifier.value = TvCardInfo(
        source: _source,
        title: widget.title,
        meta: widget.meta,
        synopsis: widget.synopsis,
      );
    } else if (identical(notifier.value?.source, _source)) {
      notifier.value = null;
    }
  }

  @override
  void dispose() {
    // A focused card can be evicted by its rail/grid; do not leave its
    // info pinned on the panel.
    final notifier = _notifier;
    if (notifier != null && identical(notifier.value?.source, _source)) {
      notifier.value = null;
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    _notifier = context.isTv ? TvFocusInfoScope.maybeOf(context) : null;
    if (_notifier == null) return widget.child;
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      includeSemantics: false,
      onFocusChange: _onFocusChange,
      child: widget.scaleOnFocus
          ? AnimatedScale(
              scale: _focused ? 1.04 : 1.0,
              duration: const Duration(milliseconds: 150),
              curve: Curves.easeOutCubic,
              child: widget.child,
            )
          : widget.child,
    );
  }
}

/// The fixed info area itself: a solid (never blurred) bar that rebuilds
/// only itself, via [ValueListenableBuilder], when focus moves between
/// cards. Hidden while nothing reportable is focused (hero, header,
/// dock), so it never covers content it has nothing to say about.
class TvFocusInfoPanel extends StatelessWidget {
  const TvFocusInfoPanel({super.key, required this.notifier});

  final ValueNotifier<TvCardInfo?> notifier;

  /// Bar height, shared with the screens that reserve scroll room above
  /// it so the focused row is never hidden behind the panel.
  static const double height = 68;

  /// Distance from the screen bottom: clears the 64dp dock plus its
  /// 24dp TV bottom inset.
  static const double bottomOffset = 96;

  /// Total vertical room a screen must keep clear below the focused row.
  static const double reservedHeight = bottomOffset + height + 12;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return ValueListenableBuilder<TvCardInfo?>(
      valueListenable: notifier,
      builder: (context, info, _) {
        if (info == null) return const SizedBox.shrink();
        return IgnorePointer(
          child: Container(
            height: height,
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
            decoration: BoxDecoration(
              color: colors.surfaceContainerHigh.withValues(alpha: 0.97),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: colors.outlineVariant),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        info.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: colors.onSurface,
                          fontSize: 19,
                          fontWeight: FontWeight.bold,
                          height: 1.2,
                        ),
                      ),
                    ),
                    if (info.meta != null) ...[
                      const SizedBox(width: 16),
                      Text(
                        info.meta!,
                        maxLines: 1,
                        style: TextStyle(
                          color: colors.onSurfaceVariant,
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                          height: 1.2,
                        ),
                      ),
                    ],
                  ],
                ),
                if (info.synopsis != null)
                  Text(
                    info.synopsis!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: colors.onSurfaceVariant,
                      fontSize: 14,
                      height: 1.25,
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}
