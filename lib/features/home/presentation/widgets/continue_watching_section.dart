import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'package:animewitcher/core/account/account_providers.dart'
    show accountDataRevisionProvider;
import 'package:animewitcher/core/account/animewitcher_comment_models.dart'
    show animeWitcherNativeProviderId;
import 'package:animewitcher/core/account/animewitcher_sync_ids.dart';
import 'package:animewitcher/core/domain/entity/multimedia_item.dart'
    show MultimediaContentType;
import 'package:animewitcher/core/utils/responsive_breakpoints.dart';
import 'package:animewitcher/core/extensions/extension_manager.dart';
import 'package:animewitcher/core/router/app_router.dart' show OpenDetailsRoute;
import 'package:animewitcher/core/utils/layout_constants.dart';
import 'package:animewitcher/core/utils/localized_text.dart';

import 'package:animewitcher/features/details/presentation/playback_launcher.dart';
import 'package:animewitcher/features/home/presentation/widgets/continue_watching_card.dart';
import 'package:animewitcher/features/home/presentation/widgets/home_section_header.dart';
import 'package:animewitcher/features/library/presentation/history_provider.dart';
import 'package:animewitcher/shared/widgets/card_flight.dart'
    show CardFlightSourceRegistry;
import 'package:animewitcher/shared/widgets/confirm_dialog.dart';
import 'package:animewitcher/shared/widgets/desktop_scroll_wrapper.dart';
import 'package:animewitcher/shared/widgets/paged_rail.dart';
import 'package:animewitcher/l10n/generated/app_localizations.dart';
import 'package:animewitcher/core/services/notification_service.dart';

import 'resume_history_owner.dart';

class ContinueWatchingSection extends ConsumerStatefulWidget {
  final String title;
  final List<HistoryItem> items;
  final bool usesLiveHistory;
  final double? topPadding;

  const ContinueWatchingSection({
    super.key,
    required this.title,
    required this.items,
    this.usesLiveHistory = false,
    this.topPadding,
  });

  @override
  ConsumerState<ContinueWatchingSection> createState() =>
      _ContinueWatchingSectionState();
}

