import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderBox;
import 'package:flutter/scheduler.dart' show SchedulerPhase;
import 'package:flutter/services.dart'
    show KeyDownEvent, KeyRepeatEvent, LogicalKeyboardKey;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:animewitcher/core/navigation/app_layout_style.dart';
import 'package:animewitcher/core/navigation/home_tab_reselection.dart';
import 'package:animewitcher/core/navigation/taskbar_destination.dart';
import 'package:animewitcher/core/providers/device_info_provider.dart';
import 'package:animewitcher/core/storage/storage_service.dart';
import 'package:animewitcher/features/news/presentation/open_news.dart';
import 'package:animewitcher/features/onboarding/first_run_setup_screen.dart';
import 'package:animewitcher/features/library/presentation/library_provider.dart';
import 'package:animewitcher/shared/widgets/account_avatar_button.dart';
import 'package:animewitcher/shared/widgets/app_navigation_bars.dart';
import 'package:animewitcher/shared/widgets/app_side_menu.dart';
import 'package:animewitcher/shared/widgets/phone_fixed_side_menu.dart';
import 'package:animewitcher/shared/widgets/apple_liquid_glass.dart';
import 'package:animewitcher/shared/widgets/custom_bottom_nav.dart';
import 'tv_side_rail_entry.dart';

import '../../core/utils/responsive_breakpoints.dart';
import '../../features/settings/presentation/general_settings_provider.dart';

/// Whether a back press is allowed to pop the shell route itself.
///
/// Backing out of the app is Android's gesture and still belongs there. On a
/// desktop window there is nothing underneath this route, so the pop tears the
/// view down and leaves an empty black window with only the caption buttons —
/// which is what a stray back press looked like.
bool shellBackLeavesApp({
  required bool isAtDefaultHome,
  required bool isDesktopPlatform,
}) => isAtDefaultHome && !isDesktopPlatform;

// Keep navigation independent of unrelated settings such as download limits.
final _shellNavigationProvider = Provider((ref) {
  final (
    :defaultHomeScreen,
    :taskbarOrder,
    :hiddenTaskbarItems,
    :navBarButtonKeyId,
    :tvSideRail,
  ) = ref.watch(
    generalSettingsProvider.select(
      (settings) => (
        defaultHomeScreen: settings.defaultHomeScreen,
        taskbarOrder: settings.taskbarOrder,
        hiddenTaskbarItems: settings.hiddenTaskbarItems,
        navBarButtonKeyId: settings.effectiveNavBarButtonKeyId,
        tvSideRail: settings.tvSideRail,
      ),
    ),
  );
  return (
    defaultIndex:
        taskbarDestinationForRoute(defaultHomeScreen)?.branchIndex ??
        TaskbarDestination.home.branchIndex,
    destinations: visibleTaskbarDestinations(taskbarOrder, hiddenTaskbarItems),
    navBarButtonKeyId: navBarButtonKeyId,
    tvSideRail: tvSideRail,
  );
});

class AppScaffold extends ConsumerStatefulWidget {
  final StatefulNavigationShell navigationShell;
  const AppScaffold({super.key, required this.navigationShell});

  /// Keeps each branch's viewport independent of which tab is selected.
  static Widget buildBranchContainer(
    BuildContext context,
    StatefulNavigationShell shell,
    List<Widget> children,
  ) =>
      _AppBranchViewports(currentIndex: shell.currentIndex, children: children);

  @override
  ConsumerState<AppScaffold> createState() => _AppScaffoldState();
}

class _TopBarBranchInset extends InheritedWidget {
  const _TopBarBranchInset({required this.top, required super.child});

  final double top;

  static double of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_TopBarBranchInset>()?.top ??
      0;

  @override
  bool updateShouldNotify(_TopBarBranchInset oldWidget) => oldWidget.top != top;
}

class _AppBranchViewports extends StatefulWidget {
  const _AppBranchViewports({
    required this.currentIndex,
    required this.children,
  });

  final int currentIndex;
  final List<Widget> children;

