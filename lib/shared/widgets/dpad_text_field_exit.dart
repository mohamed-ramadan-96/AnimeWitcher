import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// D-pad exits for a text field, mirroring the search query editor's key
/// handling (`search_query_keyboard.dart`) and CustomTextField: in a
/// single-line field, Up/Down move focus instead of sitting on the caret, so
/// a remote can always leave the field. Left/Right stay with the caret.
///
/// Assign this as the field focus node's `onKeyEvent`; an ancestor handler
/// would run after the editor's own shortcuts and never see the arrows.
///
/// [multiline] keeps caret behaviour for Up/Down (they move between lines)
/// and only lets Escape drop focus, after which directional traversal works
/// again. [escapeExits] does the same for a single-line field; leave it off
/// where Escape already means something (closing a dialog or a search).
/// [directional] moves to the nearest focusable above/below instead of the
/// next/previous in traversal order, for fields sitting over a list.
KeyEventResult handleDpadTextFieldExit(
  FocusNode node,
  KeyEvent event, {
  bool multiline = false,
  bool directional = false,
  bool escapeExits = false,
  TextEditingValue? value,
}) {
  if (event is! KeyDownEvent) return KeyEventResult.ignored;
  // The arrows and Escape belong to the IME until its candidate commits.
  if (value != null &&
      value.isComposingRangeValid &&
      !value.composing.isCollapsed) {
    return KeyEventResult.ignored;
  }
  if (event.logicalKey == LogicalKeyboardKey.escape &&
      (multiline || escapeExits)) {
    node.unfocus();
    return KeyEventResult.handled;
  }
  if (multiline) return KeyEventResult.ignored;
  final moved = switch (event.logicalKey) {
    LogicalKeyboardKey.arrowUp =>
      directional
          ? node.focusInDirection(TraversalDirection.up)
          : node.previousFocus(),
    LogicalKeyboardKey.arrowDown =>
      directional
          ? node.focusInDirection(TraversalDirection.down)
          : node.nextFocus(),
    _ => false,
  };
  // Nowhere to go: let the editor have the key rather than swallowing it.
  return moved ? KeyEventResult.handled : KeyEventResult.ignored;
}

/// Owns a focus node wired with [handleDpadTextFieldExit] for a field whose
/// host has no node of its own. Pass the node to the field in [builder].
class DpadExitFocus extends StatefulWidget {
  const DpadExitFocus({
    super.key,
    required this.builder,
    this.multiline = false,
    this.directional = false,
    this.escapeExits = false,
  });

  final Widget Function(FocusNode focusNode) builder;
  final bool multiline;
  final bool directional;
  final bool escapeExits;

  @override
  State<DpadExitFocus> createState() => _DpadExitFocusState();
}

class _DpadExitFocusState extends State<DpadExitFocus> {
  late final FocusNode _focusNode = FocusNode(
    onKeyEvent: (node, event) => handleDpadTextFieldExit(
      node,
      event,
      multiline: widget.multiline,
      directional: widget.directional,
      escapeExits: widget.escapeExits,
    ),
  );

  @override
  void dispose() {
    _focusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(_focusNode);
}
