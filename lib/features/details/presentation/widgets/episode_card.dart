import 'dart:async';
import 'dart:math' as math;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:animewitcher/core/utils/catalog_episode_display.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:animewitcher/core/domain/entity/multimedia_item.dart';
import 'package:animewitcher/core/account/account_providers.dart';
import 'package:animewitcher/core/providers/device_info_provider.dart';
import 'package:animewitcher/core/extensions/providers/witanime_provider.dart';
import 'package:animewitcher/core/storage/history_repository.dart';
import 'package:animewitcher/core/storage/episode_watch_repository.dart';
import 'package:animewitcher/core/utils/artwork_quality.dart';
import 'package:animewitcher/core/utils/episode_label.dart';
import 'package:animewitcher/core/utils/image_fallbacks.dart';
import 'package:animewitcher/core/utils/layout_constants.dart';
import 'package:animewitcher/core/utils/media_display_labels.dart';
import 'package:animewitcher/core/utils/responsive_breakpoints.dart';

import 'package:animewitcher/shared/widgets/card_flight.dart';
import 'package:animewitcher/shared/widgets/episode_filler_badge.dart';
import 'package:animewitcher/shared/widgets/episode_watch_presentation.dart';
import 'package:animewitcher/core/utils/localized_text.dart';

import '../../../../shared/widgets/thumbnail_error_placeholder.dart';
import '../../../../shared/widgets/shimmer_placeholder.dart';
import '../../../library/presentation/history_provider.dart';
import '../details_controller.dart';
import 'episode_action_chip.dart';
import 'episode_actions.dart';
import 'witanime_report_dialog.dart';
import '../../../../l10n/generated/app_localizations.dart';

extension _EpisodeContentTrack on Widget {
  Widget withEpisodeTrackWidth(double? maxWidth) {
    if (maxWidth == null) return this;
    return Align(
      alignment: AlignmentDirectional.topStart,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxWidth),
        child: this,
      ),
    );
  }
}

class EpisodeLoadingRow extends StatelessWidget {
  const EpisodeLoadingRow({
    super.key,
    this.index = 0,
    this.vertical = false,
    this.plain = true,
    this.showDescription = true,
    this.showComments = true,
    this.maxContentWidth,
  });

  final int index;
  final bool vertical;
  final bool plain;
  final bool showDescription;
  final bool showComments;
  final double? maxContentWidth;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final textScaler = MediaQuery.textScalerOf(context);
    final textDirection = Directionality.of(context);
    // Each episode slot has a different line length, but builds, theme
    // changes and search/filter interactions do not reshuffle the same slots.
    final shape = _EpisodeLoadingShape(
      rtl: textDirection == TextDirection.rtl,
      vertical: vertical,
      titleHeight: textScaler.scale(13) * 1.2,
      descriptionHeight: showDescription ? textScaler.scale(11) * 1.2 : 0,
      descriptionWidth: 0.25 + math.Random(index ^ 0x39a55).nextDouble() * 0.5,
      showComments: showComments,
    );
    return ExcludeSemantics(
      child: Container(
        decoration: BoxDecoration(
          color: plain
              ? Colors.transparent
              : theme.colorScheme.surfaceContainerLow,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: plain
                ? Colors.transparent
                : theme.dividerColor.withValues(
                    alpha: theme.brightness == Brightness.dark ? 0.1 : 0.5,
                  ),
          ),
        ),
        padding: const EdgeInsets.all(LayoutConstants.spacingSm),
        // Use intrinsic-capable box widgets: phone landscape pairs these
        // rows in an IntrinsicHeight, so a LayoutBuilder here would fail.
        child: Stack(
          children: [
            if (vertical)
              Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const AspectRatio(
                    aspectRatio: EpisodeCard._thumbnailAspectRatio,
                  ),
                  SizedBox(
                    height: LayoutConstants.spacingSm + shape.labelRowHeight,
                  ),
                ],
              )
            else
              SizedBox(
                width: double.infinity,
                height: math.max(
                  EpisodeCard._thumbnailWidth /
                      EpisodeCard._thumbnailAspectRatio,
                  shape.labelRowHeight,
                ),
              ),
            Positioned.fill(child: ShimmerPlaceholder(shapeBorder: shape)),
          ],
        ).withEpisodeTrackWidth(maxContentWidth),
      ),
    );
  }
}

