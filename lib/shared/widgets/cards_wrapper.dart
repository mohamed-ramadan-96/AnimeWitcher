import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';

import '../../core/utils/responsive_breakpoints.dart';
import 'card_flight.dart';

class CardsWrapper extends StatefulWidget {
  final Widget child;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  /// An optional focused-card action on Context Menu or Shift+F10.
  final VoidCallback? onKeyboardContextAction;
  final double scaleFactor;
  final bool openWithCardFlight;

  /// Keep an existing image and Hero mounted while scaling the card.
  /// Opt in by card type: some cards initialize separate hover effects
  /// when their first ScaleTransition is installed.
  final bool retainChildOnScale;
  final bool autoFocus;

  /// False removes the card itself from D-pad/keyboard traversal while
  /// keeping taps and any focusable children. The TV hero uses this: the
  /// carousel anchor is its one stop, not the full-bleed slide under it.
  final bool focusable;
  final BorderRadius? borderRadius;

  /// TV focus ring hugs only the top portion of the card with this
  /// width/height aspect (the poster), leaving the caption below it
  /// outside the ring. Null rings the whole card.
  final double? focusRingAspectRatio;

  /// TV focus ring stops this far above the card's bottom edge (the
  /// caption height), for cards whose image height is not a fixed
  /// aspect of the width. Ignored when [focusRingAspectRatio] is set.
  final double focusRingBottomInset;
  final FocusNode? focusNode;
  final CardFlightSourceRegistry? flightSourceRegistry;
  final Object? flightSourceIdentity;

  const CardsWrapper({
    super.key,
    required this.child,
    required this.onTap,
    this.onLongPress,
    this.onKeyboardContextAction,
    this.scaleFactor = 1.03,
    this.openWithCardFlight = true,
    this.retainChildOnScale = false,
    this.autoFocus = false,
    this.focusable = true,
    this.borderRadius,
    this.focusRingAspectRatio,
    this.focusRingBottomInset = 0,
    this.focusNode,
    this.flightSourceRegistry,
    this.flightSourceIdentity,
  });

  @override
  State<CardsWrapper> createState() => _CardsWrapperState();
}

