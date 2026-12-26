import 'package:flutter/material.dart';
import 'package:flutter/services.dart'
    show KeyDownEvent, KeyEvent, KeyEventResult, LogicalKeyboardKey;

import '../../../../core/storage/library_category.dart';
import '../../../../core/utils/localized_text.dart';
import '../../../../shared/widgets/animated_sort_menu_button.dart';
import '../../../../shared/widgets/apple_liquid_glass.dart';
import 'details_hero_actions.dart';
import 'details_tv_focus.dart';

/// Builds the destructive item shown when a title is assigned to a list.
AppleNativeMenuItem buildDetailsRemoveFromListMenuItem(
  BuildContext context, {
  required String value,
}) => AppleNativeMenuItem(
  value: value,
  label: appText(
    context,
    english: 'Remove from list',
    arabic: 'إزالة من القائمة',
  ),
  systemImage: 'trash',
  icon: Icons.delete_outline_rounded,
  destructive: true,
);

/// Display only: each Details page still supplies its permitted lists and
/// handles its own selection, pending changes and account state.
enum DetailsLibraryMenuPresentation {
  anime,
  manga;

  String labelFor(BuildContext context, LibraryCategory category) {
    final (english, arabic) = switch (category) {
      LibraryCategory.favorite =>
        this == manga ? ('Favorites', 'المفضلة') : ('Favorite', 'مفضلة'),
      LibraryCategory.watching =>
        this == manga
            ? ('Reading', 'أقرأها حاليًا')
            : ('Watching', 'أشاهده حاليًا'),
      LibraryCategory.continueLater => (
        this == manga ? 'Read later' : 'Continue later',
        'أكملها لاحقًا',
      ),
      LibraryCategory.planToWatch =>
        this == manga
            ? ('Plan to read', 'أرغب بقراءتها')
            : ('Want to watch', 'أرغب بمشاهدته'),
      LibraryCategory.completed =>
        this == manga
            ? ('Completed', 'تمت قراءتها')
            : ('Watched', 'تمت مشاهدته'),
      LibraryCategory.notInterested => (
        'Not interested',
        this == manga ? 'لا أرغب بقراءتها' : 'لا أرغب بمشاهدته',
      ),
    };
    return appText(context, english: english, arabic: arabic);
  }

  (IconData, String) _glyphFor(LibraryCategory category) => switch (category) {
    LibraryCategory.favorite => (Icons.favorite_rounded, 'heart.fill'),
    LibraryCategory.watching =>
      this == manga
          ? (Icons.menu_book_rounded, 'book.fill')
          : (Icons.play_circle_fill_rounded, 'play.circle.fill'),
    LibraryCategory.continueLater => (
      Icons.pause_circle_filled_rounded,
      'pause.circle.fill',
    ),
    LibraryCategory.planToWatch => (Icons.schedule_rounded, 'clock'),
    LibraryCategory.completed => (
      Icons.check_circle_rounded,
      'checkmark.circle.fill',
    ),
    LibraryCategory.notInterested => (Icons.block_rounded, 'xmark.circle.fill'),
  };

  IconData iconFor(LibraryCategory category) => _glyphFor(category).$1;

  AppleNativeMenuItem _item(BuildContext context, LibraryCategory category) {
    final (icon, symbol) = _glyphFor(category);
    return AppleNativeMenuItem(
      value: category.storageKey,
      label: labelFor(context, category),
      systemImage: symbol,
      icon: icon,
    );
  }

  List<AppleNativeMenuItem> items(
    BuildContext context,
    Iterable<LibraryCategory> categories, {
    required LibraryCategory? current,
    required String removeValue,
  }) => [
    for (final category in categories) _item(context, category),
    if (current != null)
      buildDetailsRemoveFromListMenuItem(context, value: removeValue),
  ];
}

/// The list pill used in the scrolling anime and manga detail heroes.
class DetailsHeroLibraryMenu extends StatefulWidget {
  const DetailsHeroLibraryMenu({
    super.key,
    required this.label,
    required this.icon,
    required this.selectedList,
    required this.menuItems,
    required this.onPick,
    this.foregroundColor,
    this.fallbackColor,
    this.readableLabel = false,
  });

  final String label;
  final IconData icon;
  final String? selectedList;
  final List<AppleNativeMenuItem> Function() menuItems;
  final ValueChanged<String>? onPick;
  final Color? foregroundColor;
  final Color? fallbackColor;
  final bool readableLabel;

  @override
  State<DetailsHeroLibraryMenu> createState() =>
      _DetailsHeroLibraryMenuState();
}