/// One themed shimmer per card, rather than a ticker/shader for every line
/// and action. The layout mirrors the still, labels and action column in
/// [EpisodeCard] without mounting inert controls or real content.
class _EpisodeLoadingShape extends ShapeBorder {
  const _EpisodeLoadingShape({
    required this.rtl,
    required this.vertical,
    required this.titleHeight,
    required this.descriptionHeight,
    required this.descriptionWidth,
    required this.showComments,
  });

  final bool rtl;
  final bool vertical;
  final double titleHeight;
  final double descriptionHeight;
  final double descriptionWidth;
  final bool showComments;

  double get labelRowHeight {
    final labelsHeight =
        titleHeight +
        (descriptionHeight > 0
            ? LayoutConstants.spacingXs + descriptionHeight
            : 0);
    const slot = EpisodeActionChip.defaultSize;
    final actionsHeight = showComments
        ? 2 * slot + EpisodeCard._actionSpacing
        : slot;
    return math.max(labelsHeight, actionsHeight);
  }

  @override
  Path getOuterPath(Rect rect, {TextDirection? textDirection}) {
    final path = Path();
    double x(double start, double span) =>
        rtl ? rect.right - start - span : rect.left + start;

    void bar(
      double start,
      double top,
      double span,
      double height,
      double radius,
    ) {
      if (span <= 0 || height <= 0) return;
      path.addRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(x(start, span), rect.top + top, span, height),
          Radius.circular(radius),
        ),
      );
    }

    final width = rect.width;
    final thumbnailWidth = vertical
        ? width
        : math.min(EpisodeCard._thumbnailWidth, width / 2);
    final thumbnailHeight = thumbnailWidth / EpisodeCard._thumbnailAspectRatio;
    final actionSlot = math.min(EpisodeActionChip.defaultSize, width / 4);
    final labelsTop = vertical
        ? thumbnailHeight + LayoutConstants.spacingSm
        : 0.0;
    bar(0, 0, thumbnailWidth, thumbnailHeight, EpisodeCard._thumbnailRadius);
    final labelsStart = vertical
        ? 0.0
        : thumbnailWidth + LayoutConstants.spacingMd;
    final labelsWidth =
        width - labelsStart - actionSlot - LayoutConstants.spacingXs;
    bar(
      labelsStart,
      labelsTop,
      math.min(96.0, labelsWidth * 0.4),
      titleHeight,
      4,
    );
    bar(
      labelsStart,
      labelsTop + titleHeight + LayoutConstants.spacingXs,
      labelsWidth * descriptionWidth,
      descriptionHeight,
      4,
    );

    final circleSize = math.min(16.0, actionSlot);
    if (circleSize > 0) {
      final left = x(width - (actionSlot + circleSize) / 2, circleSize);
      final top = rect.top + labelsTop + (actionSlot - circleSize) / 2;
      path.addOval(Rect.fromLTWH(left, top, circleSize, circleSize));
      if (showComments) {
        path.addOval(
          Rect.fromLTWH(
            left,
            top + actionSlot + EpisodeCard._actionSpacing,
            circleSize,
            circleSize,
          ),
        );
      }
    }
    return path;
  }

  @override
  Path getInnerPath(Rect rect, {TextDirection? textDirection}) =>
      getOuterPath(rect, textDirection: textDirection);

  @override
  EdgeInsetsGeometry get dimensions => EdgeInsets.zero;

  @override
  ShapeBorder scale(double t) => this;

  @override
  void paint(Canvas canvas, Rect rect, {TextDirection? textDirection}) {}

  // ShimmerPlaceholder can retain the same ShapeDecoration across rebuilds.
  @override
  bool operator ==(Object other) =>
      other is _EpisodeLoadingShape &&
      rtl == other.rtl &&
      vertical == other.vertical &&
      titleHeight == other.titleHeight &&
      descriptionHeight == other.descriptionHeight &&
      descriptionWidth == other.descriptionWidth &&
      showComments == other.showComments;

  @override
  int get hashCode => Object.hash(
    rtl,
    vertical,
    titleHeight,
    descriptionHeight,
    descriptionWidth,
    showComments,
  );
}