class _CardsWrapperState extends State<CardsWrapper>
    with SingleTickerProviderStateMixin {
  // Lazily-built. Hundreds of cards live offscreen in long rails and never
  // get focused or hovered — creating an AnimationController for each one
  // up front wastes vsync registrations and Tween allocations.
  AnimationController? _controller;
  Animation<double>? _scaleAnimation;
  bool _isFocused = false;
  bool _isHovered = false;

  // Captured in build (where inherited lookups are legal) for the
  // post-frame ensureVisible in [_onFocusChange].
  bool _isTv = false;
  late FocusNode _node;

  /// Whether the select/enter key is currently held down.
  bool _selectKeyDown = false;

  /// Set to true once the first KeyRepeatEvent fires (OS-level long press).
  bool _longPressTriggered = false;

  @override
  void initState() {
    super.initState();
    _node = widget.focusNode ?? FocusNode();

    if (widget.autoFocus) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _node.requestFocus();
      });
    }
  }

  @override
  void didUpdateWidget(covariant CardsWrapper oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.focusNode != oldWidget.focusNode) {
      if (oldWidget.focusNode == null) _node.dispose();
      _node = widget.focusNode ?? FocusNode();
    }
  }

  @override
  void dispose() {
    _controller?.dispose();
    if (widget.focusNode == null) {
      _node.dispose();
    } else {
      if (widget.focusNode!.hasFocus) {
        widget.focusNode!.unfocus();
      }
    }
    super.dispose();
  }

  void _ensureController() {
    if (_controller != null) return;
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 200),
    );
    _scaleAnimation = Tween<double>(
      begin: 1.0,
      end: widget.scaleFactor,
    ).animate(CurvedAnimation(parent: _controller!, curve: Curves.easeInOut));
  }

  void _updateAnimation() {
    // In D-pad/keyboard mode the border+glow is the focus indicator; skip
    // scale on phones/desktops to prevent edge items from overflowing
    // the viewport. On TV the focused card grows slightly instead: the
    // scale is a paint transform on the already-decoded poster (the
    // retained-child path never relayouts or re-decodes), and only the
    // one focused card animates, so the weak TV GPU pays for a single
    // transform per focus move. Hover never scales on TV.
    final isDpad =
        FocusManager.instance.highlightMode == FocusHighlightMode.traditional;
    final shouldScale = _isTv
        ? _isFocused
        : (_isHovered || (_isFocused && !isDpad));
    // Fixed-size banners still pause on hover. Inserting a no-op scale
    // transition here would remount their Play button on first entry.
    if (shouldScale && widget.scaleFactor != 1) {
      _ensureController();
      _controller!.forward();
    } else {
      _controller?.reverse();
    }
  }

  void _onFocusChange(bool hasFocus) {
    if (!hasFocus) {
      _selectKeyDown = false;
      _longPressTriggered = false;
    }
    setState(() {
      _isFocused = hasFocus;
    });
    _updateAnimation();
    if (hasFocus) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final ro = context.findRenderObject();
        if (ro is! RenderBox || !ro.hasSize) return;
        // A long glide feels laggy under a D-pad; keep it snappy on TV.
        final duration = Duration(milliseconds: _isTv ? 150 : 380);
        const curve = Curves.fastOutSlowIn;

        // Horizontal: always center the focused card inside its row so the
        // active card stays in the middle of the screen as the user walks
        // along the row. But when the nearest horizontal scrollable is a
        // PageView (e.g. a details poster grid inside a TabBarView), there
        // is no row to center in — ensureVisible would slide the pager
        // half a page. Skip horizontal scrolling then; vertical below
        // still runs, targeting the card itself.
        final hScroll = Scrollable.maybeOf(context, axis: Axis.horizontal);
        final hIsPager = hScroll?.widget.controller is PageController;
        if (!hIsPager) {
          hScroll?.position.ensureVisible(
            ro,
            alignment: 0.5,
            duration: duration,
            curve: curve,
          );
        }

        // Vertical: only scroll if the row is actually clipped. Target the
        // horizontal parent scrollable row's RenderObject to prevent
        // horizontal animation coordinate mutations from fighting with
        // vertical scrolling, which causes screen jitter/jumping.
        final vScroll = Scrollable.maybeOf(context, axis: Axis.vertical);
        if (vScroll != null) {
          final scrollBox = vScroll.context.findRenderObject();
          if (scrollBox is RenderBox && scrollBox.hasSize) {
            // A pager is not a row: target the card, not the whole page.
            final targetContext = (hIsPager ? null : hScroll)?.context ??
                context;
            final targetRo = targetContext.findRenderObject();
            if (targetRo is RenderBox && targetRo.hasSize) {
              final top = targetRo
                  .localToGlobal(Offset.zero, ancestor: scrollBox)
                  .dy;
              final bottom = top + targetRo.size.height;
              final viewportH = scrollBox.size.height;
              if (top < 0 || bottom > viewportH) {
                vScroll.position.ensureVisible(
                  targetRo,
                  alignment: 0.5,
                  duration: duration,
                  curve: curve,
                );
              }
            }
          }
        }
      });
    }
  }

  void _activate() {
    if (widget.openWithCardFlight) {
      CardFlight.run(context, widget.onTap, identity: widget.key);
    } else {
      widget.onTap();
    }
  }

  void _onHover(bool isHovered) {
    // A fixed banner has no hover chrome; still refresh a focused card's
    // keyboard border or let an existing transition return to rest.
    if (widget.scaleFactor == 1 && !_isFocused && _controller == null) {
      _isHovered = isHovered;
      return;
    }
    setState(() {
      _isHovered = isHovered;
    });
    _updateAnimation();
  }

  bool get _partialRing =>
      _isTv &&
      (widget.focusRingAspectRatio != null ||
          widget.focusRingBottomInset > 0);

  bool get _showRing =>
      _isFocused &&
      FocusManager.instance.highlightMode == FocusHighlightMode.traditional;

  BoxDecoration _decoration(BuildContext context) => BoxDecoration(
    borderRadius:
        widget.borderRadius ?? const BorderRadius.all(Radius.circular(12)),
    border: _showRing
        ? Border.all(
            color: Theme.of(context).colorScheme.primary,
            // Thin on TV: the grow + accent colour carry visibility;
            // a thick ring covered caption text under the poster.
            width: _isTv ? 1.5 : 2,
          )
        : null,
  );

  Widget _buildCard(BuildContext context) {
    // Foreground decoration: a background border insets the child by its
    // width, so the poster shrank and the caption reflowed on focus.
    // On TV, cards with a caption ring only the poster area: the ring
    // is an overlay sized to the image, never over the caption lines.
    final ringAspect = widget.focusRingAspectRatio;
    final Widget card;
    if (_isTv && (ringAspect != null || widget.focusRingBottomInset > 0)) {
      card = Stack(
        clipBehavior: Clip.none,
        children: [
          widget.child,
          if (_showRing)
            Positioned.fill(
              bottom: widget.focusRingBottomInset,
              child: IgnorePointer(
                child: LayoutBuilder(
                  builder: (context, constraints) => Align(
                    alignment: Alignment.topCenter,
                    child: SizedBox(
                      width: constraints.maxWidth,
                      height: ringAspect == null
                          ? constraints.maxHeight
                          : (constraints.maxWidth / ringAspect)
                              .clamp(0.0, constraints.maxHeight),
                      child: DecoratedBox(
                        decoration: _decoration(context),
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      );
    } else {
      card = Container(
        foregroundDecoration: _decoration(context),
        child: widget.child,
      );
    }
    final animation = _scaleAnimation;
    if (animation == null) return card;
    return ScaleTransition(scale: animation, child: card);
  }

  @override
  Widget build(BuildContext context) {
    _isTv = context.isTv;
    final controls = Focus(
      focusNode: _node,
      canRequestFocus: widget.focusable,
      skipTraversal: !widget.focusable,
      onFocusChange: _onFocusChange,
      onKeyEvent: (node, event) {
        final contextAction = widget.onKeyboardContextAction;
        if (contextAction != null) {
          final shortcut = switch (event.logicalKey) {
            LogicalKeyboardKey.contextMenu => const SingleActivator(
              LogicalKeyboardKey.contextMenu,
              includeRepeats: false,
            ),
            LogicalKeyboardKey.f10 => const SingleActivator(
              LogicalKeyboardKey.f10,
              shift: true,
              includeRepeats: false,
            ),
            _ => null,
          };
          if (shortcut?.accepts(event, HardwareKeyboard.instance) ?? false) {
            contextAction();
            return KeyEventResult.handled;
          }
        }
        if (event.logicalKey == LogicalKeyboardKey.select ||
            event.logicalKey == LogicalKeyboardKey.enter ||
            event.logicalKey == LogicalKeyboardKey.space) {
          if (event is KeyDownEvent) {
            if (widget.onLongPress == null) {
              // No long-press handler — fire tap immediately.
              _activate();
              return KeyEventResult.handled;
            }
            // Start tracking the press; don't fire anything yet.
            _selectKeyDown = true;
            _longPressTriggered = false;
            return KeyEventResult.handled;
          } else if (event is KeyRepeatEvent) {
            // The OS fires KeyRepeatEvent after the platform key-repeat
            // delay (~500 ms). Treat the first repeat as a long press.
            if (_selectKeyDown &&
                !_longPressTriggered &&
                widget.onLongPress != null) {
              _longPressTriggered = true;
              widget.onLongPress!();
            }
            return KeyEventResult.handled;
          } else if (event is KeyUpEvent) {
            // Short press: no repeat was received before release → tap.
            if (_selectKeyDown && !_longPressTriggered) {
              _activate();
            }
            _selectKeyDown = false;
            _longPressTriggered = false;
            return KeyEventResult.handled;
          }
        }
        return KeyEventResult.ignored;
      },
      child: MouseRegion(
        onEnter: (_) => _onHover(true),
        onExit: (_) => _onHover(false),
        child: GestureDetector(
          onTap: _activate,
          onLongPress: widget.onLongPress,
          child: widget.retainChildOnScale
              ? _CardFace(
                  animation: _scaleAnimation,
                  // A partial (poster-only) ring is painted by
                  // _RenderCardFace itself; the foreground decoration
                  // must not also ring the whole card over the caption.
                  decoration: _partialRing
                      ? BoxDecoration(
                          borderRadius: widget.borderRadius ??
                              const BorderRadius.all(Radius.circular(12)),
                        )
                      : _decoration(context),
                  ringColor: _partialRing && _showRing
                      ? Theme.of(context).colorScheme.primary
                      : null,
                  ringAspect: widget.focusRingAspectRatio,
                  ringBottomInset: widget.focusRingBottomInset,
                  child: widget.child,
                )
              : Builder(builder: _buildCard),
        ),
      ),
    );
    return CardFlightSource(
      registry: widget.flightSourceRegistry,
      identity: widget.flightSourceIdentity,
      child: controls,
    );
  }
}

// Inserting a ScaleTransition on first hover would replace the whole
// card, including its Hero and image state. Scale the existing decoration
// instead, with no transform widget or animation on untouched cards.
class _CardFace extends DecoratedBox {
  _CardFace({
    required this.animation,
    required BoxDecoration decoration,
    required Widget child,
    this.ringColor,
    this.ringAspect,
    this.ringBottomInset = 0,
  }) : super(
         decoration: decoration,
         position: DecorationPosition.foreground,
         child: child,
       );

  final Animation<double>? animation;
  final Color? ringColor;
  final double? ringAspect;
  final double ringBottomInset;

  @override
  _RenderCardFace createRenderObject(BuildContext context) => _RenderCardFace(
    decoration: decoration,
    configuration: createLocalImageConfiguration(context),
    animation: animation,
    ringColor: ringColor,
    ringAspect: ringAspect,
    ringBottomInset: ringBottomInset,
  );

  @override
  void updateRenderObject(
    BuildContext context,
    covariant _RenderCardFace renderObject,
  ) {
    super.updateRenderObject(context, renderObject);
    renderObject.animation = animation;
    renderObject.ringColor = ringColor;
    renderObject.ringAspect = ringAspect;
    renderObject.ringBottomInset = ringBottomInset;
  }
}

class _RenderCardFace extends RenderDecoratedBox {
  _RenderCardFace({
    required super.decoration,
    required super.configuration,
    required this._animation,
    this._ringColor,
    this._ringAspect,
    this._ringBottomInset = 0,
  });

  Animation<double>? _animation;
  Color? _ringColor;
  double? _ringAspect;
  double _ringBottomInset;

  set ringColor(Color? value) {
    if (_ringColor == value) return;
    _ringColor = value;
    markNeedsPaint();
  }

  set ringAspect(double? value) {
    if (_ringAspect == value) return;
    _ringAspect = value;
    markNeedsPaint();
  }

  set ringBottomInset(double value) {
    if (_ringBottomInset == value) return;
    _ringBottomInset = value;
    markNeedsPaint();
  }
  double _scale = 1;

  set animation(Animation<double>? value) {
    if (identical(_animation, value)) return;
    if (attached) _animation?.removeListener(_tick);
    _animation = value;
    if (attached) _listen();
  }

  void _listen() {
    _animation?.addListener(_tick);
    _tick();
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    if (_animation != null) _listen();
  }

  @override
  void detach() {
    _animation?.removeListener(_tick);
    super.detach();
  }

  void _tick() {
    final next = _animation?.value ?? 1.0;
    if (next == _scale) return;
    _scale = next;
    markNeedsPaint();
    markNeedsSemanticsUpdate();
  }

  Matrix4? get _transform {
    if (_scale == 1) return null;
    final center = size.center(Offset.zero);
    return Matrix4.translationValues(center.dx, center.dy, 0)
      ..scaleByDouble(_scale, _scale, 1, 1)
      ..translateByDouble(-center.dx, -center.dy, 0, 1);
  }

  void _paintWithRing(PaintingContext context, Offset offset) {
    super.paint(context, offset);
    final color = _ringColor;
    if (color == null) return;
    // Poster-only ring: bottom inset (caption height) is exact in
    // both bounded slots (poster = slot - caption) and shrink-wrap
    // (card = poster + caption). Aspect alone overran the caption
    // in fixed-height rails where the poster is shorter than
    // width / aspect, so it is only a fallback and clamped.
    var ringHeight = size.height - _ringBottomInset;
    final aspect = _ringAspect;
    if (_ringBottomInset <= 0 && aspect != null && aspect > 0) {
      ringHeight = size.width / aspect;
    }
    ringHeight = ringHeight.clamp(0.0, size.height);
    if (ringHeight <= 0) return;
    const ringWidth = 1.5;
    final radius =
        (decoration as BoxDecoration?)?.borderRadius?.resolve(
              TextDirection.ltr,
            ) ??
            BorderRadius.circular(12);
    final rect = Rect.fromLTWH(
      offset.dx + ringWidth / 2,
      offset.dy + ringWidth / 2,
      size.width - ringWidth,
      ringHeight - ringWidth,
    );
    context.canvas.drawRRect(
      radius.toRRect(rect),
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = ringWidth,
    );
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final matrix = _transform;
    if (matrix == null) {
      layer = null;
      _paintWithRing(context, offset);
    } else if (_scale == 0 || !_scale.isFinite) {
      layer = null;
    } else {
      layer = context.pushTransform(
        needsCompositing,
        offset,
        matrix,
        _paintWithRing,
        oldLayer: layer as TransformLayer?,
      );
    }
  }

  @override
  void applyPaintTransform(RenderBox child, Matrix4 transform) {
    final matrix = _transform;
    if (matrix != null) transform.multiply(matrix);
  }

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) {
    if (_scale == 1) return super.hitTest(result, position: position);
    return result.addWithPaintTransform(
      transform: _transform,
      position: position,
      hitTest: (result, local) => super.hitTest(result, position: local),
    );
  }
}
