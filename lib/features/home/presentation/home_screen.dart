import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/material.dart';

import '../../../core/services/notification_service.dart';

import 'package:animewitcher/shared/widgets/app_side_menu.dart';
import 'package:animewitcher/shared/widgets/tv_side_rail_entry.dart';
import 'package:animewitcher/core/navigation/taskbar_destination.dart';
import 'package:animewitcher/core/navigation/home_tab_reselection.dart';

import '../../settings/presentation/general_settings_provider.dart';

import 'package:animewitcher/shared/widgets/mouse_drag_refresh_indicator.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:animewitcher/core/navigation/app_layout_style.dart';

import 'home_provider.dart';
import 'home_section_preferences.dart';
import 'home_sections_provider.dart';
import 'home_section_titles.dart';
import 'home_state.dart';
import 'latest_episodes_provider.dart';
import '../../manga/presentation/new_chapters_view_all.dart';
import '../../news/presentation/open_news.dart';

import 'package:animewitcher/features/home/presentation/widgets/continue_watching_section.dart';
import 'package:animewitcher/features/library/presentation/history_provider.dart';

import 'widgets/home_hero_carousel.dart';
import 'widgets/home_hero_layout.dart';
import 'widgets/home_poster_rail_layout.dart';
import 'widgets/home_popular_characters_section.dart';
import 'widgets/home_section_header.dart';
import 'widgets/home_watching_episodes.dart';
import 'widgets/latest_manga_chapters_section.dart';
import 'widgets/media_horizontal_list.dart';
import 'view_all_screen.dart';
import '../../../shared/widgets/loading_indicator.dart';

import '../../../l10n/generated/app_localizations.dart';

import 'package:animewitcher/core/account/animewitcher_comment_models.dart'
    show animeWitcherNativeProviderId;
import 'package:animewitcher/core/extensions/extension_manager.dart';
import 'package:animewitcher/core/extensions/home_section_titles.dart'
    show isLatestEpisodesSectionTitle;
import 'package:animewitcher/core/extensions/base_provider.dart';
import 'package:animewitcher/core/extensions/providers/animewitcher_native_provider.dart';
import 'package:animewitcher/core/router/app_router.dart';

import '../../../shared/widgets/shimmer_placeholder.dart';
import '../../../shared/widgets/anime_catalog_shimmer.dart';
import '../../../shared/widgets/apple_liquid_glass.dart';
import '../../../shared/widgets/recoverable_network_state.dart';
import '../../../core/utils/layout_constants.dart';
import '../../../core/utils/responsive_breakpoints.dart';
import '../../../core/providers/device_info_provider.dart';
import 'widgets/news_section.dart';
import '../../../shared/widgets/paged_rail.dart';
import '../../../shared/widgets/taskbar_visibility.dart';

import 'package:animewitcher/features/news/presentation/news_list_screen.dart';
import 'package:animewitcher/features/news/presentation/news_utils.dart';
import 'package:animewitcher/core/domain/entity/manga.dart';
import 'package:animewitcher/core/domain/entity/multimedia_item.dart';
import 'package:animewitcher/features/search/data/mal_rankings.dart';
import 'package:animewitcher/features/manga/presentation/manga_home_prefetch.dart';
import 'package:animewitcher/core/utils/localized_text.dart';

/// One stop-row in Home's TV D-pad sequence: the hero, a section header's
/// actions, a whole rail, or a lone button (retry, refresh). Up/Down move
/// row to row in visual order; Left/Right walk within a row. Geometric
/// traversal skipped rows instead: the full-bleed hero rect overlaps the
/// menu button, view-all sits at the far end edge, off-screen cached
/// cards are candidates, and sections below the sliver cache are not
/// built at all, so Down could jump straight to the dock.
enum _HomeRowKind { hero, header, rail, single }

class _HomeRow {
  const _HomeRow({
    required this.kind,
    required this.key,
    required this.rect,
    required this.contentTop,
    required this.nodes,
  });

  final _HomeRowKind kind;

  /// Identity for remembering the last focused stop in the row: the
  /// rail/header scope node, or the lone button's node.
  final Object key;
  final Rect rect;

  /// [Rect.top] in scroll-content coordinates, stable across scrolling
  /// while searching for a row that is not built yet.
  final double contentTop;
  final List<FocusNode> nodes;
}

class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key});

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

/// Hides the platform scrollbar — replaced by a gradient edge hint.
class _NoScrollbarBehavior extends ScrollBehavior {
  const _NoScrollbarBehavior();

  @override
  ScrollViewKeyboardDismissBehavior getKeyboardDismissBehavior(
    BuildContext context,
  ) => ScrollViewKeyboardDismissBehavior.onDrag;

  @override
  Widget buildScrollbar(
    BuildContext context,
    Widget child,
    ScrollableDetails details,
  ) {
    return child;
  }
}

// Section rules depend on ordered titles, not on the cards or late News
// and manga payloads. Keep only title metadata; read row items from the
// current catalogue even when a provider reuses the same keys.
class _HomeCatalogueLayout {
  _HomeCatalogueLayout(Iterable<String> keys) : keys = keys.toList() {
    for (final title in this.keys) {
      final rule = classifyHomeRailTitle(
        title,
        checkLatestEpisodes: latestEpisodesIndex < 0,
        checkMostWatched: mostWatchedIndex < 0,
      );
      if (rule.hidden) continue;
      final index = rails.length;
      if (rule.latestEpisodes) latestEpisodesIndex = index;
      if (rule.mostWatched) mostWatchedIndex = index;
      if (latestAddedIndex < 0 && rule.latestAdded) latestAddedIndex = index;
      ordinalByTitle[title] = index;
      rails.add((title, rule.latestAdded));
    }
  }

  final List<String> keys;
  final rails = <(String, bool)>[];
  final ordinalByTitle = <String, int>{};
  int latestEpisodesIndex = -1;
  int mostWatchedIndex = -1;
  int latestAddedIndex = -1;

  int get newsAfterIndex => mostWatchedIndex >= 0
      ? mostWatchedIndex
      : latestAddedIndex >= 0
      ? latestAddedIndex
      : rails.length - 1;

  ({List<MultimediaItem>? heroMovies, bool hasAnime}) availableContent(
    Map<String, List<MultimediaItem>> data,
  ) {
    final trending = data['Trending'];
    if (trending != null && trending.isNotEmpty) {
      return (heroMovies: trending, hasAnime: true);
    }
    for (final (title, _) in rails) {
      final items = data[title];
      if (items == null || items.isEmpty) continue;
      // The native provider intentionally retains an empty Trending key
      // when a configured carousel fails. Only an absent key can fall back.
      return (heroMovies: trending == null ? items : null, hasAnime: true);
    }
    return (heroMovies: null, hasAnime: false);
  }

  bool matches(Map<String, List<MultimediaItem>> data) {
    if (data.length != keys.length) return false;
    var index = 0;
    for (final title in data.keys) {
      if (title != keys[index++]) return false;
    }
    return true;
  }
}

