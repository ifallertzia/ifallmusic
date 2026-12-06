import 'package:flutter/material.dart';

/// Apple Music's scrubber, as BitChord draws it: a hairline capsule with no
/// thumb knob, which thickens under your finger and settles back when you let
/// go. Material's [Slider] can't be shaped like this — it always draws a thumb
/// and a tall track — so this is drawn directly.
///
/// The visible bar is a few points tall; the widget itself takes
/// [touchHeight] so the hairline is still easy to grab.
class ThinSeekBar extends StatefulWidget {
  const ThinSeekBar({
    super.key,
    required this.value,
    required this.onChanged,
    this.onChangeStart,
    this.onChangeEnd,
    this.idleHeight = 4.5,
    this.activeHeight = 9,
    this.touchHeight = 34,
    this.activeColor = const Color(0xEBFFFFFF),
    this.inactiveColor = const Color(0x42FFFFFF),
  });

  /// 0…1, where the bar is filled to.
  final double value;
  final ValueChanged<double> onChanged;
  final ValueChanged<double>? onChangeStart;
  final ValueChanged<double>? onChangeEnd;

  /// The thin resting height and the thick height while a finger is on it.
  final double idleHeight;
  final double activeHeight;

  /// The invisible touch strip around the bar.
  final double touchHeight;
  final Color activeColor;
  final Color inactiveColor;

  @override
  State<ThinSeekBar> createState() => _ThinSeekBarState();
}

class _ThinSeekBarState extends State<ThinSeekBar> {
  bool _dragging = false;
  double _dragValue = 0;

  double get _shown => _dragging ? _dragValue : widget.value.clamp(0.0, 1.0);

  void _begin(double dx, double width) {
    final double v = (dx / width).clamp(0.0, 1.0);
    setState(() {
      _dragging = true;
      _dragValue = v;
    });
    widget.onChangeStart?.call(v);
    widget.onChanged(v);
  }

  void _move(double dx, double width) {
    final double v = (dx / width).clamp(0.0, 1.0);
    if (v == _dragValue) return;
    setState(() => _dragValue = v);
    widget.onChanged(v);
  }

  void _end() {
    if (!_dragging) return;
    final double v = _dragValue;
    setState(() => _dragging = false);
    widget.onChangeEnd?.call(v);
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints box) {
        final double width = box.maxWidth;
        // Raw pointers rather than a gesture recognizer: the bar has to
        // thicken the moment a finger touches it — a recognizer only reports
        // after the slop is crossed, and a press that never moves would leave
        // the bar thin under the finger until it lifted.
        return Listener(
          behavior: HitTestBehavior.opaque,
          onPointerDown: (PointerDownEvent e) =>
              _begin(e.localPosition.dx, width),
          onPointerMove: (PointerMoveEvent e) =>
              _move(e.localPosition.dx, width),
          onPointerUp: (_) => _end(),
          onPointerCancel: (_) => _end(),
          child: SizedBox(
            height: widget.touchHeight,
            width: width,
            child: Center(
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 140),
                curve: Curves.easeOut,
                height: _dragging ? widget.activeHeight : widget.idleHeight,
                decoration: BoxDecoration(
                  color: widget.inactiveColor,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Stack(
                  children: <Widget>[
                    FractionallySizedBox(
                      widthFactor: _shown,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: widget.activeColor,
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: const SizedBox.expand(),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
