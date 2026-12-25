/*
 * LTvLauncher Enhanced
 *
 * This program is free software: you can redistribute it and/or modify
 * it under the terms of the GNU General Public License as published by
 * the Free Software Foundation, either version 3 of the License, or
 * (at your option) any later version.
 *
 * This program is distributed in the hope that it will be useful,
 * but WITHOUT ANY WARRANTY; without even the implied warranty of
 * MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
 * GNU General Public License for more details.
 *
 * You should have received a copy of the GNU General Public License
 * along with this program.  If not, see <https://www.gnu.org/licenses/>.
 */

import 'package:flutter/material.dart';

/// The double outline (accent color, then black) around the focused card.
///
/// With [animate] it pulses for [pulseDuration] when it appears and then stays fully visible. It does not
/// pulse forever: that would redraw the screen on every frame while nobody touches the remote.
class PulsingOutline extends StatefulWidget {
  final BorderRadius borderRadius;
  final BorderRadius innerBorderRadius;
  final Color accentColor;
  final bool animate;

  const PulsingOutline({
    super.key,
    required this.borderRadius,
    required this.innerBorderRadius,
    required this.accentColor,
    required this.animate,
  });

  /// One fade, in or out. An odd number of them, starting with a fade in, ends fully visible.
  static const _fadeDuration = Duration(milliseconds: 1200);
  static const _fades = 5;
  static final Duration pulseDuration = _fadeDuration * _fades;

  @override
  State<PulsingOutline> createState() => _PulsingOutlineState();
}

class _PulsingOutlineState extends State<PulsingOutline> with SingleTickerProviderStateMixin {
  late final AnimationController _controller =
      AnimationController(vsync: this, duration: PulsingOutline.pulseDuration, value: widget.animate ? 0 : 1);

  @override
  void initState() {
    super.initState();
    if (widget.animate) _controller.forward();
  }

  @override
  void didUpdateWidget(PulsingOutline oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.animate == widget.animate) return;
    if (widget.animate) {
      _controller.forward(from: 0);
    } else {
      _controller.value = 1;
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  /// 0.4 to 1.0 and back, once per two fades.
  double get _opacity {
    final position = (_controller.value * PulsingOutline._fades) % 2;
    final visible = position <= 1 ? position : 2 - position;
    return 0.4 + visible * 0.6;
  }

  @override
  Widget build(BuildContext context) => IgnorePointer(
    // Only the outline is redrawn while it pulses, not the picture and shadow of the card.
    child: RepaintBoundary(
      child: AnimatedBuilder(
        animation: _controller,
        builder: (context, _) => Stack(
          fit: StackFit.expand,
          children: [
            DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: widget.borderRadius,
                border: Border.all(color: widget.accentColor.withOpacity(_opacity), width: 2),
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(2),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: widget.innerBorderRadius,
                  border: Border.all(color: Colors.black.withOpacity(_opacity), width: 2),
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}