class _ContinueWatchingSectionState
    extends ConsumerState<ContinueWatchingSection> {
  final ScrollController _scrollController = ScrollController();
  late _ResumeSlots _slots = _ResumeSlots(widget.items);
  CardFlightSourceRegistry? _flightSources;
  int? _sourceRevision;
  bool Function()? _pendingResume;
  bool _clearing = false;
  bool _saving = false;

  // TV long-press OK opens details instead of the card's actions sheet.
  // The card file owns tap/long-press, so the section observes the remote
  // key at the root handler (which runs before focus dispatch) and
  // swallows the repeat/up pair only when it acts. Short OK is untouched:
  // it still reaches the card and resumes directly from the saved
  // position via playFromContinueWatching.
  HistoryItem? _focusedHistory;
  LogicalKeyboardKey? _heldSelectKey;
  bool _longPressHandled = false;
  bool _openingDetails = false;

  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_onRemoteKey);
  }

  bool _onRemoteKey(KeyEvent event) {
    if (!mounted || !context.isTv) return false;
    final key = event.logicalKey;
    if (key != LogicalKeyboardKey.select &&
        key != LogicalKeyboardKey.enter) {
      return false;
    }
    if (event is KeyDownEvent) {
      if (_focusedHistory != null) {
        _heldSelectKey = key;
        _longPressHandled = false;
      }
      return false;
    }
    if (event is KeyRepeatEvent) {
      if (_heldSelectKey != key) return false;
      if (_longPressHandled) return true;
      final history = _focusedHistory;
      if (history == null || !widget.items.contains(history)) return false;
      _longPressHandled = true;
      if (!_openingDetails &&
          _pendingResume == null &&
          TickerMode.getValuesNotifier(context).value.enabled) {
        _openingDetails = true;
        history.item.openDetails(context).whenComplete(() {
          _openingDetails = false;
        });
      }
      // Swallow the repeat so the card does not also open its sheet, and
      // the matching key-up below so it does not resume on release.
      return true;
    }
    if (event is KeyUpEvent && _heldSelectKey == key) {
      final handled = _longPressHandled;
      _heldSelectKey = null;
      _longPressHandled = false;
      return handled;
    }
    return false;
  }

  int get _catalogRevision =>
      ref.read(accountDataRevisionProvider.notifier).catalogRevision;

  // The sliver can discard an episode while playback covers the shelf.
  // Recover only its uninterrupted, unambiguous slot in this same catalog.
  CardFlightSourceRegistry _currentSources() {
    final revision = _catalogRevision;
    if (_sourceRevision != revision) {
      _flightSources?.dispose();
      _sourceRevision = revision;
      _flightSources = CardFlightSourceRegistry(
        (id) => id is _ResumeKey && _slots.indexOf(id) != null,
        isCurrentScope: () => _catalogRevision == revision,
      );
    }
    return _flightSources!;
  }

  static Object _identity(HistoryItem history) {
    final work = history.item;
    return (work.provider, work.contentType, work.url);
  }

  @override
  void didUpdateWidget(covariant ContinueWatchingSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (identical(oldWidget.items, widget.items)) return;
    final previous = _slots;
    _slots = _ResumeSlots(widget.items, previous);
    if (!_scrollController.hasClients ||
        _scrollController.offset <= 0 ||
        oldWidget.items.isEmpty ||
        widget.items.isEmpty ||
        _identity(oldWidget.items.first) == _identity(widget.items.first)) {
      return;
    }
    // A replacement history should begin at the newest entry, not inherit
    // an unrelated scroll position. Ordinary removals and updates stay put.
    if (_slots.overlaps(previous)) return;
    final feed = widget.items;
    final priorOffset = _scrollController.offset;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted &&
          identical(widget.items, feed) &&
          _scrollController.hasClients &&
          _scrollController.offset == priorOffset) {
        _scrollController.jumpTo(0);
      }
    });
  }

  Future<void> _resumeFromSlot(
    BuildContext card,
    HistoryItem history,
    _ResumeKey key,
  ) async {
    if (_pendingResume?.call() == true ||
        !TickerMode.getValuesNotifier(context).value.enabled) {
      return;
    }
    final delegate = GoRouter.maybeOf(context)?.routerDelegate;
    final location = delegate?.currentConfiguration;
    final route = ModalRoute.of(context);
    final account = ref.read(accountDataRevisionProvider.notifier);
    var revision = account.catalogRevision;
    var retired = false;

    // Home's own ModalRoute stays current in a retained, inactive shell tab.
    void onNavigation() {
      if (delegate?.currentConfiguration != location) retired = true;
    }

    delegate?.addListener(onNavigation);
    final accountChanges = ref.listenManual(accountDataRevisionProvider, (
      _,
      next,
    ) {
      if (account.catalogRevision == revision) return;
      revision = account.catalogRevision;
      if (!account.isProfileUpdate(next)) retired = true;
    });
    final sourceChanges = ref.listenManual(
      activeProviderProvider.select((source) => source?.packageName),
      (_, _) => retired = true,
    );
    // The verified-file lookup can finish before the next layout. Distinguish
    // a true replacement in the live history from moving the same slot.
    final historyChanges = ref.listenManual(continueWatchingProvider, (
      _,
      next,
    ) {
      if (!mounted || retired || identical(widget.items, next)) return;
      if (_ResumeSlots(next, _slots).indexOf(key) == null) retired = true;
    }, fireImmediately: true);
    bool ownsIntent() => mounted && !retired && _slots.indexOf(key) != null;
    final owner = ownsIntent;
    _pendingResume = owner;

    try {
      await ref
          .read(playbackLauncherProvider)
          .playFromContinueWatching(
            card,
            history,
            ownerContext: context,
            canContinue: owner,
          );
    } catch (_) {
      if (ownsIntent() && (route?.isCurrent ?? true)) rethrow;
    } finally {
      if (identical(_pendingResume, owner)) _pendingResume = null;
      historyChanges.close();
      sourceChanges.close();
      accountChanges.close();
      delegate?.removeListener(onNavigation);
    }
  }

  Future<void> _clearContinueWatching() async {
    if (_clearing) return;
    final l10n = AppLocalizations.of(context)!;
    final queue = l10n.continueWatching;
    final route = ModalRoute.of(context);
    final source = ref.read(activeProviderProvider)?.packageName;
    final owner = ResumeHistoryOwner(ref);
    final works = widget.items.map(_identity).toSet();
    setState(() => _clearing = true);
    try {
      final confirmed = await showConfirmDialog(
        context,
        title: appText(
          context,
          english: 'Clear this list?',
          arabic: 'مسح القائمة؟',
        ),
        subject: queue,
        message: appText(
          context,
          english: 'This keeps your watch history.',
          arabic: 'لن يُمسح سجل المشاهدة.',
        ),
        confirmLabel: l10n.clearAll,
        cancelLabel: l10n.cancel,
      );
      if (!confirmed || !mounted || !owner.current) return;
      final notifications = ref.read(notificationServiceProvider);
      // The clear command acts on all current works. An intervening history
      // sync may have added entries that weren't included in this approval.
      if (widget.items.any((entry) => !works.contains(_identity(entry)))) {
        if (route?.isCurrent ?? true) {
          notifications.showError(
            appText(
              context,
              english: '$queue changed. Review it and try again.',
              arabic: 'تغيّرت قائمة «$queue». راجعها وحاول مجددًا.',
            ),
          );
        }
        return;
      }
      setState(() => _saving = true);
      final notifier = ref.read(continueWatchingProvider.notifier);
      try {
        await notifier.clearAllFor(source);
        if (mounted && owner.current && (route?.isCurrent ?? true)) {
          notifications.showSuccess(
            appText(
              context,
              english: '$queue cleared',
              arabic: 'تم مسح «$queue»',
            ),
          );
        }
      } catch (_) {
        if (mounted && owner.current && (route?.isCurrent ?? true)) {
          notifications.showError(
            appText(
              context,
              english: 'Could not clear $queue. Try again.',
              arabic: 'تعذّر مسح «$queue». حاول مجددًا.',
            ),
          );
        }
      }
    } finally {
      owner.close();
      if (mounted) {
        setState(() {
          _clearing = false;
          _saving = false;
        });
      }
    }
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_onRemoteKey);
    _flightSources?.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.items.isEmpty) return const SizedBox.shrink();

    final sources = _currentSources();
    final isTv = context.isTv;
    // The TV's logical size is 960x540, so isTabletOrLarger is false
    // there and the shelf silently used phone sizing (280 wide). TV
    // gets the wide card explicitly: 360 wide at a true 16:9.
    final isLarge = isTv || context.isTabletOrLarger;

    final preferredWidth = isTv ? 288.0 : isLarge ? 360.0 : 280.0;
    final scaler = MediaQuery.textScalerOf(context);
    // Reserve room for the series, episode and subtitle, including Readex
    // Pro's Arabic line metrics and a clear margin above the progress bar.
    // On TV the height is the 16:9 card (360 * 9/16 = 202.5) plus the
    // rail's 8+8 vertical padding, so the backdrop is never cropped
    // into a wider ratio.
    final listHeight = isTv
        ? preferredWidth * 9 / 16 + 16
        : math.max(
            isLarge ? 200.0 : 150.0,
            (2 * scaler.scale(12) + scaler.scale(14)) * 1.6 + 46,
          );
    final clear = AppLocalizations.of(context)!.clearAll;

    return Directionality(
      textDirection: TextDirection.rtl,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          HomeSectionHeader(
            title: widget.title,
            topPadding: widget.topPadding ?? (isTv ? 10 : 24),
            bottomPadding: isTv ? 4 : 12,
            action: TextButton.icon(
              style: TextButton.styleFrom(
                foregroundColor: Theme.of(context).colorScheme.error,
                minimumSize: const Size(48, 48),
              ).copyWith(
                // Visible ring on TV; see HomeViewAllButton.
                side: context.isTv
                    ? WidgetStateProperty.resolveWith(
                        (states) => states.contains(WidgetState.focused)
                            ? BorderSide(
                                color: Theme.of(context).colorScheme.primary,
                                width: 1.5,
                              )
                            : null,
                      )
                    : null,
              ),
              onPressed: _clearing ? null : _clearContinueWatching,
              icon: Icon(
                _saving ? Icons.hourglass_top_rounded : Icons.delete_outline,
                size: 16,
              ),
              label: Semantics(
                liveRegion: _saving,
                child: Text(
                  _saving
                      ? appText(
                          context,
                          english: 'Clearing…',
                          arabic: 'جارٍ المسح…',
                        )
                      : clear,
                  semanticsLabel: _saving
                      ? appText(
                          context,
                          english: 'Clearing ${widget.title}',
                          arabic: 'جارٍ مسح قائمة ${widget.title}',
                        )
                      : appText(
                          context,
                          english: '$clear, ${widget.title}',
                          arabic: '$clear، ${widget.title}',
                        ),
                ),
              ),
            ),
          ),
          SizedBox(
            height: listHeight,
            child: LayoutBuilder(
              builder: (context, bounds) {
                final inset = isLarge
                    ? LayoutConstants.dashboardContentPadding
                    : 16.0;
                const spacing = 16.0;
                final width = (bounds.maxWidth - inset * 2)
                    .clamp(0.0, preferredWidth)
                    .toDouble();
                final stride = width + spacing;
                return DesktopScrollWrapper(
                  controller: _scrollController,
                  // Nav buttons on desktop only: on TV they are extra
                  // D-pad stops floating over the rail, and Left/Right
                  // already walks the cards.
                  showButtons: isLarge && !context.isTv,
                  // Stride-aligned (one card per click) so the rail's snap
                  // logic doesn't re-animate after a button click.
                  scrollAmount: stride,
                  child: PagedRail(
                    controller: _scrollController,
                    itemExtent: stride,
                    // One stride ahead on TV; see PagedRail.
                    cacheExtent: context.isTv
                        ? stride
                        : isLarge
                        ? 1200
                        : stride * 2,
                    physics: const BouncingScrollPhysics(
                      parent: AlwaysScrollableScrollPhysics(),
                    ),
                    // Each RTL card already includes a trailing gap.
                    padding: EdgeInsets.only(
                      right: inset,
                      left: math.max(0.0, inset - spacing),
                      top: 8,
                      bottom: 8,
                    ),
                    itemCount: widget.items.length,
                    findItemIndexCallback: _slots.indexOf,
                    itemBuilder: (context, index) {
                      final historyItem = widget.items[index];
                      final slot = _slots.keys[index];
                      // itemExtent hands children TIGHT width constraints, so
                      // the SizedBox(width:) would be overridden and the card
                      // would stretch across the whole stride (losing the
                      // 16px gap). Padding deflates the constraints instead.
                      final card = ContinueWatchingCard(
                        historyItem: historyItem,
                        onResume:
                            widget.usesLiveHistory &&
                                slot is _ResumeKey &&
                                historyItem.lastEpisodeUrl
                                        ?.trim()
                                        .isNotEmpty ==
                                    true
                            ? (card, history) =>
                                  _resumeFromSlot(card, history, slot)
                            : null,
                        flightSourceRegistry: sources,
                        flightSourceIdentity: slot is _ResumeKey
                            ? slot.flightIdentity(historyItem)
                            : null,
                        width: width,
                        isLarge: isLarge,
                      );
                      return Padding(
                        key: slot,
                        padding: const EdgeInsetsDirectional.only(end: spacing),
                        // Track which card holds D-pad focus for the TV
                        // long-press handler above. Off TV the tree is
                        // exactly as before.
                        child: context.isTv
                            ? Focus(
                                canRequestFocus: false,
                                skipTraversal: true,
                                includeSemantics: false,
                                onFocusChange: (hasFocus) {
                                  if (hasFocus) {
                                    _focusedHistory = historyItem;
                                  } else if (identical(
                                    _focusedHistory,
                                    historyItem,
                                  )) {
                                    _focusedHistory = null;
                                  }
                                },
                                child: card,
                              )
                            : card,
                      );
                    },
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

// The lazy list moves the outer keyed child. Keeping a key only on the card
// below Padding would dispose its live paint source at the old index.
final class _ResumeKey extends LocalKey {
  _ResumeKey(this.id);
  final Object id;

  Object flightIdentity(HistoryItem history) {
    // With no episode URL, the chooser may resolve a different episode.
    // Keep the mounted card scoped, but never lend this work-only identity
    // to a replacement render box. Only a slot key permits recovery.
    final kind = history.item.contentType;
    if ((kind == MultimediaContentType.anime ||
            kind == MultimediaContentType.series) &&
        history.lastEpisodeUrl?.trim().isNotEmpty != true) {
      return id;
    }
    return this;
  }
}

final class _ResumeSlots {
  _ResumeSlots(List<HistoryItem> items, [_ResumeSlots? previous]) {
    for (final (index, row) in items.indexed) {
      final item = row.item;
      final url = item.url.trim();
      final nativeId = item.provider == animeWitcherNativeProviderId
          ? AnimeWitcherSyncIds.animeIdFromUrl(url)
          : null;
      final tracking = row.lastEpisodeUrl?.trim() ?? '';
      final id = (
        item.provider,
        item.contentType,
        item.isDubbed,
        nativeId == null ? url : AnimeWitcherSyncIds.mainUrl(nativeId),
      );
      if (url.isEmpty || _positions.containsKey(id)) {
        // Ambiguous bookmarks aren't safe landing sites. Neither copy may
        // take over a previous route, even if the labels happen to match.
        final first = _positions[id];
        if (first != null) keys[first.index] = UniqueKey();
        _positions[id] = null;
        keys.add(UniqueKey());
        continue;
      }

      // Synced bookmarks may acquire the missing season/number on playback.
      // Keep known coordinates across enrichment; some providers reuse URLs.
      final old = previous?._positions[id];
      // Null is missing history, but zero can be a genuine special.
      final season = row.season;
      final number = row.episode;
      bool matches(int? a, int? b) =>
          a == b || (tracking.isNotEmpty && (a == null || b == null));
      final reuse =
          old != null &&
          matches(season, old.season) &&
          matches(number, old.number) &&
          (tracking == old.tracking ||
              ((tracking.isEmpty || old.tracking.isEmpty) &&
                  (number ?? 0) > 0 &&
                  number == old.number &&
                  (season ?? 0) > 0 &&
                  season == old.season));
      final key = reuse ? old.key : _ResumeKey(id);
      keys.add(key);
      _positions[id] = (
        index: index,
        key: key,
        tracking: reuse && tracking.isEmpty ? old.tracking : tracking,
        season: reuse ? season ?? old.season : season,
        number: reuse ? number ?? old.number : number,
      );
    }
  }

  final keys = <Key>[];
  final _positions =
      <
        Object,
        ({
          int index,
          _ResumeKey key,
          String tracking,
          int? season,
          int? number,
        })?
      >{};

  bool overlaps(_ResumeSlots old) =>
      _positions.keys.any(old._positions.containsKey);

  int? indexOf(Key key) {
    if (key is! _ResumeKey) return null;
    final entry = _positions[key.id];
    return entry?.key == key ? entry?.index : null;
  }
}