  @override
  State<_AppBranchViewports> createState() => _AppBranchViewportsState();
}

class _AppBranchViewportsState extends State<_AppBranchViewports> {
  IndexedStack? _viewports;
  double _top = 0;

  @override
  Widget build(BuildContext context) {
    final top = _TopBarBranchInset.of(context);
    final currentIndex = widget.currentIndex;
    final count = widget.children.length;
    var viewports = _viewports;
    // A push or pop on this tab needs new pages, not a new stack of focus,
    // visibility and ticker gates around every retained navigator.
    if (viewports == null ||
        viewports.index != currentIndex ||
        viewports.children.length != count ||
        _top != top) {
      _top = top;
      viewports = _viewports = _buildViewports(currentIndex, count, top);
    }
    return _BranchPages(pages: widget.children, child: viewports);
  }

  IndexedStack _buildViewports(int currentIndex, int count, double top) {
    final home = TaskbarDestination.home.branchIndex;
    // Preserve go_router's default layout and ticker/visibility semantics.
    // Give each retained navigator a stable height: Offstage still lays out
    // its child when constraints change, even though the child doesn't paint.
    return IndexedStack(
      index: currentIndex,
      children: [
        for (var index = 0; index < count; index++)
          Offstage(
            offstage: index != currentIndex,
            child: TickerMode(
              enabled: index == currentIndex,
              child: Padding(
                padding: EdgeInsets.only(top: index == home ? 0 : top),
                child: _BranchMedia(
                  active: index == currentIndex,
                  index: index,
                ),
              ),
            ),
          ),
      ],
    );
  }
}

// GoRouter publishes fresh navigator proxies even when the tab keys and
// selected index are unchanged. Pass every update through to the live slots.
class _BranchPages extends InheritedWidget {
  const _BranchPages({required this.pages, required super.child});
  final List<Widget> pages;

  @override
  bool updateShouldNotify(_BranchPages oldWidget) => true;
}

// An on-screen keyboard belongs to the active tab. Leave the other
// navigators at their normal bottom safe area until they are selected,
// without suppressing changes to size, theme, or accessibility settings.
class _BranchMedia extends StatelessWidget {
  const _BranchMedia({required this.active, required this.index});

  final bool active;
  final int index;

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    return MediaQuery(
      data: active || media.viewInsets.bottom == 0
          ? media
          : media.copyWith(
              viewInsets: media.viewInsets.copyWith(bottom: 0),
              padding: media.padding.copyWith(bottom: media.viewPadding.bottom),
            ),
      child: context
          .dependOnInheritedWidgetOfExactType<_BranchPages>()!
          .pages[index],
    );
  }
}

// The branch receives the raw, live window metrics used before the
// Scaffold adjusts its body. The configured rail and the outer side-menu
// shell do not depend on keyboard/view-inset changes.
class _SideRailScaffold extends StatelessWidget {
  const _SideRailScaffold({required this.rail, required this.child});

  final Widget rail;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    return Scaffold(
      backgroundColor: Theme.of(context).scaffoldBackgroundColor,
      body: Row(
        children: [
          rail,
          // Pages get the width they actually have, not the sidebar's width
          // as well. Preserve the other window metrics for the routed page.
          Expanded(
            child: MediaQuery(
              data: mq.copyWith(
                size: Size(
                  (mq.size.width - AppSideRail.width).clamp(
                    0.0,
                    double.infinity,
                  ),
                  mq.size.height,
                ),
              ),
              child: child,
            ),
          ),
        ],
      ),
    );
  }
}

// Keep the dock and side menu stable while the active branch receives IME
// and adjusted safe-area metrics. Only this viewport depends on full MediaQuery.
class _DockScaffold extends StatelessWidget {
  const _DockScaffold({
    required this.navigationBar,
    required this.child,
    this.isTv = false,
  });

  final Widget navigationBar;
  final Widget child;
  final bool isTv;

