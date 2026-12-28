import 'package:flutter/widgets.dart';

/// Lets content that owns its own D-pad traversal (home rails, the home
/// row coordinator) hand focus to the TV side rail when the viewer
/// presses toward the rail from the content edge nearest it.
///
/// The shell only inserts this scope in TV side-rail mode, so in dock
/// mode (and on phone/desktop) [tryEnter] finds nothing and the arrow
/// keeps its existing behaviour. The shell's callback applies the same
/// guards as the navigation-bar jump key: never from a text field, the
/// open side menu, or a pushed route (details, player, dialogs), and
/// the current content node is remembered so the arrow back out of the
/// rail returns exactly there.
class TvSideRailEntry extends InheritedWidget {
  const TvSideRailEntry({
    super.key,
    required this.onEnter,
    required super.child,
  });

  /// Moves focus into the rail's selected cell. Returns false when the
  /// entry is refused, so the caller keeps the key consumed as before.
  final bool Function() onEnter;

  // Called from key handlers, not build: look the scope up without
  // registering a dependency.
  static bool tryEnter(BuildContext context) =>
      context.getInheritedWidgetOfExactType<TvSideRailEntry>()?.onEnter() ??
      false;

  @override
  bool updateShouldNotify(TvSideRailEntry oldWidget) =>
      onEnter != oldWidget.onEnter;
}