class EpisodeCard extends HookConsumerWidget {
  static const double _thumbnailAspectRatio = 16 / 9;
  static const double _thumbnailWidth = 140;
  static const double _thumbnailRadius = 8;
  static const double _focusedBorderWidth = 2;
  static const double _actionSpacing = 8;

  /// Fits the rail's image, two title lines and download/comment controls,
  /// including the thicker focus border and the viewer's text scale.
  static double railHeight(BuildContext context, {required double width}) {
    final theme = Theme.of(context);
    double textHeight(TextStyle? style, int lines) {
      final painter = TextPainter(
        text: TextSpan(
          text: List.filled(lines, 'الحلقة').join('\n'),
          style: style,
        ),
        textDirection: TextDirection.rtl,
        textScaler: MediaQuery.textScalerOf(context),
        maxLines: lines,
      )..layout();
      final height = painter.height;
      painter.dispose();
      return height;
    }

    final labelsHeight =
        textHeight(
          theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.bold),
          1,
        ) +
        2 +
        textHeight(
          theme.textTheme.bodySmall?.copyWith(
            fontWeight: FontWeight.w500,
            height: 1.25,
          ),
          2,
        );
    const actionsHeight = EpisodeActionChip.defaultSize * 2 + _actionSpacing;
    final contentHeight = labelsHeight > actionsHeight
        ? labelsHeight
        : actionsHeight;
    const insets = (LayoutConstants.spacingSm + _focusedBorderWidth) * 2;
    return (insets +
            (width - insets) / _thumbnailAspectRatio +
            LayoutConstants.spacingSm +
            contentHeight)
        .ceilToDouble();
  }

  final Episode episode;
  final MultimediaItem parentItem;
  final double? width;
  final bool isCurrent;
  final VoidCallback? onPlay;
  final ({bool active, bool selected, VoidCallback toggle})? selection;

  /// Drops the panel and the outline, leaving the still and the words on the
  /// page itself.
  ///
  /// A column of cards down a whole page is a column of boxes; read as a
  /// list, the episodes want nothing drawn around them. Being chosen or
  /// focused still fills the row, since that has to be visible.
  final bool plain;

  /// Whether the episode's own summary is shown under its title.
  ///
  /// A row to flick along has a fixed height, and a summary that runs to two
  /// lines on one episode and none on the next would either overflow it or
  /// leave it padded out for the worst case.
  final bool showDescription;

  /// Stacks the still above the words instead of setting them side by side.
  ///
  /// Side by side is right for a list read top to bottom, where the still is
  /// a thumbnail beside the title. In a row to flick along or a wall of
  /// cards, the still is the thing being looked at and wants the full width
  /// of the card, with the title underneath it.
  final bool vertical;

  /// Limit the inner still, caption and actions while keeping the full row
  /// interactive and preserving its existing CardFlight surface.
  final double? maxContentWidth;

  const EpisodeCard({
    super.key,
    required this.episode,
    required this.parentItem,
    this.width,
    this.plain = false,
    this.vertical = false,
    this.showDescription = true,
    this.isCurrent = false,
    this.onPlay,
    this.selection,
    this.maxContentWidth,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;

    // Progress, focus and selection can rebuild a card without changing its
    // raw episode labels. The two display lines have independent inputs.
    final english = appUsesEnglish(context);
    final episodeTitle = useMemoized(
      () => episodeCreativeDisplayTitle(
        english: english,
        title: episode.name,
        aniZipEnglishTitle: episode.aniZipEnglishTitle,
      ),
      [english, episode.name, episode.aniZipEnglishTitle],
    );
    final rawEpisodeNumberLabel = useMemoized(
      () => formatEpisodePrimaryLabel(
        episode: episode.episode,
        isFinal: episode.isFinal,
        serverName: episode.serverName,
      ),
      [episode.episode, episode.isFinal, episode.serverName],
    );
    final episodeNumberLabel = english
        ? englishCatalogEpisodeLabel(rawEpisodeNumberLabel)
        : rawEpisodeNumberLabel;
    final hasPrimaryLabel = episodeNumberLabel.isNotEmpty;
    final hasServerName = episodeTitle.isNotEmpty;
    final historyRepo = ref.watch(historyRepositoryProvider);
    ref.watch(watchHistoryProvider);
    ref.watch(episodeWatchRevisionProvider);
    ref.watch(accountDataRevisionProvider);
    final episodeWatchRepo = ref.watch(episodeWatchRepositoryProvider);

    final explicitWatchState = episodeExplicitStateFor(
      episodeWatchRepo,
      parentItem,
      episode,
    );
    // A visible explicit mark is authoritative, including false. Do not
    // resolve the same local digest again just to find the watch status.
    final isWatched =
        explicitWatchState ??
        episodeIsWatchedFor(episodeWatchRepo, parentItem, episode);
    // A watched row paints a full meter and the watched badge regardless
    // of saved progress or the last episode. Read those only when needed.
    final watch = episode.watchPresentation(
      l10n,
      isWatched ? null : historyRepo.getWatchHistoryItem(parentItem),
      isWatched
          ? 0.0
          : episode.historyProgress(historyRepo, parentItem).progress,
      isWatched: isWatched,
      explicitWatchState: explicitWatchState,
    );

    final download = useEpisodeDownloadAction(
      context,
      ref,
      parentItem,
      episode,
    );
    final detailsProvider = detailsControllerProvider(
      detailsControllerKey(parentItem),
    );
    final selectionKey = episodeSelectionKey(episode);
    final (isSelectionMode, isSelected) = selection == null
        ? ref.watch(
            detailsProvider.select(
              (state) => (
                state.selectedEpisodeKeys.isNotEmpty,
                state.selectedEpisodeKeys.contains(selectionKey),
              ),
            ),
          )
        : (selection!.active, selection!.selected);

    final isFocused = useState(false);
    // A TV reports a desktop-width logical size, so width alone cannot tell
    // a remote-driven screen from a mouse-driven one; the leanback profile
    // can. It decides whether the small actions join D-pad traversal.
    final isTv = ref.watch(
      deviceProfileProvider.select(
        (state) => state.asData?.value.isTv ?? false,
      ),
    );
    final downloadFocusNode = useFocusNode(debugLabel: 'ep_download');
    final bodyFocusNode = useFocusNode(debugLabel: 'ep_body');
    final theme = Theme.of(context);
    final primary = theme.colorScheme.primary;
    final normalCardColor = theme.colorScheme.surfaceContainerLow;
    final watchedCardColor = Color.alphaBlend(
      Colors.black.withValues(
        alpha: theme.brightness == Brightness.dark ? 0.30 : 0.14,
      ),
      normalCardColor,
    );
    final episodeNumberStyle = Theme.of(context).textTheme.titleSmall?.copyWith(
      fontWeight: FontWeight.bold,
      color: isWatched && !isCurrent
          ? theme.colorScheme.onSurface.withValues(alpha: 0.65)
          : theme.colorScheme.onSurface,
    );

    void updateSelection() {
      HapticFeedback.selectionClick();
      final rowSelection = selection;
      if (rowSelection != null) {
        rowSelection.toggle();
      } else {
        ref.read(detailsProvider.notifier).toggleEpisodeSelection(episode);
      }
    }

    void handleEpisodeTap() {
      if (selection?.active ??
          ref.read(detailsProvider).selectedEpisodeKeys.isNotEmpty) {
        updateSelection();
        return;
      }
      final play = onPlay;
      if (play != null) {
        // The episode page switches streams in place, not via a new route.
        play();
      } else {
        CardFlight.run(
          context,
          () => ref
              .read(detailsProvider.notifier)
              .handlePlayPress(context, parentItem, specificEpisode: episode),
          identity: (episode.season, episode.episode),
        );
      }
    }

    final selectKeyDown = useRef(false);
    final longPressTriggered = useRef(false);

    final card = Focus(
      // Passive observer — the body Focus below is the card's one focus
      // target (its onKeyEvent owns OK/long-press), and traversal can move
      // from it into the small actions, which are its descendants.
      canRequestFocus: false,
      skipTraversal: true,
      onFocusChange: (f) {
        isFocused.value = f;
        if (!f) {
          selectKeyDown.value = false;
          longPressTriggered.value = false;
        }
        if (f) {
          // Center the focused episode in the viewport when reachable.
          WidgetsBinding.instance.addPostFrameCallback((_) {
            final ctx = FocusManager.instance.primaryFocus?.context;
            final ro = ctx?.findRenderObject();
            if (ctx != null && ctx.mounted && ro != null) {
              Scrollable.maybeOf(ctx)?.position.ensureVisible(
                ro,
                alignment: 0.5,
                duration: const Duration(milliseconds: 380),
                curve: Curves.fastOutSlowIn,
              );
            }
          });
        }
      },
      child: Focus(
        focusNode: bodyFocusNode,
        onKeyEvent: (node, event) {
          // Menu key → trigger download immediately.
          final isMenu =
              event.logicalKey == LogicalKeyboardKey.contextMenu ||
              event.logicalKey == LogicalKeyboardKey.f10;
          if (event is KeyDownEvent && isMenu) {
            download.onPressed();
            return KeyEventResult.handled;
          }

          // Select / Enter / Space → long-press detection via KeyRepeatEvent.
          if (event.logicalKey == LogicalKeyboardKey.select ||
              event.logicalKey == LogicalKeyboardKey.enter ||
              event.logicalKey == LogicalKeyboardKey.space) {
            if (event is KeyDownEvent) {
              selectKeyDown.value = true;
              longPressTriggered.value = false;
              return KeyEventResult.handled;
            } else if (event is KeyRepeatEvent) {
              if (selectKeyDown.value && !longPressTriggered.value) {
                longPressTriggered.value = true;
                updateSelection();
              }
              return KeyEventResult.handled;
            } else if (event is KeyUpEvent) {
              if (selectKeyDown.value && !longPressTriggered.value) {
                // Short press plays normally, or toggles when selecting.
                handleEpisodeTap();
              }
              selectKeyDown.value = false;
              longPressTriggered.value = false;
              return KeyEventResult.handled;
            }
          }

          return KeyEventResult.ignored;
        },
        child: InkWell(
          // The body Focus above is the single D-pad stop for the card;
          // the inkwell only handles touch and the semantic tap action.
          canRequestFocus: false,
          onTap: handleEpisodeTap,
          onLongPress: updateSelection,
          borderRadius: BorderRadius.circular(12),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            width: width,
            decoration: BoxDecoration(
              color: isSelected
                  ? primary.withValues(alpha: 0.24)
                  : isFocused.value || isCurrent
                  ? primary.withValues(alpha: 0.18)
                  : plain
                  ? Colors.transparent
                  : isWatched
                  ? watchedCardColor
                  : normalCardColor,
              borderRadius: BorderRadius.circular(12.0),
              border: Border.all(
                color: isSelected || isFocused.value
                    ? primary
                    : plain
                    ? Colors.transparent
                    : Theme.of(context).dividerColor.withValues(
                        alpha: Theme.of(context).brightness == Brightness.dark
                            ? 0.1
                            : 0.5,
                      ),
                width: isSelected || isFocused.value
                    ? (isTv ? 1.5 : _focusedBorderWidth)
                    : 1,
              ),
            ),
            clipBehavior: Clip.antiAlias,
            padding: const EdgeInsets.all(LayoutConstants.spacingSm),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (vertical)
                  _buildThumbnail(
                    context,
                    watch.progress,
                    watch.statusBadge,
                    isWatched: isWatched,
                    width: double.infinity,
                  ),
                if (vertical) const SizedBox(height: LayoutConstants.spacingSm),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (!vertical) ...[
                      _buildThumbnail(
                        context,
                        watch.progress,
                        watch.statusBadge,
                        isWatched: isWatched,
                      ),
                      const SizedBox(width: LayoutConstants.spacingMd),
                    ],
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            textDirection: TextDirection.rtl,
                            children: [
                              if (hasPrimaryLabel)
                                Flexible(
                                  child: Text(
                                    episodeNumberLabel,
                                    style: episodeNumberStyle,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              if (episode.isFiller) ...[
                                const SizedBox(width: 8),
                                buildEpisodeFillerBadge(),
                              ],
                            ],
                          ),
                          if (hasServerName) ...[
                            const SizedBox(height: 2),
                            Text(
                              episodeTitle,
                              style: Theme.of(context).textTheme.bodySmall
                                  ?.copyWith(
                                    fontWeight: FontWeight.w500,
                                    color: theme.colorScheme.onSurfaceVariant
                                        .withValues(
                                          alpha: isWatched ? 0.55 : 0.72,
                                        ),
                                    height: 1.25,
                                  ),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(width: LayoutConstants.spacingXs),
                    // Small actions (download, and on TV comments/report).
                    // The arrow back toward the body (Left in LTR, Right
                    // in RTL) returns focus to it via the action
                    // wrapper's onKeyEvent.
                    if (isSelectionMode)
                      SizedBox(
                        height: vertical
                            ? 30
                            : _thumbnailWidth / _thumbnailAspectRatio,
                        width: 30,
                        child: Center(
                          child: Icon(
                            isSelected
                                ? Icons.check_circle_rounded
                                : Icons.radio_button_unchecked_rounded,
                            color: isSelected
                                ? primary
                                : theme.colorScheme.onSurfaceVariant,
                            size: 30,
                          ),
                        ),
                      )
                    else
                      _buildActionButtons(
                        context,
                        ref,
                        download: download.button,
                        onDownloadPressed: download.onPressed,
                        downloadFocusNode: downloadFocusNode,
                        bodyFocusNode: bodyFocusNode,
                        isTv: isTv,
                      ),
                  ],
                ).withEpisodeTrackWidth(maxContentWidth),
                if (showDescription &&
                    episode.description != null &&
                    episode.description!.isNotEmpty) ...[
                  const SizedBox(height: LayoutConstants.spacingSm),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4.0),
                    child: Text(
                      episode.description!,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: Theme.of(context).colorScheme.onSurfaceVariant
                            .withValues(alpha: 0.8),
                        height: 1.4,
                      ),
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
    final surface = Semantics(
      selected: isCurrent || isSelected ? true : null,
      child: card,
    );
    // A row already inside the player changes streams without navigation.
    return onPlay == null ? CardFlightSource(child: surface) : surface;
  }

  Widget _buildActionButtons(
    BuildContext context,
    WidgetRef ref, {
    required Widget download,
    required VoidCallback onDownloadPressed,
    required FocusNode downloadFocusNode,
    required FocusNode bodyFocusNode,
    required bool isTv,
  }) {
    // A TV's logical width reads as desktop, but it has no pointer: the
    // small actions must join D-pad traversal there instead of being
    // excluded like a mouse-driven desktop's. They are always drawn (no
    // hover gate), so a focused action is a visible one. Phone behavior is
    // unchanged: download focusable, comments/report touch-only.
    final downloadAction = context.isDesktop && !isTv
        ? ExcludeFocus(child: download)
        : _FocusableActionWrapper(
            focusNode: downloadFocusNode,
            bodyFocusNode: bodyFocusNode,
            onActivate: onDownloadPressed,
            child: download,
          );
    final openComments = episodeCommentsAction(context, parentItem, episode);
    final showWitanimeReport = parentItem.provider == WitanimeProvider.id;
    if (openComments == null && !showWitanimeReport) return downloadAction;

    void openReport() => unawaited(
      showWitanimeReportDialog(
        context,
        ref,
        title: episodeActionTitle(parentItem, episode),
        targetUrl: episode.url,
      ),
    );

    // On TV the wrapper gives the chip the same unmistakable focus ring as
    // the download icon; elsewhere the chip stays out of traversal.
    Widget secondaryAction(VoidCallback onPressed, Widget chip) => isTv
        ? _FocusableActionWrapper(
            bodyFocusNode: bodyFocusNode,
            onActivate: onPressed,
            child: chip,
          )
        : ExcludeFocus(child: chip);

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        downloadAction,
        if (openComments != null) ...[
          const SizedBox(height: _actionSpacing),
          secondaryAction(
            openComments,
            EpisodeActionChip(
              tooltip: appText(
                context,
                english: 'Episode comments',
                arabic: 'تعليقات الحلقة',
              ),
              icon: Icons.chat_bubble_outline_rounded,
              onPressed: openComments,
            ),
          ),
        ],
        if (showWitanimeReport) ...[
          const SizedBox(height: _actionSpacing),
          secondaryAction(
            openReport,
            EpisodeActionChip(
              tooltip: appText(
                context,
                english: 'Report an issue',
                arabic: 'الإبلاغ عن مشكلة',
              ),
              icon: Icons.flag_outlined,
              onPressed: openReport,
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildThumbnail(
    BuildContext context,
    double progress,
    String? statusBadge, {
    required bool isWatched,
    double? width,
  }) {
    final episodePosterUrl = AppImageFallbacks.optional(episode.posterUrl);
    // Prefer the episode still (AniZip). Falling back through CachedNetworkImage
    // errorWidget to the anime banner caused a visible flash: after leaving
    // the episodes tab the still is evicted, remount treats it as an error,
    // and the in-memory banner paints for a frame before AniZip returns.
    final imageUrl =
        episodePosterUrl ??
        AppImageFallbacks.episode(
          bannerUrl: parentItem.bannerUrl,
          posterUrl: parentItem.posterUrl,
        );
    final placeholderColor = Theme.of(context)
        .colorScheme
        .surfaceContainerHighest;
    final isEpisodeStill = episodePosterUrl != null;
    final reusePortraitArtwork =
        plain &&
        !vertical &&
        ResponsiveBreakpoints.isHandset(context) &&
        !context.isHandsetLandscape;

    Widget buildThumbnailImage(double paintedWidth) {
      if (imageUrl == null || imageUrl.isEmpty) {
        return const ThumbnailErrorPlaceholder();
      }
      return ArtworkDecode(
        paintedWidth: paintedWidth,
        sizeHighQualityToDisplay: true,
        bucketStandardDecode: true,
        builder: (BuildContext context, int? decodeWidth) => CachedNetworkImage(
          imageUrl: imageUrl,
          fit: BoxFit.cover,
          width: double.infinity,
          height: double.infinity,
          memCacheWidth: decodeWidth,
          filterQuality: FilterQuality.medium,
          fadeInDuration: Duration.zero,
          fadeOutDuration: Duration.zero,
          useOldImageOnUrlChange: true,
          placeholder: (_, _) => ColoredBox(color: placeholderColor),
          errorWidget: (_, _, _) => isEpisodeStill
              ? ColoredBox(color: placeholderColor)
              : const ThumbnailErrorPlaceholder(),
        ),
      );
    }

    Widget buildArtwork() => LayoutBuilder(
      builder: (_, constraints) => buildThumbnailImage(
        constraints.hasBoundedWidth ? constraints.maxWidth : _thumbnailWidth,
      ),
    );

    return Stack(
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(_thumbnailRadius),
          child: SizedBox(
            width: width ?? _thumbnailWidth,
            child: AspectRatio(
              aspectRatio: _thumbnailAspectRatio,
              // The still needn't rebuild with badges or selection. Reuse
              // the LayoutBuilder, not dimensions or an image: changes to the
              // actual constraints, DPR or artwork quality still propagate.
              child: reusePortraitArtwork
                  ? HookBuilder(
                      builder: (_) => useMemoized(buildArtwork, [
                        imageUrl,
                        isEpisodeStill,
                        placeholderColor,
                      ]),
                    )
                  : buildArtwork(),
            ),
          ),
        ),
        if (isWatched)
          Positioned.fill(
            child: IgnorePointer(
              child: Container(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(_thumbnailRadius),
                  color: Colors.black.withValues(alpha: 0.28),
                ),
              ),
            ),
          ),
        if (isCurrent)
          const Positioned.fill(
            child: Align(
              child: Icon(
                Icons.play_arrow_rounded,
                color: Colors.white,
                size: 36,
                shadows: [Shadow(color: Colors.black87, blurRadius: 10)],
              ),
            ),
          ),
        if (progress > 0) buildEpisodeWatchProgressOverlay(context, progress),
        if (statusBadge != null)
          buildEpisodeWatchBadgeOverlay(context, statusBadge),
      ],
    );
  }
}

/// Wraps a small episode action so D-pad / Tab focus is unmistakable when
/// it has focus (the chip's default focus ring is too subtle on TV).
///
/// The wrapper itself is a passive observer, like the card's outer Focus:
/// the chip inside is the action's one traversal stop, so there is no
/// second stop on the same rect. [onFocusChange] still reports the
/// descendant's focus, and key events the chip does not consume bubble up
/// to [onKeyEvent] here.
class _FocusableActionWrapper extends StatefulWidget {
  final Widget child;

  /// Observer node; only the download action passes one (it already owns a
  /// node in the card). It is never a traversal target either way.
  final FocusNode? focusNode;
  final FocusNode bodyFocusNode;

  /// The same callback the chip's tap runs, for remote keys the chip's
  /// InkWell does not turn into an activation (the TV select key).
  final VoidCallback onActivate;

  const _FocusableActionWrapper({
    required this.child,
    this.focusNode,
    required this.bodyFocusNode,
    required this.onActivate,
  });

  @override
  State<_FocusableActionWrapper> createState() =>
      _FocusableActionWrapperState();
}

class _FocusableActionWrapperState extends State<_FocusableActionWrapper> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final primary = Theme.of(context).colorScheme.primary;
    return Focus(
      focusNode: widget.focusNode,
      canRequestFocus: false,
      skipTraversal: true,
      includeSemantics: false,
      onFocusChange: (f) => setState(() => _focused = f),
      onKeyEvent: (node, event) {
        // The actions sit at the card row's trailing edge, so the key
        // back toward the body is Left in LTR and Right in RTL (Arabic),
        // where the row mirrors and the actions end up on the left. The
        // opposite arrow is left to traversal, toward the next card.
        final returnKey = Directionality.of(context) == TextDirection.rtl
            ? LogicalKeyboardKey.arrowRight
            : LogicalKeyboardKey.arrowLeft;
        if ((event is KeyDownEvent || event is KeyRepeatEvent) &&
            event.logicalKey == returnKey &&
            widget.bodyFocusNode.canRequestFocus) {
          widget.bodyFocusNode.requestFocus();
          return KeyEventResult.handled;
        }
        // Enter/Space belong to the focused chip's InkWell (Space may only
        // activate on key-up, so handling it here too could run the action
        // twice). The remote's select key is not an InkWell activation, so
        // handle that one explicitly; if a future InkWell consumes it
        // first, this never sees it and the action still runs once.
        if (event is KeyDownEvent &&
            event.logicalKey == LogicalKeyboardKey.select) {
          widget.onActivate();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 120),
        padding: const EdgeInsets.all(2),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(10),
          color: _focused ? primary.withValues(alpha: 0.22) : null,
          border: Border.all(
            color: _focused ? primary : Colors.transparent,
            width: context.isTv ? 1.5 : 2,
          ),
        ),
        child: widget.child,
      ),
    );
  }
}