  @override
  Widget build(BuildContext context) {
    // A TV has no gesture bar to clear, but its edges can overscan:
    // keep the dock a little further in than on a phone.
    final bottomInset = isTv
        ? 24.0
        : CustomBottomNavBar.bottomInsetFor(context);
    final navBarTotalHeight =
        CustomBottomNavBar.heightFor(isTv: isTv) + bottomInset;
    final mq = MediaQuery.of(context);
    return Scaffold(
      resizeToAvoidBottomInset: false,
      extendBody: true,
      body: MediaQuery(
        data: mq.copyWith(
          padding: mq.padding.copyWith(
            bottom: mq.padding.bottom + navBarTotalHeight,
          ),
          viewPadding: mq.viewPadding.copyWith(
            bottom: mq.viewPadding.bottom + navBarTotalHeight,
          ),
        ),
        child: child,
      ),
      bottomNavigationBar: Padding(
        padding: EdgeInsets.only(
          left: isTv ? 48 : 24,
          right: isTv ? 48 : 24,
          bottom: bottomInset,
        ),
        child: navigationBar,
      ),
    );
  }
}

// go_router supplies a new shell configuration even when a push/pop leaves
// the selected tab unchanged. Send it to the navigator slot without rebuilding
// the surrounding dock, rail and offstage menu tree on those same-tab updates.
class _BranchOutlet extends InheritedWidget {
  const _BranchOutlet({required this.shell, required super.child});

  final StatefulNavigationShell shell;

  static Widget buildBranch(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_BranchOutlet>()!.shell;

  @override
  bool updateShouldNotify(_BranchOutlet oldWidget) =>
      !identical(oldWidget.shell, shell);
}

class _AppScaffoldState extends ConsumerState<AppScaffold> {
  bool _askedForLayout = false;
  int? _previousBranchIndex;
  late Widget _navigation;

  // --- TV dock focus -------------------------------------------------------
  // The shell owns the dock's focus nodes so the remappable navigation-bar
  // button (Menu by default) can land focus on the selected tab from
  // anywhere in the shell, and Back/Up can hand it back to the content
  // node that held it before. All of this is inert off TV.
  bool _isTv = false;
  final _dockTabFocusNodes = <int, FocusNode>{};
  final _dockNewsFocusNode = FocusNode(debugLabel: 'dock news');
  final _dockMenuFocusNode = FocusNode(debugLabel: 'dock menu');
  FocusNode? _contentFocusBeforeDock;

  /// True while the dock holds focus with somewhere to return to. The
  /// side-menu shell's PopScope reads it (via a rebuild) so a Back press
  /// returns focus to the content instead of leaving the tab/app.
  final _dockReturnAvailable = ValueNotifier<bool>(false);

  FocusNode _dockNodeFor(int branchIndex) => _dockTabFocusNodes.putIfAbsent(
    branchIndex,
    () => FocusNode(debugLabel: 'dock tab $branchIndex'),
  );

  bool _isDockNode(FocusNode? node) =>
      node != null &&
      (node == _dockNewsFocusNode ||
          node == _dockMenuFocusNode ||
          _dockTabFocusNodes.values.contains(node));

  @override
  void initState() {
    super.initState();
    FocusManager.instance.addListener(_trackContentFocus);
    WidgetsBinding.instance.addPostFrameCallback((_) => _askForLayoutOnce());
  }

  @override
  void dispose() {
    FocusManager.instance.removeListener(_trackContentFocus);
    for (final node in _dockTabFocusNodes.values) {
      node.dispose();
    }
    _dockNewsFocusNode.dispose();
    _dockMenuFocusNode.dispose();
    _dockReturnAvailable.dispose();
    super.dispose();
  }