class _HomeScreenState extends ConsumerState<HomeScreen>
    with AutomaticKeepAliveClientMixin, SingleTickerProviderStateMixin {
  static const _rankingRails = <(MalRanking, String, String)>[
    (MalRanking.airing, 'Trending now', 'رائج الآن'),
    (MalRanking.top, 'Top rated', 'الأفضل'),
    (MalRanking.popular, 'Most watched', 'الأكثر مشاهدة'),
  ];

  final ScrollController _scrollController = ScrollController();
  final ValueNotifier<bool> _showBottomFade = ValueNotifier(false);
  final _refreshIndicatorKey = GlobalKey<RefreshIndicatorState>();
  Future<void>? _refreshFuture;
  Future<void>? _homeReselectionFuture;
  Future<void>? _refreshIndicatorDismissal;
  late final AnimationController _refreshDismissalController;
  _HomeCatalogueLayout? _catalogueLayout;

  // TV D-pad sequence (see _HomeRow). The menu button and hero anchor are
  // owned here so Up/Down can move between them deterministically.
  final _menuFocusNode = FocusNode(debugLabel: 'home menu button');
  final _heroFocusNode = FocusNode(debugLabel: 'home hero');
  final _heroScopeNode = FocusNode(
    debugLabel: 'home hero scope',
    canRequestFocus: false,
    skipTraversal: true,
  );
  final _homeFocusScopeNode = FocusNode(
    debugLabel: 'home tv focus scope',
    canRequestFocus: false,
    skipTraversal: true,
  );
  final _lastFocusedByRow = <Object, FocusNode>{};
  bool _isTv = false;

  /// Vertical room kept clear below the focused row: the 64dp dock,
  /// its 24dp TV bottom inset, and a margin.
  static const double _dockClearance = 100;
  bool _tvNavInFlight = false;

  // Captured in build for the key handlers, which run outside it.
  Size _viewportSize = Size.zero;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    _refreshDismissalController = AnimationController(
      vsync: this,
      duration: kThemeAnimationDuration,
    );
    _scrollController.addListener(_onScroll);
    FocusManager.instance.addListener(_rememberRowFocus);
    // These rails are native-only. Warm them when that source becomes
    // active, without creating unused ranking work for external catalogues.
    ref.listenManual(
      activeProviderProvider.select(
        (source) =>
            source is AnimeWitcherNativeProvider &&
            originalHomeSource(source) == null,
      ),
      (_, nativeActive) {
        if (!nativeActive) return;
        for (final (ranking, _, _) in _rankingRails) {
          ref.read(homeMalRankingPageProvider(ranking).future).ignore();
        }
      },
      fireImmediately: true,
    );
    // Once home has had the network to itself for a while, the manga tab's
    // first page is fetched too, so the tab opens already filled.
    _prefetchTimer = Timer(const Duration(seconds: 6), () {
      if (!mounted || !ref.read(mangaHasOwnTabProvider)) return;
      ref
          .read(mangaHomeWarmupProvider)
          .prefetch(() => mangaCatalogueOf(ref.read(extensionManagerProvider)));
    });
  }

  Timer? _prefetchTimer;

  void _onScroll() {
    if (!_scrollController.hasClients) return;

    // Track gradient edge hint visibility — fades away near the bottom.
    final maxScroll = _scrollController.position.maxScrollExtent;
    final currentScroll = _scrollController.offset;
    final showFade = maxScroll > 0 && currentScroll < maxScroll - 10;
    if (showFade != _showBottomFade.value) {
      _showBottomFade.value = showFade;
    }
  }

  @override
  void dispose() {
    _prefetchTimer?.cancel();
    FocusManager.instance.removeListener(_rememberRowFocus);
    _scrollController.removeListener(_onScroll);
    _scrollController.dispose();
    _menuFocusNode.dispose();
    _heroFocusNode.dispose();
    _heroScopeNode.dispose();
    _homeFocusScopeNode.dispose();
    _refreshDismissalController.dispose();
    _showBottomFade.dispose();
    super.dispose();
  }

  Future<void> _refresh() {
    if (_refreshFuture != null) return _refreshFuture!;
    ref.invalidate(secondaryLatestEpisodesProvider);
    refreshHomeWatchingEpisodes(ref);
    if (originalHomeSource(ref.read(activeProviderProvider)) != null) {
      ref.invalidate(originalHomeConfigurationProvider);
      ref.invalidate(originalHomeCharactersProvider);
    } else {
      for (final (ranking, _, _) in _rankingRails) {
        ref.invalidate(homeMalRankingPageProvider(ranking));
      }
    }
    return _refreshFuture =
        Future.wait<void>([
              ref.read(continueWatchingProvider.notifier).refreshFromServer(),
              ref.read(homeDataProvider.notifier).refreshVisible(),
            ])
            .then<void>((_) {})
            .catchError((Object _) {
              if (!mounted ||
                  !TickerMode.getValuesNotifier(context).value.enabled) {
                return;
              }
              ref
                  .read(notificationServiceProvider)
                  .showToast(
                    message: appText(
                      context,
                      english: 'Unable to refresh. Try again.',
                      arabic: 'تعذر تحديث الصفحة. حاول مرة أخرى.',
                    ),
                    type: ToastType.error,
                    duration: const Duration(seconds: 6),
                    actionLabel: AppLocalizations.of(context)!.retry,
                    onAction: () {
                      if (mounted &&
                          TickerMode.getValuesNotifier(context).value.enabled) {
                        unawaited(_refresh());
                      }
                    },
                  );
            })
            .whenComplete(() {
              _refreshFuture = null;
              if (!mounted) return;
              // Material's show future completes before its scale-out animation.
              _refreshIndicatorDismissal = _refreshDismissalController
                  .forward(from: 0)
                  .orCancel
                  .then<void>((_) async {
                    if (mounted) await WidgetsBinding.instance.endOfFrame;
                  })
                  .catchError((Object _) {});
            });
  }

  void _onHomeTabReselected() {
    (_homeReselectionFuture ??= _scrollToTopAndRefresh().whenComplete(
      () => _homeReselectionFuture = null,
    )).ignore();
  }

  Future<void> _scrollToTopAndRefresh() async {
    if (_scrollController.hasClients) {
      final top = _scrollController.position.minScrollExtent;
      if (MediaQuery.disableAnimationsOf(context)) {
        _scrollController.jumpTo(top);
      } else if (_scrollController.offset != top) {
        await _scrollController.animateTo(
          top,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOutCubic,
        );
      }
    }
    final dismissal = _refreshIndicatorDismissal;
    if (dismissal != null) await dismissal;
    if (!mounted) return;
    final indicator = _refreshIndicatorKey.currentState;
    if (indicator != null) {
      indicator.show().ignore();
    } else {
      await _refresh();
    }
  }

  final _newsArticleOpener = NewsArticleOpener();

  void _openNewsArticle(NewsItem item) {
    unawaited(_newsArticleOpener.open(context, item));
  }

  void _openNewsList(
    BuildContext context,
    AnimeWitcherProvider provider,
    List<NewsItem> items,
  ) {
    // Theme rebuilds of this route must not look like a new news source.
    Future<ProviderNewsPage> loadPage(int offset, int limit) =>
        provider.getNewsPage(offset: offset, limit: limit);

    pushOverTaskbar<void>(
      context,
      MaterialPageRoute<void>(
        builder: (routeContext) => NewsListScreen(
          initialItems: items,
          loadPage: loadPage,
          onAnimeTap: (item) {
            openLinkedNewsAnime(routeContext, provider, item);
          },
        ),
      ),
    );
  }

  HomeState _watchHomeLayout({required bool showNewsOnHome}) {
    ref.watch(
      homeDataProvider.select(
        (state) => switch (state) {
          // A phone only needs to rearrange the catalogue when the News
          // rail appears or disappears. The headlines belong to the rail.
          HomeSuccess(:final data, :final latestManga, :final news) =>
            showNewsOnHome
                ? (data, latestManga, news.isNotEmpty)
                : (data, latestManga),
          _ => state,
        },
      ),
    );
    return ref.read(homeDataProvider);
  }

  // ---------------------------------------------------------------------------
  // TV D-pad sequence: hero -> Play -> each section's rail ->
  // next section's rail ... Header actions (view-all, clear) are
  // asymmetric: Down from the row above SKIPS the header and lands on
  // the section's cards, Up from those cards lands on the header
  // first, Up again reaches the previous row, and Down from the header
  // enters its cards. A header with no rail under it (empty section)
  // is never skipped, or its action would be unreachable. Left/Right
  // walk within a rail (handled by PagedRail) or header row.
  // ---------------------------------------------------------------------------

  /// Row position memory: record every stop focus lands on, not only
  /// the one held when Up/Down leaves the row — leaving via the dock,
  /// menu button, or a pushed page must also return to the same card.
  void _rememberRowFocus() {
    if (!_isTv || !mounted) return;
    final primary = FocusManager.instance.primaryFocus;
    if (primary == null || primary == _menuFocusNode) return;
    if (!primary.ancestors.contains(_homeFocusScopeNode)) return;
    final rows = _collectHomeRows();
    final index = _currentRowIndex(rows, primary);
    if (index < 0) return;
    final row = rows[index];
    if (row.nodes.contains(primary)) {
      _lastFocusedByRow[row.key] = primary;
    }
  }

  /// Index of the row Down/Up from [fromIndex] lands on, or -1 when
  /// there is none in the built rows. Down skips a header whose rail
  /// follows it; Up never skips.
  int _adjacentRowIndex(
    List<_HomeRow> rows,
    int fromIndex, {
    required bool down,
  }) {
    var index = fromIndex + (down ? 1 : -1);
    if (down) {
      while (index >= 0 &&
          index < rows.length &&
          rows[index].kind == _HomeRowKind.header &&
          index + 1 < rows.length &&
          rows[index + 1].kind == _HomeRowKind.rail) {
        index++;
      }
    }
    return index >= 0 && index < rows.length ? index : -1;
  }

  Rect? _focusRect(FocusNode node) {
    final renderObject = node.context?.findRenderObject();
    if (renderObject is RenderBox && renderObject.hasSize) {
      return renderObject.localToGlobal(Offset.zero) & renderObject.size;
    }
    return null;
  }

  List<_HomeRow> _collectHomeRows() {
    final scrollOffset = _scrollController.hasClients
        ? _scrollController.offset
        : 0.0;
    final rows = <_HomeRow>[];
    final heroRect = _focusRect(_heroScopeNode) ?? _focusRect(_heroFocusNode);
    if (heroRect != null &&
        _heroFocusNode.context != null &&
        _heroFocusNode.canRequestFocus) {
      rows.add(
        _HomeRow(
          kind: _HomeRowKind.hero,
          key: _heroScopeNode,
          rect: heroRect,
          contentTop: heroRect.top + scrollOffset,
          nodes: [_heroFocusNode],
        ),
      );
    }
    final grouped = <Object, (_HomeRowKind, FocusNode, List<FocusNode>)>{};
    for (final node in _homeFocusScopeNode.descendants) {
      if (!node.canRequestFocus ||
          node.skipTraversal ||
          node == _menuFocusNode) {
        continue;
      }
      FocusNode? scope;
      var kind = _HomeRowKind.single;
      var inHero = false;
      for (final ancestor in node.ancestors) {
        if (ancestor == _heroScopeNode) {
          inHero = true;
          break;
        }
        if (ancestor is PagedRailFocusScopeNode) {
          scope = ancestor;
          kind = _HomeRowKind.rail;
          break;
        }
        if (ancestor is HomeSectionHeaderFocusScopeNode) {
          scope = ancestor;
          kind = _HomeRowKind.header;
          break;
        }
        if (ancestor == _homeFocusScopeNode) break;
      }
      // Hero stops (anchor, Play) are one row, handled above.
      if (inHero) continue;
      final key = scope ?? node;
      final group = grouped.putIfAbsent(
        key,
        () => (kind, scope ?? node, <FocusNode>[]),
      );
      group.$3.add(node);
    }
    for (final MapEntry(key: key, value: (kind, rectNode, nodes))
        in grouped.entries) {
      final rect = _focusRect(rectNode) ?? _focusRect(nodes.first);
      if (rect == null || rect.isEmpty) continue;
      rows.add(
        _HomeRow(
          kind: kind,
          key: key,
          rect: rect,
          contentTop: rect.top + scrollOffset,
          nodes: nodes,
        ),
      );
    }
    rows.sort((a, b) {
      final byTop = a.contentTop.compareTo(b.contentTop);
      return byTop != 0 ? byTop : a.rect.left.compareTo(b.rect.left);
    });
    return rows;
  }

  int _currentRowIndex(List<_HomeRow> rows, FocusNode primary) {
    if (primary == _heroFocusNode ||
        primary.ancestors.contains(_heroScopeNode)) {
      return rows.indexWhere((row) => row.kind == _HomeRowKind.hero);
    }
    return rows.indexWhere((row) => row.nodes.contains(primary));
  }

  FocusNode? _heroPlayNode() {
    for (final node in _heroScopeNode.descendants) {
      if (node.canRequestFocus &&
          !node.skipTraversal &&
          node != _heroFocusNode) {
        return node;
      }
    }
    return null;
  }

  /// The stop to land on when entering [row]: the remembered stop —
  /// returning to a row lands on the same card, even if the rail has
  /// since scrolled it off-screen horizontally (focusing it centres it
  /// again) — else a rail's first visible card (Home shelves run
  /// right-to-left, so the rightmost visible card), never a cached
  /// off-screen card or a card's nested icon action.
  FocusNode _rowEntryNode(_HomeRow row, {required bool movingDown}) {
    switch (row.kind) {
      case _HomeRowKind.hero:
        // Retrace: coming back up lands on Play, the hero's last stop.
        return movingDown
            ? _heroFocusNode
            : (_heroPlayNode() ?? _heroFocusNode);
      case _HomeRowKind.header:
      case _HomeRowKind.single:
        final rememberedHeader = _lastFocusedByRow[row.key];
        return rememberedHeader != null &&
                row.nodes.contains(rememberedHeader)
            ? rememberedHeader
            : row.nodes.first;
      case _HomeRowKind.rail:
        final width = _viewportSize.width;
        bool visibleHorizontally(FocusNode node) {
          final rect = _focusRect(node);
          return rect != null && rect.right > 0 && rect.left < width;
        }

        final remembered = _lastFocusedByRow[row.key];
        if (remembered != null && row.nodes.contains(remembered)) {
          return remembered;
        }
        final rects = <FocusNode, Rect>{
          for (final node in row.nodes)
            if (_focusRect(node) case final rect?) node: rect,
        };
        bool isMainCard(FocusNode node) {
          final rect = rects[node];
          if (rect == null) return false;
          return !rects.values.any(
            (other) =>
                other != rect &&
                other.width * other.height > rect.width * rect.height &&
                other.contains(rect.center),
          );
        }

        final mainCards = row.nodes.where(isMainCard).toList();
        final visible = mainCards.where(visibleHorizontally).toList();
        final pool = visible.isNotEmpty
            ? visible
            : (mainCards.isNotEmpty ? mainCards : row.nodes);
        pool.sort(
          (a, b) => (rects[b]?.center.dx ?? 0).compareTo(
            rects[a]?.center.dx ?? 0,
          ),
        );
        return pool.first;
    }
  }

  void _focusHomeRow(_HomeRow row, {required bool movingDown}) {
    final node = _rowEntryNode(row, movingDown: movingDown);
    node.requestFocus();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || node.context == null) return;
      final rect = _focusRect(node);
      if (rect == null) return;
      final height = _viewportSize.height;
      if (row.kind == _HomeRowKind.hero) {
        // Scroll the whole hero back to the top, not Play to the top.
        if ((row.rect.top < 0 || row.rect.bottom > height) &&
            _heroScopeNode.context != null) {
          Scrollable.ensureVisible(
            _heroScopeNode.context!,
            alignment: 0,
            duration: const Duration(milliseconds: 150),
            curve: Curves.easeOutCubic,
          );
        }
      } else if (rect.top < 0 ||
          rect.bottom > height - _dockClearance) {
        // CardsWrapper also centres its rail; this covers header actions
        // and plain InkWell cards (news), which do not scroll themselves.
        // The alignment keeps the row's bottom above the dock instead
        // of centring it behind it.
        final available = height - _dockClearance;
        final alignment = row.kind == _HomeRowKind.header
            ? 0.3
            : rect.height >= available
            ? 0.0
            : ((available - rect.height) / (height - rect.height)).clamp(
                0.0,
                0.5,
              );
        Scrollable.ensureVisible(
          node.context!,
          alignment: alignment,
          duration: const Duration(milliseconds: 150),
          curve: Curves.easeOutCubic,
        );
      }
    });
  }

  /// The adjacent row is not built yet (below the sliver cache): scroll
  /// toward it and retry, instead of letting Down jump to the dock or Up
  /// jump to the hero past unbuilt sections.
  Future<void> _scrollAndMoveHomeFocus({
    required bool down,
    required double fromContentTop,
  }) async {
    if (_tvNavInFlight) return;
    _tvNavInFlight = true;
    try {
      for (var attempt = 0; attempt < 6; attempt++) {
        if (!mounted || !_scrollController.hasClients) return;
        final position = _scrollController.position;
        final step = position.viewportDimension * 0.7;
        final target = (position.pixels + (down ? step : -step)).clamp(
          position.minScrollExtent,
          position.maxScrollExtent,
        );
        if ((target - position.pixels).abs() < 1) break;
        await _scrollController.animateTo(
          target,
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOutCubic,
        );
        await WidgetsBinding.instance.endOfFrame;
        if (!mounted) return;
        final rows = _collectHomeRows();
        // First built row in the travel direction, with Down's header
        // skip applied. A header at the edge of the built rows may
        // still gain its rail after another scroll step, so keep
        // revealing instead of landing on it early.
        _HomeRow? next;
        var nextIndex = -1;
        for (var i = 0; i < rows.length; i++) {
          final row = rows[i];
          if (down
              ? row.contentTop > fromContentTop + 1
              : row.contentTop < fromContentTop - 1) {
            next = row;
            nextIndex = i;
            if (down) break;
          }
        }
        if (next != null && down && next.kind == _HomeRowKind.header) {
          if (nextIndex + 1 < rows.length &&
              rows[nextIndex + 1].kind == _HomeRowKind.rail) {
            next = rows[nextIndex + 1];
          } else if (position.pixels < position.maxScrollExtent - 1) {
            next = null;
          }
        }
        if (next != null) {
          _focusHomeRow(next, movingDown: down);
          return;
        }
      }
      // Scrolled to the limit and no further row exists: Down falls
      // through to the dock geometrically; Up stays put (there is no
      // menu button on TV — the dock carries it).
      if (!mounted) return;
      if (down) {
        FocusManager.instance.primaryFocus?.focusInDirection(
          TraversalDirection.down,
        );
      }
    } finally {
      _tvNavInFlight = false;
    }
  }

  void _moveHomeFocus({required bool down}) {
    final primary = FocusManager.instance.primaryFocus;
    if (primary == null) return;
    final rows = _collectHomeRows();
    final index = _currentRowIndex(rows, primary);
    if (index < 0) return;
    final current = rows[index];
    if (current.nodes.contains(primary)) {
      _lastFocusedByRow[current.key] = primary;
    }
    final targetIndex = _adjacentRowIndex(rows, index, down: down);
    if (targetIndex >= 0) {
      // Down's header skip needs the rail built to know it exists. A
      // header at the edge of the built rows with more content below
      // goes through scroll-reveal instead of landing on view-all.
      if (down &&
          rows[targetIndex].kind == _HomeRowKind.header &&
          targetIndex == rows.length - 1 &&
          _scrollController.hasClients &&
          _scrollController.offset <
              _scrollController.position.maxScrollExtent - 1) {
        _scrollAndMoveHomeFocus(
          down: true,
          fromContentTop: current.contentTop,
        ).ignore();
        return;
      }
      _focusHomeRow(rows[targetIndex], movingDown: down);
      return;
    }
    if (!down) {
      // Above the first row there is nothing on TV (no menu button;
      // the dock carries it): scroll-reveal only if sections above
      // are unbuilt, otherwise stay put.
      if (_scrollController.hasClients &&
          _scrollController.offset >
              _scrollController.position.minScrollExtent + 1 &&
          current.kind != _HomeRowKind.hero) {
        _scrollAndMoveHomeFocus(
          down: false,
          fromContentTop: current.contentTop,
        ).ignore();
      }
      return;
    }
    if (_scrollController.hasClients &&
        _scrollController.offset <
            _scrollController.position.maxScrollExtent - 1) {
      _scrollAndMoveHomeFocus(
        down: true,
        fromContentTop: current.contentTop,
      ).ignore();
    } else {
      // Last row at the bottom: geometric Down reaches the dock, whose
      // Up returns here.
      primary.focusInDirection(TraversalDirection.down);
    }
  }

  void _focusFirstHomeRow() {
    final rows = _collectHomeRows();
    final firstIndex = _adjacentRowIndex(rows, -1, down: true);
    if (firstIndex >= 0) {
      _focusHomeRow(rows[firstIndex], movingDown: true);
    } else if (_scrollController.hasClients &&
        _scrollController.offset <
            _scrollController.position.maxScrollExtent - 1) {
      _scrollAndMoveHomeFocus(down: true, fromContentTop: -double.infinity)
          .ignore();
    }
    // No built row and nothing more to reveal: leave focus where it
    // is rather than sending it to a removed stop.
  }

  KeyEventResult _onHomeKeyEvent(FocusNode _, KeyEvent event) {
    if (!_isTv || (event is! KeyDownEvent && event is! KeyRepeatEvent)) {
      return KeyEventResult.ignored;
    }
    final primary = FocusManager.instance.primaryFocus;
    if (primary == null) return KeyEventResult.ignored;
    switch (event.logicalKey) {
      case LogicalKeyboardKey.arrowDown:
        if (primary == _menuFocusNode) {
          _focusFirstHomeRow();
        } else {
          _moveHomeFocus(down: true);
        }
        return KeyEventResult.handled;
      case LogicalKeyboardKey.arrowUp:
        if (primary != _menuFocusNode) _moveHomeFocus(down: false);
        return KeyEventResult.handled;
      case LogicalKeyboardKey.arrowLeft:
      case LogicalKeyboardKey.arrowRight:
        final arrowLeft = event.logicalKey == LogicalKeyboardKey.arrowLeft;
        if (primary == _menuFocusNode) {
          // The menu button sits at the top-left; Right enters content.
          if (!arrowLeft) _focusFirstHomeRow();
          return KeyEventResult.handled;
        }
        // Rails walk their own stops in PagedRail before this handler
        // runs; this covers header actions and any rail whose TV
        // heuristic disagreed with the device profile. Either way the
        // key is consumed so focus cannot jump rows sideways.
        final rows = _collectHomeRows();
        final index = _currentRowIndex(rows, primary);
        if (index >= 0) {
          final row = rows[index];
          if (row.kind == _HomeRowKind.header ||
              row.kind == _HomeRowKind.rail) {
            final sorted = [...row.nodes]
              ..sort(
                (a, b) => (_focusRect(a)?.center.dx ?? 0).compareTo(
                  _focusRect(b)?.center.dx ?? 0,
                ),
              );
            final at = sorted.indexOf(primary);
            final next = at + (arrowLeft ? -1 : 1);
            if (at >= 0 && next >= 0 && next < sorted.length) {
              sorted[next].requestFocus();
            } else if (at >= 0) {
              // Row edge: the arrow toward the TV side rail (Right from
              // the rightmost stop in RTL, Left from the leftmost in
              // LTR) enters the rail. No scope in dock mode, so this
              // is inert there; rails proper handle their own edge in
              // PagedRail before this handler runs.
              final isRtl = Directionality.of(context) == TextDirection.rtl;
              if (arrowLeft != isRtl) {
                TvSideRailEntry.tryEnter(context);
              }
            }
          }
        }
        return KeyEventResult.handled;
      default:
        return KeyEventResult.ignored;
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    ref.listen(homeTabReselectionProvider, (_, _) => _onHomeTabReselected());
    // On a desktop or tablet the shell has its own News button, which reads
    // the latest articles on tap. Only phones render the News rail here.
    final original = ref.watch(
      activeProviderProvider.select(
        (source) => originalHomeSource(source) != null,
      ),
    );
    final showNewsOnHome = original || !appLayoutsAvailable(context);
    final homeDataAsync = _watchHomeLayout(showNewsOnHome: showNewsOnHome);
    // Keep history subscribed from startup, but only rearrange Home when
    // the shelf appears or disappears. Progress updates belong to its cards.
    final hasContinueWatching = ref.watch(
      continueWatchingProvider.select((items) => items.isNotEmpty),
    );
    final hasLargeDeviceProfile = ref.watch(
      deviceProfileProvider.select((state) {
        final profile = state.asData?.value;
        return profile?.isTv == true || profile?.isLargeScreen == true;
      }),
    );
    final isTvProfile = ref.watch(
      deviceProfileProvider.select(
        (state) => state.asData?.value.isTv ?? false,
      ),
    );
    _isTv = isTvProfile || context.isTv;
    _viewportSize = MediaQuery.sizeOf(context);
    final isWidescreen =
        hasLargeDeviceProfile || context.isTv || context.isTabletOrLarger;

    final scaffold = AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: Scaffold(
        // The theme's page colour, so the amber theme reaches home too.
        backgroundColor: Theme.of(context).scaffoldBackgroundColor,
        body: Focus(
          focusNode: _homeFocusScopeNode,
          canRequestFocus: false,
          skipTraversal: true,
          onKeyEvent: _onHomeKeyEvent,
          child: Stack(
            children: [
              Positioned.fill(
                child: _buildBody(
                  context,
                  homeDataAsync,
                  hasContinueWatching: hasContinueWatching,
                  showNewsOnHome: showNewsOnHome,
                  isWidescreen: isWidescreen,
                ),
              ),
              // The side menu's button, over the artwork in the corner
              // the menu comes from. Not on TV: the dock already
              // carries the menu, so the corner button is removed
              // entirely there (no dead D-pad stop).
              if (!_isTv)
                Positioned(
                  top: MediaQuery.viewPaddingOf(context).top + 8,
                  left: 12,
                  child: AppSideMenuButton(
                    overArtwork: true,
                    focusNode: _menuFocusNode,
                    onNavigateDown: _focusFirstHomeRow,
                  ),
                ),
            ],
          ),
        ),
      ),
    );

    if (!appleUsesPersistentLiquidGlassHeader) return scaffold;
    return ApplePersistentGlassHeaderScope(
      branchIndex: TaskbarDestination.home.branchIndex,
      trailingButtons: const <AppleLiquidGlassToolbarButton>[],
      child: scaffold,
    );
  }

  Widget _buildNewsRail(
    BuildContext context,
    AnimeWitcherProvider provider,
    String title,
  ) {
    return Consumer(
      key: const ValueKey<String>('home-news'),
      builder: (_, ref, _) {
        final news = ref.watch(
          homeDataProvider.select(
            (state) => switch (state) {
              HomeSuccess(:final news) => news,
              _ => const <NewsItem>[],
            },
          ),
        );
        return NewsSection(
          title: title,
          items: news,
          onViewAll: () => _openNewsList(context, provider, news),
          onOpen: _openNewsArticle,
          canOpen: (item) => newsArticleUri(item) != null,
          onAnimeTap: (item) {
            openLinkedNewsAnime(context, provider, item);
          },
        );
      },
    );
  }

  SliverChildBuilderDelegate _buildProviderSectionsWithNews(
    BuildContext context,
    Map<String, List<MultimediaItem>> data,
    List<MangaLatestChapter> latestManga,
    AnimeWitcherProvider provider,
    List<Widget> secondaryEpisodeRails,
    _HomeCatalogueLayout layout, {
    required bool hasNews,
    required bool hasManga,
    required List<Widget> rankingRails,
  }) {
    final entries = layout.rails;
    final latestEpisodesIndex = layout.latestEpisodesIndex;
    final newsAfterIndex = layout.newsAfterIndex;

    // Preserve the catalog order and existing insertion priorities without
    // constructing rail widgets/callbacks for rows the sliver never mounts.
    final beforeRail = <int, List<Widget>>{};
    void insert(int before, List<Widget> rows) {
      if (rows.isEmpty) return;
      (beforeRail[before] ??= []).addAll(rows);
    }

    // A provider can publish new manga without labeling any anime shelf
    // "Latest Episodes". In that case the extra rails belong at the start.
    final afterEpisodes = latestEpisodesIndex + 1;
    insert(afterEpisodes, secondaryEpisodeRails);
    if (hasManga) {
      insert(afterEpisodes, [
        LatestMangaChaptersSection(
          title: AppLocalizations.of(context)!.latestChapters,
          items: latestManga,
          onTap: (latest) {
            MangaDetailsRoute(
              $extra: MangaDetailsRouteExtra(item: latest.manga),
            ).push<void>(context);
          },
        ),
      ]);
    }
    if (hasNews) {
      insert(entries.isEmpty ? 0 : newsAfterIndex + 1, [
        _buildNewsRail(
          context,
          provider,
          appText(context, english: 'News', arabic: 'الأخبار'),
        ),
      ]);
    }
    // Keep observing all three ranking seeds from Home rather than starting
    // subscriptions from an individual lazy child.
    insert(entries.isEmpty ? 0 : 1, rankingRails);

    final groups = beforeRail.entries.toList()
      ..sort((a, b) => a.key.compareTo(b.key));
    final sourceId = provider.packageName;
    return SliverChildBuilderDelegate(
      (_, index) {
        var ordinal = index;
        for (final MapEntry(:key, :value) in groups) {
          if (ordinal < key) break;
          if (ordinal < key + value.length) return value[ordinal - key];
          ordinal -= value.length;
        }
        final (title, forcePortrait) = entries[ordinal];
        return _buildMediaSection(
          context,
          provider,
          title,
          data[title]!,
          forcePortrait: forcePortrait,
          highlightWatching:
              ordinal == latestEpisodesIndex &&
              provider.packageName == animeWitcherNativeProviderId,
        );
      },
      childCount:
          entries.length +
          groups.fold(0, (length, group) => length + group.value.length),
      // The former list delegate automatically reconciled keyed rails when
      // rankings or catalog sections arrived above them. Retain that state.
      findChildIndexCallback: (key) {
        if (key is ValueKey<(String, String)> && key.value.$1 == sourceId) {
          final ordinal = layout.ordinalByTitle[key.value.$2];
          if (ordinal == null) return null;
          var index = ordinal;
          for (final group in groups) {
            if (group.key > ordinal) break;
            index += group.value.length;
          }
          return index;
        }
        var inserted = 0;
        for (final group in groups) {
          for (var i = 0; i < group.value.length; i++) {
            if (group.value[i].key == key) return group.key + inserted + i;
          }
          inserted += group.value.length;
        }
        return null;
      },
    );
  }

  Widget _buildMediaSection(
    BuildContext context,
    AnimeWitcherProvider provider,
    String sectionTitle,
    List<MultimediaItem> mediaList, {
    String? title,
    required bool forcePortrait,
    bool highlightWatching = false,
    bool manga = false,
  }) {
    final key = ValueKey((provider.packageName, sectionTitle));
    Widget buildRail(
      List<MultimediaItem> items,
      Set<MultimediaItem> watching, {
      Key? railKey,
    }) => MediaHorizontalList(
      key: railKey,
      flightShelfIdentity: key.value,
      title: title ?? sectionTitle,
      mediaList: items,
      highlightedWatching: watching,
      highlightWatchingInViewAll: highlightWatching,
      warmProviderPosters: true,
      category: ViewAllCategory.providerContent,
      loadViewAllPage: (offset) => provider.getHomeSectionPage(
        sectionTitle,
        offset: offset,
        limit: provider.viewAllPageSize,
      ),
      onTap: (item) {
        if (manga) {
          _openManga(context, item);
        } else {
          item.openDetails(context);
        }
      },
      heroTagPrefix: title == null ? 'home' : 'home_${provider.packageName}',
      forcePortrait: forcePortrait,
    );
    if (!highlightWatching || mediaList.isEmpty) {
      return buildRail(mediaList, const {}, railKey: key);
    }
    return HomeWatchingEpisodes(
      key: key,
      items: mediaList,
      builder: (items, watching) => buildRail(items, watching),
    );
  }

  /// MyAnimeList's rankings — popular now, best rated, most watched — as
  /// rails with their "view all" pages. Only the catalogue's own shows are
  /// in them; a ranking not fetched yet is left out until it is.
  List<Widget> _malRankingRails(BuildContext context) {
    if (ref.watch(activeProviderProvider) is! AnimeWitcherNativeProvider) {
      return const <Widget>[];
    }
    final load = ref.watch(malRankingLoaderProvider);
    final rails = <Widget>[];
    for (final (ranking, english, arabic) in _rankingRails) {
      final seed = ref.watch(homeMalRankingSeedProvider(ranking));
      if (seed == null) continue;
      final (:page, :items) = seed;
      rails.add(
        MediaHorizontalList(
          key: ValueKey<String>('home-mal-${ranking.name}'),
          flightShelfIdentity: ranking,
          title: appText(context, english: english, arabic: arabic),
          mediaList: items,
          // Keep ranking data ready, but leave encoded poster warming to the
          // mounted rail's post-frame path, behind the visible cards.
          warmProviderPosters: true,
          category: ViewAllCategory.providerContent,
          showViewAll: true,
          loadViewAllPage: (offset) => load(ranking, offset),
          initialViewAllOffset: page.nextOffset,
          initialViewAllHasMore: page.hasMore,
          showWhenEmpty: page.hasMore,
          onTap: (item) {
            item.openDetails(context);
          },
          heroTagPrefix: 'home_mal_${ranking.name}',
          forcePortrait: true,
        ),
      );
    }
    return rails;
  }

  Widget _buildHero({
    required List<MultimediaItem> movies,
    required ScrollController? scrollController,
  }) {
    return Focus(
      focusNode: _heroScopeNode,
      canRequestFocus: false,
      skipTraversal: true,
      child: HomeHeroCarousel(
        movies: movies,
        scrollController: scrollController,
        focusNode: _heroFocusNode,
        onTap: (item) => item.openDetails(context),
        onPlay: (item) => item.openDetails(context, autoPlay: true),
        // On TV Up from the hero stays put: no corner menu button
        // there (the dock carries the menu).
        onNavigateUp: _isTv ? () {} : () => _menuFocusNode.requestFocus(),
        onNavigateDown: () => _moveHomeFocus(down: true),
      ),
    );
  }

  Widget _buildBody(
    BuildContext context,
    HomeState state, {
    required bool hasContinueWatching,
    required bool showNewsOnHome,
    bool isWidescreen = false,
  }) {
    final l10n = AppLocalizations.of(context)!;
    final isResolving = ref.watch(providerResolutionLoadingProvider);

    if (isResolving) {
      return Center(
        child: AppLoadingIndicator(
          color: Theme.of(context).colorScheme.primary,
        ),
      );
    }

    final activeProvider = ref.watch(activeProviderProvider);
    if (activeProvider == null) {
      return _buildNoProviderState(context, l10n, isWidescreen: isWidescreen);
    }
    final original = originalHomeSource(activeProvider);
    if (original != null) {
      return _buildOriginalBody(
        context,
        state,
        original,
        hasContinueWatching: hasContinueWatching,
        isWidescreen: isWidescreen,
      );
    }
    final secondaryEnabled = ref.watch(latestEpisodesSettingsProvider);
    final secondarySources = secondaryEnabled.isEmpty
        ? const <AnimeWitcherProvider>[]
        : ref.watch(extensionManagerProvider);
    final activeId = activeProvider.packageName;
    final showSecondaryRails = state is HomeSuccess;
    final secondaryEpisodeRails = <Widget>[];
    for (final source in secondarySources) {
      final id = source.packageName;
      if (id == activeId ||
          !secondaryEnabled.contains(id) ||
          !source.supportedTypes.contains(ProviderType.anime)) {
        continue;
      }
      final provider = secondaryLatestEpisodesProvider(source);
      if (!showSecondaryRails) {
        // Keep the existing request warm, but do not rebuild an unrelated
        // loading or error surface when a hidden rail becomes ready.
        ref.listen(provider, (_, _) {});
        continue;
      }
      final entry = ref.watch(provider).value;
      if (entry == null || entry.value.isEmpty) continue;
      secondaryEpisodeRails.add(
        _buildMediaSection(
          context,
          source,
          entry.key,
          entry.value,
          title: appText(
            context,
            english: 'Latest Episodes (${source.name})',
            arabic: 'أحدث الحلقات (${source.name})',
          ),
          forcePortrait: isLatestAddedSectionTitle(entry.key),
        ),
      );
    }

    return switch (state) {
      HomeLoading() => _buildLoading(context),
      HomeNoProvider() => _buildNoProviderState(
        context,
        l10n,
        isWidescreen: isWidescreen,
      ),
      HomeOffline() => _buildErrorState(context, ref, isOffline: true),
      HomeError() => _buildErrorState(context, ref),
      HomeSuccess() => _buildSuccessBody(
        context,
        l10n,
        state,
        activeProvider,
        secondaryEpisodeRails,
        hasContinueWatching: hasContinueWatching,
        showNewsOnHome: showNewsOnHome,
        isWidescreen: isWidescreen,
      ),
    };
  }

  Widget _buildOriginalBody(
    BuildContext context,
    HomeState state,
    AnimeWitcherNativeProvider source, {
    required bool hasContinueWatching,
    required bool isWidescreen,
  }) {
    final slots = ref.watch(originalHomeSlotsProvider);
    final preferences = ref.watch(homeSectionPreferencesProvider);
    final visible = preferences.arrange(slots, (slot) => slot.id);
    final locale = Localizations.localeOf(context);
    final content = state is HomeSuccess ? state : null;
    final builders = <(String, WidgetBuilder)>[];
    var hasPendingVisibleRail = false;
    for (final slot in visible) {
      final id = slot.id;
      final title = slot.descriptor.titleFor(locale);
      if (slot.episodeSource case final external?) {
        final provider = secondaryLatestEpisodesProvider(external);
        final data = ref.watch(provider);
        if (data.value case final entry? when entry.value.isNotEmpty) {
          builders.add((
            id,
            (context) => _buildMediaSection(
              context,
              external,
              entry.key,
              entry.value,
              title: title,
              forcePortrait: false,
            ),
          ));
        } else if (data.hasError && content != null) {
          builders.add((
            id,
            (context) => _buildFailedRail(context, title, () {
              external.prepareForNetworkRetry();
              ref.invalidate(provider);
            }),
          ));
        } else if (data.isLoading) {
          hasPendingVisibleRail = true;
        }
        continue;
      }

      switch (id) {
        case 'continue_watching':
          if (hasContinueWatching) {
            builders.add((
              id,
              (_) => Consumer(
                builder: (context, ref, _) => ContinueWatchingSection(
                  title: title,
                  items: ref.watch(continueWatchingProvider),
                  usesLiveHistory: true,
                  topPadding: isWidescreen ? 0 : null,
                ),
              ),
            ));
          }
        case 'manga_recent':
          if (content != null && content.latestManga.isNotEmpty) {
            builders.add((
              id,
              (context) => LatestMangaChaptersSection(
                title: title,
                items: content.latestManga,
                onTap: (latest) => _openManga(context, latest.manga),
                onViewAll: () => _openNewChapters(context, title, source),
              ),
            ));
          }
        case 'popular_characters':
          final characters = ref.watch(originalHomeCharactersProvider);
          if (characters.value case final items? when items.isNotEmpty) {
            builders.add((
              id,
              (_) =>
                  HomePopularCharactersSection(title: title, characters: items),
            ));
          } else if (characters.hasError && content != null) {
            builders.add((
              id,
              (context) => _buildFailedRail(
                context,
                title,
                () => ref.invalidate(originalHomeCharactersProvider),
              ),
            ));
          } else if (characters.isLoading) {
            hasPendingVisibleRail = true;
          }
        case 'news':
          if (content != null && content.news.isNotEmpty) {
            builders.add((
              id,
              (context) => _buildNewsRail(context, source, title),
            ));
          }
        default:
          if (content == null) continue;
          final currentKey = slot.remote?.dataKey;
          final key = content.data.containsKey(currentKey)
              ? currentKey
              : _keptSectionKey(id, content.data);
          if (key == null) continue;
          final items = content.data[key];
          if (items == null || items.isEmpty) continue;
          if (id == 'featured') {
            final leading = builders.isEmpty;
            builders.add((
              id,
              (context) => _buildHero(
                movies: items,
                scrollController: leading ? _scrollController : null,
              ),
            ));
          } else {
            builders.add((
              id,
              (context) => _buildMediaSection(
                context,
                source,
                key,
                items,
                title: title,
                forcePortrait: id != 'recent',
                highlightWatching: id == 'recent',
                manga: id == 'most_viewed_manga',
              ),
            ));
          }
      }
    }
    final allHidden = slots.isNotEmpty && visible.isEmpty;
    if (builders.isEmpty && !allHidden) {
      switch (state) {
        case HomeLoading():
          return _buildLoading(
            context,
            hasFeatured: !preferences.isHidden('featured'),
          );
        case HomeOffline():
          return _buildErrorState(context, ref, isOffline: true);
        case HomeError():
          return _buildErrorState(context, ref);
        case HomeNoProvider():
          return _buildNoProviderState(
            context,
            AppLocalizations.of(context)!,
            isWidescreen: isWidescreen,
          );
        case HomeSuccess():
          break;
      }
    }
    final indices = {
      for (var index = 0; index < builders.length; index++)
        builders[index].$1: index,
    };
    return _withGradientEdgeHint(
      MouseDragRefreshIndicator(
        indicatorKey: _refreshIndicatorKey,
        onRefresh: _refresh,
        child: CustomScrollView(
          controller: _scrollController,
          physics: builders.isEmpty
              ? const AlwaysScrollableScrollPhysics()
              : null,
          slivers: [
            if (!isWidescreen && builders.firstOrNull?.$1 != 'featured')
              SliverPadding(
                padding: EdgeInsets.only(
                  top: MediaQuery.viewPaddingOf(context).top + 40,
                ),
              ),
            if (!allHidden && (state is HomeError || state is HomeOffline))
              SliverToBoxAdapter(
                child: _buildFailedRail(
                  context,
                  'AnimeWitcher',
                  () => ref.read(homeDataProvider.notifier).retry(),
                ),
              ),
            SliverList(
              delegate: SliverChildBuilderDelegate(
                (context, index) {
                  final (id, build) = builders[index];
                  return KeyedSubtree(key: ValueKey(id), child: build(context));
                },
                childCount: builders.length,
                findChildIndexCallback: (key) =>
                    key is ValueKey<String> ? indices[key.value] : null,
              ),
            ),
            // The native catalogue can settle before another enabled shelf.
            // Keep the scroll host and show loading instead of a false empty.
            if (builders.isEmpty && content != null && hasPendingVisibleRail)
              SliverToBoxAdapter(
                child: Semantics(
                  container: true,
                  liveRegion: true,
                  excludeSemantics: true,
                  label: AppLocalizations.of(context)!.loading,
                  child: IgnorePointer(child: _buildListShimmer(context)),
                ),
              )
            else if (builders.isEmpty)
              SliverFillRemaining(
                hasScrollBody: false,
                child: allHidden
                    ? _buildAllSectionsHidden(context)
                    : _buildEmptyCatalogue(context),
              ),
            SliverPadding(
              padding: EdgeInsets.only(
                // Last row clears the dock (64dp + 24dp TV inset).
                bottom: 100,
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Legacy snapshots lack the wire's section metadata. Match only known
  /// shelves while the live section list loads; never promote the wrong hero.
  String? _keptSectionKey(String id, Map<String, List<MultimediaItem>> data) {
    if (id == 'featured') return 'Trending';
    for (final title in data.keys) {
      final matched = switch (id) {
        'recent' => isLatestEpisodesSectionTitle(title),
        'recently_added' => isLatestAddedSectionTitle(title),
        'most_watched_animation' => isMostWatchedAnimationSectionTitle(title),
        'most_viewed_anime' => title == 'الأنميات الأكثر مشاهدة',
        'most_viewed_manga' => title == 'المانجا الأكثر مشاهدة',
        _ => false,
      };
      if (matched) return title;
    }
    return null;
  }

  Widget _buildAllSectionsHidden(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            appText(
              context,
              english: 'All home sections are hidden',
              arabic: 'جميع أقسام الرئيسية مخفية',
            ),
            key: const ValueKey('home-all-sections-hidden'),
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.titleLarge,
          ),
          const SizedBox(height: 12),
          TextButton(
            onPressed: () => const SettingsRoute().go(context),
            child: Text(AppLocalizations.of(context)!.settings),
          ),
        ],
      ),
    ),
  );

  Widget _buildFailedRail(
    BuildContext context,
    String title,
    VoidCallback retry,
  ) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      HomeSectionHeader(title: title),
      Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: LayoutConstants.spacingMd,
        ),
        child: Wrap(
          spacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              appText(
                context,
                english: 'Could not load this section.',
                arabic: 'تعذّر تحميل هذا القسم.',
              ),
            ),
            TextButton.icon(
              onPressed: retry,
              icon: const Icon(Icons.refresh_rounded),
              label: Text(AppLocalizations.of(context)!.retry),
            ),
          ],
        ),
      ),
    ],
  );

  void _openManga(BuildContext context, MultimediaItem item) {
    MangaDetailsRoute($extra: MangaDetailsRouteExtra(item: item))
        .push<void>(context);
  }

  void _openNewChapters(
    BuildContext context,
    String title,
    AnimeWitcherProvider source,
  ) {
    pushOverTaskbar<void>(
      context,
      MaterialPageRoute<void>(
        builder: (_) => buildNewChaptersViewAllScreen(
          title: title,
          loadLatestPage: source.getLatestMangaViewAllPage,
          heroTagFor: (entry, _) =>
              'home_chapters_all_${entry.manga.url}_${entry.chapter.id}',
          onOpenManga: _openManga,
        ),
      ),
    );
  }

  Widget _buildSuccessBody(
    BuildContext context,
    AppLocalizations l10n,
    HomeSuccess state,
    AnimeWitcherProvider activeProvider,
    List<Widget> secondaryEpisodeRails, {
    required bool hasContinueWatching,
    required bool showNewsOnHome,
    required bool isWidescreen,
  }) {
    final HomeSuccess(:data, news: homeNews, :latestManga) = state;
    var layout = _catalogueLayout;
    if (layout == null || !layout.matches(data)) {
      _catalogueLayout = layout = _HomeCatalogueLayout(data.keys);
    }
    final (:heroMovies, :hasAnime) = layout.availableContent(data);
    final hasManga =
        latestManga.isNotEmpty && !ref.watch(mangaHasOwnTabProvider);
    final hasNews = showNewsOnHome && homeNews.isNotEmpty;
    final rankingRails = _malRankingRails(context);
    final isEmpty =
        !hasAnime &&
        !hasContinueWatching &&
        !hasManga &&
        !hasNews &&
        secondaryEpisodeRails.isEmpty &&
        rankingRails.isEmpty;
    return _withGradientEdgeHint(
      MouseDragRefreshIndicator(
        indicatorKey: _refreshIndicatorKey,
        onRefresh: _refresh,
        child: CustomScrollView(
          controller: _scrollController,
          physics: isEmpty ? const AlwaysScrollableScrollPhysics() : null,
          slivers: [
            if (heroMovies != null)
              SliverToBoxAdapter(
                child: _buildHero(
                  movies: heroMovies,
                  scrollController: _scrollController,
                ),
              )
            else if (!isWidescreen)
              // Keep content below the status area when no banner is present.
              SliverPadding(
                padding: EdgeInsets.only(
                  top: MediaQuery.viewPaddingOf(context).top,
                ),
              ),

            if (hasContinueWatching)
              SliverToBoxAdapter(
                child: Consumer(
                  builder: (context, ref, _) => ContinueWatchingSection(
                    title: l10n.continueWatching,
                    items: ref.watch(continueWatchingProvider),
                    usesLiveHistory: true,
                    topPadding: isWidescreen ? 0 : null,
                  ),
                ),
              ),

            SliverList(
              delegate: _buildProviderSectionsWithNews(
                context,
                data,
                latestManga,
                activeProvider,
                secondaryEpisodeRails,
                layout,
                hasNews: hasNews,
                hasManga: hasManga,
                rankingRails: rankingRails,
              ),
            ),
            if (isEmpty)
              SliverFillRemaining(
                hasScrollBody: false,
                child: _buildEmptyCatalogue(context),
              ),

            SliverPadding(
              padding: EdgeInsets.only(
                // Last row clears the dock (64dp + 24dp TV inset).
                bottom: 100,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildEmptyCatalogue(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.movie_filter_outlined,
              size: 40,
              color: theme.colorScheme.onSurfaceVariant,
            ),
            const SizedBox(height: 16),
            Semantics(
              header: true,
              child: Text(
                appText(
                  context,
                  english: 'Nothing to show right now',
                  arabic: 'لا توجد أعمال معروضة الآن',
                ),
                textAlign: TextAlign.center,
                style: theme.textTheme.titleLarge,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              appText(
                context,
                english: 'Refresh to see the latest titles.',
                arabic: 'حدّث الصفحة لعرض أحدث الأعمال.',
              ),
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium,
            ),
            const SizedBox(height: 20),
            FilledButton.icon(
              onPressed: _refresh,
              icon: const Icon(Icons.refresh_rounded),
              label: Text(
                appText(context, english: 'Refresh', arabic: 'تحديث'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _withGradientEdgeHint(Widget scrollView) {
    return Stack(
      children: [
        ScrollConfiguration(
          behavior: const _NoScrollbarBehavior(),
          child: scrollView,
        ),
        Positioned(
          bottom: 0,
          left: 0,
          right: 0,
          height: 48, // Taller height for smoother blend
          child: ValueListenableBuilder<bool>(
            valueListenable: _showBottomFade,
            builder: (context, show, _) {
              if (!show) return const SizedBox.shrink();
              final surfaceColor = Theme.of(context).colorScheme.surface;
              return IgnorePointer(
                child: Container(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        surfaceColor.withValues(alpha: 0.0),
                        surfaceColor.withValues(alpha: 0.15),
                        surfaceColor.withValues(alpha: 0.45),
                        surfaceColor.withValues(alpha: 0.8),
                        surfaceColor,
                      ],
                      stops: const [0.0, 0.5, 0.75, 0.9, 1.0],
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _buildNoProviderState(
    BuildContext context,
    AppLocalizations l10n, {
    bool isWidescreen = false,
  }) {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(
            Icons.extension_off_rounded,
            size: 64,
            color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.5),
          ),
          const SizedBox(height: 16),
          Text(
            l10n.selectProviderToStart,
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 8),
          if (isWidescreen) ...[
            const SizedBox(height: 8),
            FilledButton.icon(
              onPressed: () => ref.invalidate(homeDataProvider),
              icon: const Icon(Icons.refresh_rounded),
              label: Text(l10n.retry),
              style: FilledButton.styleFrom(
                padding: const EdgeInsets.symmetric(
                  horizontal: 24,
                  vertical: 14,
                ),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(
                    LayoutConstants.radiusPill,
                  ),
                ),
              ),
            ),
          ] else
            Text(l10n.tapExtensionIcon),
        ],
      ),
    );
  }

  Widget _buildErrorState(
    BuildContext context,
    WidgetRef ref, {
    bool isOffline = false,
  }) {
    return RecoverableNetworkState(
      isOffline: isOffline,
      onRetry: () => ref.read(homeDataProvider.notifier).retry(),
      onOpenDownloads: () => const DownloadsRoute().go(context),
    );
  }

  Widget _buildLoading(BuildContext context, {bool hasFeatured = true}) =>
      _withGradientEdgeHint(
        Semantics(
          // Announce the whole placeholder once, not its decorative rails.
          container: true,
          liveRegion: true,
          excludeSemantics: true,
          label: AppLocalizations.of(context)!.loading,
          child: CustomScrollView(
            controller: _scrollController,
            slivers: [
              if (hasFeatured)
                SliverToBoxAdapter(child: _buildCarouselShimmer(context)),
              for (var i = 0; i < 3; i++)
                SliverToBoxAdapter(child: _buildListShimmer(context)),
            ],
          ),
        ),
      );

  Widget _buildCarouselShimmer(BuildContext context) {
    return HomeHeroFrame(
      builder: (context, heroHeight) => ShimmerPlaceholder.rectangular(
        width: double.infinity,
        height: heroHeight,
        borderRadius: 0,
      ),
    );
  }

  Widget _buildListShimmer(BuildContext context) {
    final (:cardWidth, :listHeight, :spacing, :horizontalPadding) =
        homePosterRailLayout(
          context,
          isPortrait: true,
          tvRail: context.isTv,
        );

    return Directionality(
      textDirection: TextDirection.rtl,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(
              horizontalPadding,
              LayoutConstants.spacingLg,
              horizontalPadding,
              LayoutConstants.spacingSm,
            ),
            child: Row(
              children: [
                Expanded(
                  child: Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: ShimmerPlaceholder.rectangular(
                      width: 150,
                      height: 24,
                      borderRadius: 4,
                    ),
                  ),
                ),
                const SizedBox(width: LayoutConstants.spacingMd),
                ShimmerPlaceholder.rectangular(
                  width: 84,
                  height: 30,
                  borderRadius: 20,
                ),
              ],
            ),
          ),
          const SizedBox(height: LayoutConstants.spacingMd),
          SizedBox(
            height: listHeight,
            child: ListView.separated(
              padding: EdgeInsets.symmetric(horizontal: horizontalPadding),
              scrollDirection: Axis.horizontal,
              itemCount: 10,
              separatorBuilder: (_, _) => SizedBox(width: spacing),
              itemBuilder: (context, index) {
                return SizedBox(
                  width: cardWidth,
                  height: listHeight,
                  child: const AnimePosterShimmer(),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
