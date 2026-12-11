import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/layout.dart';
import '../phone/phone_parts.dart';
import '../theme/phone_theme.dart';

/// Two panes side by side with a draggable divider. The left pane has a
/// fixed, user-adjustable width clamped to [minLeft]..[maxLeft]; the right
/// pane takes the rest but never shrinks below [minRight].
class SplitPane extends ConsumerStatefulWidget {
  const SplitPane({
    super.key,
    required this.left,
    required this.right,
    this.initialLeftWidth = 340,
    this.minLeft = 300,
    this.maxLeft = 480,
    this.minRight = 420,
    this.onLeftWidthChanged,
    this.compact = false,
    this.detailOpen = false,
    this.onCloseDetail,
    this.detailOwnsBar = false,
  });

  /// On a phone: the open page draws its own top bar (with the back arrow
  /// it is handed through [PhoneBack]); otherwise a plain one is drawn.
  final bool detailOwnsBar;

  /// The phone layout: the left pane fills the screen until something is
  /// open ([detailOpen]); then the right pane does, with a way back.
  final bool compact;
  final bool detailOpen;

  /// Back, on a phone: close what is open and return to the list.
  final VoidCallback? onCloseDetail;

  final Widget left;
  final Widget right;
  final double initialLeftWidth;
  final double minLeft;
  final double maxLeft;
  final double minRight;
  final ValueChanged<double>? onLeftWidthChanged;

  @override
  ConsumerState<SplitPane> createState() => _SplitPaneState();
}

class _SplitPaneState extends ConsumerState<SplitPane> {
  late double _left = widget.initialLeftWidth;
  bool _hover = false;
  bool _drag = false;

  /// The PC: the width was dragged in this visit.
  bool _pcSet = false;

  /// On a phone: whether this pane is showing something full screen, as
  /// last told to the bar along the bottom.
  late final CompactDetail _detail = ref.read(compactDetailProvider.notifier);
  bool _told = false;

  void _tell(bool showing) {
    if (showing == _told) return;
    _told = showing;
    WidgetsBinding.instance.addPostFrameCallback((_) => _detail.set(this, showing));
  }

  @override
  void initState() {
    super.initState();
    _detail;
  }

  @override
  void dispose() {
    // Whatever was open here is gone with the screen.
    final detail = _detail;
    if (_told) Future.microtask(() => detail.set(this, false));
    super.dispose();
  }

  @override
  void didUpdateWidget(SplitPane old) {
    super.didUpdateWidget(old);
    // The saved width can arrive a moment after the first frame.
    if (old.initialLeftWidth != widget.initialLeftWidth && !_drag) _left = widget.initialLeftWidth;
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    _tell(widget.compact && widget.detailOpen);
    if (widget.compact) {
      if (!widget.detailOpen) return widget.left;
      return PopScope(
        // The phone's own back button, or a swipe from the edge, returns to the list.
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) widget.onCloseDetail?.call();
        },
        child: PhoneBack(
          onBack: widget.onCloseDetail,
          child: widget.detailOwnsBar
              ? widget.right
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    PhoneAppBar(onBack: widget.onCloseDetail, backKey: phoneBackKey),
                    Expanded(child: widget.right),
                  ],
                ),
        ),
      );
    }
    final look = PhoneLook.of(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final maxLeft = (constraints.maxWidth - widget.minRight).clamp(widget.minLeft, widget.maxLeft);
        final left = _left.clamp(widget.minLeft, maxLeft).toDouble();
        // The PC: the list straight on the page, and what is open in a
        // rounded box of its own beside it. The gap between them is the
        // handle that sets the list's width.
        if (look != null && look.pc) {
          // The PC's list is wider than the old one was; a width saved by
          // the old look starts at the new one.
          final pcMax = (constraints.maxWidth - 30 - widget.minRight).clamp(340.0, 560.0);
          final left = (_left <= 344 && !_pcSet ? 420.0 : _left).clamp(340.0, pcMax).toDouble();
          final maxLeft = pcMax;
          return Padding(
            padding: const EdgeInsets.fromLTRB(6, 6, 16, 14),
            child: Row(
              children: [
                SizedBox(width: left, child: widget.left),
                MouseRegion(
                  cursor: SystemMouseCursors.resizeLeftRight,
                  onEnter: (_) => setState(() => _hover = true),
                  onExit: (_) => setState(() => _hover = false),
                  child: GestureDetector(
                    key: const ValueKey('split-handle'),
                    behavior: HitTestBehavior.opaque,
                    onHorizontalDragStart: (_) => setState(() {
                      _drag = true;
                      _pcSet = true;
                      _left = left;
                    }),
                    onHorizontalDragUpdate: (d) => setState(() => _left = (_left + d.delta.dx).clamp(340.0, maxLeft)),
                    onHorizontalDragEnd: (_) {
                      setState(() => _drag = false);
                      widget.onLeftWidthChanged?.call(_left.clamp(340.0, maxLeft).toDouble());
                    },
                    child: SizedBox(
                      width: 8,
                      child: Center(
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 120),
                          width: 3,
                          margin: const EdgeInsets.symmetric(vertical: 24),
                          decoration: BoxDecoration(color: _drag || _hover ? scheme.primary : Colors.transparent, borderRadius: BorderRadius.circular(2)),
                        ),
                      ),
                    ),
                  ),
                ),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Material(
                      key: const ValueKey('pc-open-box'),
                      color: look.row,
                      borderRadius: BorderRadius.circular(20),
                      clipBehavior: Clip.antiAlias,
                      child: SizedBox.expand(child: widget.right),
                    ),
                  ),
                ),
              ],
            ),
          );
        }
        return Row(
          children: [
            SizedBox(width: left, child: widget.left),
            MouseRegion(
              cursor: SystemMouseCursors.resizeLeftRight,
              onEnter: (_) => setState(() => _hover = true),
              onExit: (_) => setState(() => _hover = false),
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onHorizontalDragStart: (_) => setState(() => _drag = true),
                onHorizontalDragUpdate: (d) => setState(() => _left = (left + d.delta.dx).clamp(widget.minLeft, maxLeft)),
                onHorizontalDragEnd: (_) {
                  setState(() => _drag = false);
                  // The width as of the last move, not as of the last frame drawn.
                  widget.onLeftWidthChanged?.call(_left.clamp(widget.minLeft, maxLeft).toDouble());
                },
                child: SizedBox(
                  width: 8,
                  child: Center(
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 120),
                      width: _drag || _hover ? 3 : 1,
                      height: double.infinity,
                      color: _drag || _hover ? scheme.primary : scheme.outlineVariant,
                    ),
                  ),
                ),
              ),
            ),
            Expanded(child: widget.right),
          ],
        );
      },
    );
  }
}