  /// Remembers the last content node to hold focus, so leaving the dock
  /// returns there. Focus in a pushed route (player, details, a dialog)
  /// is not the shell's to restore and never overwrites the memory.
  void _trackContentFocus() {
    if (!_isTv) return;
    final primary = FocusManager.instance.primaryFocus;
    if (primary != null &&
        !_isDockNode(primary) &&
        primary is! FocusScopeNode &&
        primary.context != null &&
        primary.context!.mounted &&
        primary.context!.findAncestorWidgetOfExactType<_BranchPages>() !=
            null &&
        ModalRoute.isCurrentOf(primary.context!) != false) {
      _contentFocusBeforeDock = primary;
    }
    _setDockReturnAvailable(
      _isDockNode(primary) && _restorableContentFocus() != null,
    );
  }

  void _setDockReturnAvailable(bool value) {
    if (_dockReturnAvailable.value == value) return;
    // Focus can move while the tree is building (autofocus); the
    // PopScope gate only needs the value by the next frame.
    if (WidgetsBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _setDockReturnAvailable(value);
      });
      return;
    }
    _dockReturnAvailable.value = value;
  }

  /// The remembered content node, if it can still take focus: mounted, on
  /// the visible branch (hidden branches have tickers off), and not under
  /// a pushed route.
  FocusNode? _restorableContentFocus() {
    final node = _contentFocusBeforeDock;
    final nodeContext = node?.context;
    if (node == null ||
        nodeContext == null ||
        !nodeContext.mounted ||
        !node.canRequestFocus ||
        _isDockNode(node)) {
      return null;
    }
    if (ModalRoute.isCurrentOf(nodeContext) == false) return null;
    return node;
  }

  bool _restoreContentFocus() {
    final node = _restorableContentFocus();
    if (node == null) return false;
    node.requestFocus();
    return true;
  }

  /// Directional entry into the TV side rail: the arrow toward the rail
  /// from the content edge nearest it, in addition to the jump key.
  /// Content with its own traversal (home rails/coordinator) calls this
  /// through [TvSideRailEntry] at its rail-side edge; the shell key
  /// handler below covers everything else geometrically. Same guards as
  /// the jump key — never from a text field (caret movement), the open
  /// side menu, or a pushed route (details, player, a dialog) — and the
  /// content node is remembered so the arrow back out of the rail (or
  /// Back) returns exactly there.
  bool _enterSideRail({
    required int currentIndex,
    required List<TaskbarDestination> destinations,
  }) {
    if (!_isTv) return false;
    if (ModalRoute.isCurrentOf(context) == false) return false;
    final primary = FocusManager.instance.primaryFocus;
    if (primary == null || _isDockNode(primary)) return false;
    if (primary.context?.widget is EditableText ||
        primary.context?.findAncestorWidgetOfExactType<EditableText>() !=
            null ||
        primary.context?.findAncestorWidgetOfExactType<AppSideMenuPanel>() !=
            null) {
      return false;
    }
    final targetBranch =
        destinations.any(
          (destination) => destination.branchIndex == currentIndex,
        )
        ? currentIndex
        : destinations.first.branchIndex;
    final target = _dockNodeFor(targetBranch);
    // The rail is focus-excluded while the side menu is open.
    if (!target.canRequestFocus) return false;
    _contentFocusBeforeDock = primary;
    target.requestFocus();
    return true;
  }

  /// Whether [node] sits at the content edge nearest the rail, for the
  /// shell-level directional entry. Full-width rows (settings, downloads)
  /// are excluded by the width cap: their arrow toward the rail is not
  /// an edge press, and geometric traversal owns it.
  bool _atRailSideContentEdge(FocusNode node, {required bool isRtl}) {
    final renderObject = node.context?.findRenderObject();
    if (renderObject is! RenderBox || !renderObject.hasSize) return false;
    final rect = renderObject.localToGlobal(Offset.zero) & renderObject.size;
    final screenWidth = MediaQuery.sizeOf(context).width;
    final contentWidth = screenWidth - TvSideRail.width;
    if (rect.width > contentWidth * 0.6) return false;
    // The rail takes the reading-start edge: right in RTL, left in LTR.
    // Content insets (16–24) put the edge card's side within this slack
    // of the content boundary; anything further in has a neighbour
    // between it and the rail.
    const slack = 64.0;
    return isRtl
        ? rect.right >= screenWidth - TvSideRail.width - slack
        : rect.left <= TvSideRail.width + slack;
  }

  /// The navigation-bar button and the way back out of the dock.
  ///
  /// Key events bubble up from the focused descendant, so a control that
  /// already uses the key — an episode card or a downloads row, where
  /// Menu means download/select — handles it first and this never sees
  /// it. A pushed route (player, details) or a dialog takes focus out of
  /// this subtree entirely, and the route check below covers the rest.
  KeyEventResult _onShellKey(
    KeyEvent event, {
    required int navBarButtonKeyId,
    required int currentIndex,
    required List<TaskbarDestination> destinations,
    bool sideRail = false,
  }) {
    if (!_isTv || (event is! KeyDownEvent && event is! KeyRepeatEvent)) {
      return KeyEventResult.ignored;
    }
    final primary = FocusManager.instance.primaryFocus;

    // Deterministic dock traversal. Geometric directional traversal from
    // the dock escapes into the full-width content above it part-way
    // across the bar (on the Haier TV only the first three cells were
    // reachable; the rest threw focus back into the home content), so
    // Left/Right inside the dock move cell-to-cell explicitly, clamped
    // at the ends, and Down stays put. Up is handled below.
    if (_isDockNode(primary)) {
      final key = event.logicalKey;
      if (sideRail) {
        // Deterministic rail traversal, mirroring the dock: Up/Down move
        // cell-to-cell clamped; the arrow toward the content (Left in
        // RTL, where the rail sits on the right; Right in LTR) hands
        // focus back to where the viewer came from, and the opposite
        // arrow stays put so geometric traversal never escapes.
        final cells = <FocusNode>[
          for (final destination in destinations)
            _dockNodeFor(destination.branchIndex),
          if (_dockMenuFocusNode.context != null) _dockMenuFocusNode,
        ];
        final index = cells.indexOf(primary!);
        if (index < 0) return KeyEventResult.ignored;
        if (key == LogicalKeyboardKey.arrowUp ||
            key == LogicalKeyboardKey.arrowDown) {
          final next = (index + (key == LogicalKeyboardKey.arrowDown ? 1 : -1))
              .clamp(0, cells.length - 1);
          if (next != index && cells[next].canRequestFocus) {
            cells[next].requestFocus();
          }
          return KeyEventResult.handled;
        }
        if (key == LogicalKeyboardKey.arrowLeft ||
            key == LogicalKeyboardKey.arrowRight) {
          final isRtl = Directionality.of(context) == TextDirection.rtl;
          final towardContent = isRtl
              ? key == LogicalKeyboardKey.arrowLeft
              : key == LogicalKeyboardKey.arrowRight;
          if (!towardContent) return KeyEventResult.handled;
          // With nowhere remembered, ordinary directional traversal
          // takes it into the content beside the rail.
          return _restoreContentFocus()
              ? KeyEventResult.handled
              : KeyEventResult.ignored;
        }
      }
      if (key == LogicalKeyboardKey.arrowDown) {
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.arrowLeft ||
          key == LogicalKeyboardKey.arrowRight) {
        final cells = <FocusNode>[
          for (final destination in destinations)
            _dockNodeFor(destination.branchIndex),
          if (_dockNewsFocusNode.context != null) _dockNewsFocusNode,
          if (_dockMenuFocusNode.context != null) _dockMenuFocusNode,
        ];
        final index = cells.indexOf(primary!);
        if (index < 0) return KeyEventResult.ignored;
        // Cells are laid out in destination order; in RTL the first
        // cell is rightmost, so Left advances and Right goes back.
        final isRtl = Directionality.of(context) == TextDirection.rtl;
        final forward = isRtl
            ? key == LogicalKeyboardKey.arrowLeft
            : key == LogicalKeyboardKey.arrowRight;
        final next = (index + (forward ? 1 : -1)).clamp(0, cells.length - 1);
        if (next != index && cells[next].canRequestFocus) {
          cells[next].requestFocus();
        }
        return KeyEventResult.handled;
      }
    }

    // Directional rail entry for content without its own edge handling:
    // an arrow toward the rail that no descendant consumed, pressed on
    // the stop at the content edge nearest the rail, enters the rail.
    // Home rails and the home coordinator consume the arrow at their
    // edge and call _enterSideRail through TvSideRailEntry instead, so
    // this never double-fires; text fields, the side menu and pushed
    // routes are refused inside _enterSideRail. Dock mode never enters
    // here, so dock traversal is unchanged.
    if (sideRail &&
        !_isDockNode(primary) &&
        primary != null &&
        (event.logicalKey == LogicalKeyboardKey.arrowLeft ||
            event.logicalKey == LogicalKeyboardKey.arrowRight)) {
      final isRtl = Directionality.of(context) == TextDirection.rtl;
      final towardRail = isRtl
          ? event.logicalKey == LogicalKeyboardKey.arrowRight
          : event.logicalKey == LogicalKeyboardKey.arrowLeft;
      if (towardRail &&
          _atRailSideContentEdge(primary, isRtl: isRtl) &&
          _enterSideRail(
            currentIndex: currentIndex,
            destinations: destinations,
          )) {
        return KeyEventResult.handled;
      }
    }

    if (event.logicalKey.keyId == navBarButtonKeyId) {
      if (ModalRoute.isCurrentOf(context) == false) {
        return KeyEventResult.ignored;
      }
      // Never steal the key from a text field being edited, or from
      // inside the open side menu.
      if (primary?.context?.findAncestorWidgetOfExactType<EditableText>() !=
              null ||
          primary?.context?.findAncestorWidgetOfExactType<AppSideMenuPanel>() !=
              null) {
        return KeyEventResult.ignored;
      }
      final targetBranch =
          destinations.any(
            (destination) => destination.branchIndex == currentIndex,
          )
          ? currentIndex
          : destinations.first.branchIndex;
      final target = _dockNodeFor(targetBranch);
      // The dock is focus-excluded while the side menu is open.
      if (!target.canRequestFocus) return KeyEventResult.ignored;
      target.requestFocus();
      return KeyEventResult.handled;
    }

    // Up leaves the dock for where the viewer came from; with nowhere
    // remembered, ordinary directional traversal takes it into the
    // content above the dock.
    if (!sideRail &&
        event.logicalKey == LogicalKeyboardKey.arrowUp &&
        _isDockNode(primary) &&
        _restoreContentFocus()) {
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  /// The first launch opens the setup screen: layout, seasons bar and
  /// Anime4K on one page with a live preview.
  Future<void> _askForLayoutOnce() async {
    if (!mounted || _askedForLayout) return;
    _askedForLayout = true;
    if (FirstRunSetup.isDone(ref.read(storageServiceProvider))) return;
    await showFirstRunSetup(context);
  }

  void _onItemTapped(int index) {
    if (appleUsesPersistentLiquidGlassHeader) {
      applePersistentGlassHeaderController.setActiveBranch(index);
    }
    if (index == TaskbarDestination.home.branchIndex &&
        index == widget.navigationShell.currentIndex) {
      ref.read(homeTabReselectionProvider.notifier).reselect();
    }
    widget.navigationShell.goBranch(
      index,
      initialLocation: index == widget.navigationShell.currentIndex,
    );
  }

  /// Whether the tab showing is on its own page rather than one pushed
  /// inside it, where a pull to the right is how one goes back.
  bool _tabAtItsFirstPage() {
    final navigator =
        widget.navigationShell.shellRouteContext.navigatorKey.currentState;
    return navigator == null || !navigator.canPop();
  }

  @override
  Widget build(BuildContext context) {
    if (appleUsesPersistentLiquidGlassHeader) {
      final activeBranch = widget.navigationShell.currentIndex;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          applePersistentGlassHeaderController.setActiveBranch(activeBranch);
        }
      });
    }

    final currentIndex = widget.navigationShell.currentIndex;
    if (_previousBranchIndex != currentIndex) {
      _previousBranchIndex = currentIndex;
      // The remembered content node belongs to the branch just left;
      // Back/Up from the dock must not return focus into a hidden tab.
      _contentFocusBeforeDock = null;
      _setDockReturnAvailable(false);
      // The two drawer focus gates live inside a full-window LayoutBuilder.
      // Only focus changes in this branch should require a drawer layout.
      _navigation = Focus(
        canRequestFocus: false,
        skipTraversal: true,
        includeSemantics: false,
        child: Consumer(builder: _buildNavigation),
      );
      if (currentIndex == TaskbarDestination.library.branchIndex) {
        // StatefulShellRoute retains pages across tab switches. initState()
        // on LibraryScreen runs only once, so refresh on every actual entry.
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted &&
              widget.navigationShell.currentIndex ==
                  TaskbarDestination.library.branchIndex) {
            unawaited(
              ref.read(libraryProvider.notifier).refreshVisibleFromServer(),
            );
          }
        });
      }
    }

    return _BranchOutlet(shell: widget.navigationShell, child: _navigation);
  }

  Widget _buildNavigation(BuildContext context, WidgetRef ref, Widget? _) {
    final currentIndex = widget.navigationShell.currentIndex;
    const branch = Builder(builder: _BranchOutlet.buildBranch);
    final (
      :defaultIndex,
      destinations: taskbarDestinations,
      :navBarButtonKeyId,
      :tvSideRail,
    ) = ref.watch(_shellNavigationProvider);
    final isAtDefaultHome = currentIndex == defaultIndex;

    final isDesktopPlatform = ResponsiveBreakpoints.isDesktopPlatform();
    // Desktops and tablets offer the rail and the top bar; phones have the
    // dock and the side menu together.
    final layoutsAvailable = appLayoutsAvailable(context);
    final isTv = ref.watch(
      deviceProfileProvider.select(
        (state) => state.asData?.value.isTv ?? false,
      ),
    );
    _isTv = isTv;
    final layout = effectiveAppLayout(
      stored: ref.watch(appLayoutStyleProvider),
      isDesktopPlatform: layoutsAvailable,
      isTv: isTv,
    );

    void onDestination(TaskbarDestination destination) =>
        _onItemTapped(destination.branchIndex);

    // Every layout shares the same fixed browse menu, independent of the
    // customizable taskbar order and visibility.
    Widget withSideMenu(Widget child, {bool dockReturn = false}) =>
        AppSideMenuShell(
          isTv: isTv,
          showPageMenuButtons: layout != AppLayoutStyle.topBar,
          destinations: const <TaskbarDestination>[],
          entriesBuilder: (context, ref, menuVisible) => phoneFixedSideMenuEntries(
            context,
            ref,
            currentBranchIndex: currentIndex,
            onDestination: onDestination,
            menuVisible: menuVisible,
          ),
          currentBranchIndex: currentIndex,
          onDestination: onDestination,
          onAccount: () => openAccountScreen(context),
          canOpen: _tabAtItsFirstPage,
          // While the TV dock holds focus with content to return to, Back
          // hands focus back instead of leaving the tab (or the app).
          canPopWhenClosed:
              !dockReturn &&
              shellBackLeavesApp(
                isAtDefaultHome: isAtDefaultHome,
                isDesktopPlatform: isDesktopPlatform,
              ),
          onBackWhenClosed: () {
            if (_isTv && _restoreContentFocus()) return;
            if (!isAtDefaultHome) widget.navigationShell.goBranch(defaultIndex);
          },
          child: child,
        );

    // TV side rail (Settings switch, off by default): the dock's cells
    // and focus nodes in a vertical column, with the same jump key,
    // deterministic traversal and Back-returns-to-content gate as the
    // dock. Content is inset by the rail width via _SideRailScaffold.
    if (isTv && tvSideRail) {
      return TvSideRailEntry(
        onEnter: () => _enterSideRail(
          currentIndex: currentIndex,
          destinations: taskbarDestinations,
        ),
        child: ValueListenableBuilder<bool>(
          valueListenable: _dockReturnAvailable,
          builder: (context, dockReturn, child) => Focus(
            canRequestFocus: false,
            skipTraversal: true,
            includeSemantics: false,
            onKeyEvent: (node, event) => _onShellKey(
              event,
              navBarButtonKeyId: navBarButtonKeyId,
              currentIndex: currentIndex,
              destinations: taskbarDestinations,
              sideRail: true,
            ),
            child: withSideMenu(child!, dockReturn: dockReturn),
          ),
          child: _SideRailScaffold(
            rail: TvSideRail(
              destinations: taskbarDestinations,
              currentBranchIndex: currentIndex,
              onTap: onDestination,
              focusNodeForBranch: _dockNodeFor,
              menuFocusNode: _dockMenuFocusNode,
            ),
            child: branch,
          ),
        ),
      );
    }

    if (layout == AppLayoutStyle.sideRail) {
      return withSideMenu(
        _SideRailScaffold(
          rail: AppSideRail(
            destinations: taskbarDestinations,
            currentBranchIndex: currentIndex,
            onTap: onDestination,
            onNews: () => openNewsScreen(context, ref),
            onAccount: () => openAccountScreen(context),
          ),
          child: branch,
        ),
      );
    }

    if (layout == AppLayoutStyle.topBar) {
      // Home runs its artwork under the bar; every other branch starts below
      // it. Reserve that inset within each navigator's viewport, not around
      // the whole shell, so switching tabs does not resize the warm branches.
      final overArtwork = currentIndex == TaskbarDestination.home.branchIndex;
      return withSideMenu(
        Scaffold(
          backgroundColor: Theme.of(context).scaffoldBackgroundColor,
          body: Stack(
            children: [
              Positioned.fill(
                child: _TopBarBranchInset(
                  top: AppTopBar.totalHeight(context),
                  child: branch,
                ),
              ),
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: AppTopBar(
                  destinations: taskbarDestinations,
                  currentBranchIndex: currentIndex,
                  overArtwork: overArtwork,
                  onTap: onDestination,
                  onNews: () => openNewsScreen(context, ref),
                  onAccount: () => openAccountScreen(context),
                ),
              ),
            ],
          ),
        ),
      );
    }

    // The dock layout also carries the TV navigation-bar button: a Focus
    // ancestor of content, dock and side menu alike, so the key bubbles
    // up from wherever focus is (unless a descendant already used it, or
    // focus is stranded on the drawer scope after the menu closes), and
    // the PopScope gate above follows dock focus via the notifier. The
    // dock and branch subtrees pass through the builder untouched.
    return ValueListenableBuilder<bool>(
      valueListenable: _dockReturnAvailable,
      builder: (context, dockReturn, child) => Focus(
        canRequestFocus: false,
        skipTraversal: true,
        includeSemantics: false,
        onKeyEvent: (node, event) => _onShellKey(
          event,
          navBarButtonKeyId: navBarButtonKeyId,
          currentIndex: currentIndex,
          destinations: taskbarDestinations,
        ),
        child: withSideMenu(child!, dockReturn: dockReturn),
      ),
      child: _DockScaffold(
        isTv: isTv,
        navigationBar: CustomBottomNavBar(
          currentBranchIndex: currentIndex,
          destinations: taskbarDestinations,
          // On TV the menu is a dock tab of its own, so every side-menu
          // destination is reachable from the navigation bar.
          showMenu: layoutsAvailable || isTv,
          isTv: isTv,
          focusNodeForBranch: _dockNodeFor,
          newsFocusNode: _dockNewsFocusNode,
          menuFocusNode: _dockMenuFocusNode,
          onTap: onDestination,
          onNews: layoutsAvailable ? () => openNewsScreen(context, ref) : null,
        ),
        child: branch,
      ),
    );
  }
}