class _DetailsHeroLibraryMenuState extends State<DetailsHeroLibraryMenu> {
  // PopupMenuButton has no focusNode parameter, so this node lives on an
  // outer Focus: it is the details traversal stop, the ring observes it,
  // and OK/Enter opens the menu through the button's state. The inner
  // button is ExcludeFocus'd so it never becomes a second stop; pointer
  // taps still reach it.
  final _focusNode = FocusNode();
  final _menuKey = GlobalKey<PopupMenuButtonState<String>>();

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent || widget.onPick == null) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.select ||
        key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter ||
        key == LogicalKeyboardKey.space) {
      _menuKey.currentState?.showButtonMenu();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  void dispose() {
    _focusNode.dispose();
    super.dispose();
  }

  /// Back/selection closes the popup route; without this, focus that
  /// had moved onto a menu row is dropped and the remote starts over
  /// from nowhere instead of back on the pill.
  void _restorePillFocus() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _focusNode.context != null) _focusNode.requestFocus();
    });
  }

  @override
  Widget build(BuildContext context) {
    final label = widget.label;
    final icon = widget.icon;
    final selectedList = widget.selectedList;
    final menuItems = widget.menuItems;
    final onPick = widget.onPick;
    final foregroundColor = widget.foregroundColor;
    final fallbackColor = widget.fallbackColor;
    final readableLabel = widget.readableLabel;
    final colors = Theme.of(context).colorScheme;
    // The pill inside has no tap of its own; the menu button owns focus,
    // and its default overlay is invisible over the glass fill. The ring
    // wraps the button so Add to list shows focus like every other stop.
    return DetailsTvFocusRing(
      borderRadius: BorderRadius.circular(kDetailsHeroActionHeight / 2),
      scaleOnFocus: true,
      child: Focus(
        focusNode: _focusNode,
        canRequestFocus: onPick != null,
        onKeyEvent: _onKey,
        child: ExcludeFocus(
          child: PopupMenuButton<String>(
      key: _menuKey,
      tooltip: appText(context, english: 'Choose list', arabic: 'اختر قائمة'),
      borderRadius: BorderRadius.circular(kDetailsHeroActionHeight / 2),
      padding: EdgeInsets.zero,
      offset: const Offset(0, 8),
      color: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      shadowColor: Colors.transparent,
      elevation: 0,
      shape: const RoundedRectangleBorder(),
      enabled: onPick != null,
      onCanceled: _restorePillFocus,
      onSelected: (value) {
        _restorePillFocus();
        onPick?.call(value);
      },
      itemBuilder: (menuContext) {
        final items = menuItems();
        return [
          // A custom entry, not a disabled PopupMenuItem, matching the
          // sort menu: the panel owns its rows' focus landing.
          _LibraryMenuEntry(
            child: PopupPanelFocus(
              preferredIndex: items.indexWhere(
                (item) => item.value == selectedList,
              ),
              child: BlurredMenuPanel(
                items: items,
                selectedValue: selectedList ?? '',
                tint: colors.onSurface,
                fallbackIcon: Icons.bookmark_border_rounded,
                onPick: (value) => Navigator.of(menuContext).pop(value),
              ),
            ),
          ),
        ];
      },
      child: DetailsHeroPill(
        fallbackColor: fallbackColor,
        readableLabel: readableLabel,
        label: label,
        icon: icon,
        selected: selectedList != null,
        trailing: Icon(
          Icons.keyboard_arrow_down_rounded,
          size: kDetailsHeroPillTrailingSize,
          color: readableLabel
              ? null
              : selectedList == null
              ? foregroundColor ?? colors.onSurface
              : colors.primary,
        ),
      ),
          ),
        ),
      ),
    );
  }
}

class _LibraryMenuEntry extends PopupMenuEntry<String> {
  const _LibraryMenuEntry({required this.child});

  final Widget child;

  @override
  double get height => 48;

  @override
  bool represents(String? value) => false;

  @override
  State<_LibraryMenuEntry> createState() => _LibraryMenuEntryState();
}

class _LibraryMenuEntryState extends State<_LibraryMenuEntry> {
  @override
  Widget build(BuildContext context) => widget.child;
}

class DetailsHeroFavoriteButton extends StatelessWidget {
  const DetailsHeroFavoriteButton({
    super.key,
    required this.favorite,
    required this.onPressed,
    this.foregroundColor,
    this.fallbackColor,
  });

  final bool favorite;
  final VoidCallback? onPressed;
  final Color? foregroundColor;
  final Color? fallbackColor;

  @override
  Widget build(BuildContext context) => DetailsHeroIconButton(
    icon: favorite ? Icons.favorite_rounded : Icons.favorite_border_rounded,
    tooltip: favorite
        ? appText(
            context,
            english: 'Remove favorite',
            arabic: 'إزالة من المفضلة',
          )
        : appText(
            context,
            english: 'Add to favorites',
            arabic: 'إضافة إلى المفضلة',
          ),
    foregroundColor: favorite ? const Color(0xFFFF3B30) : foregroundColor,
    fallbackColor: fallbackColor,
    onPressed: onPressed,
  );
}
