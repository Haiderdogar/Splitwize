import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../theme.dart';

/// Finite motion: the coin opens into one wedge per person, with the
/// payer lifted slightly. The text alongside carries the accessible values.
class SplitWheel extends StatelessWidget {
  const SplitWheel({
    super.key,
    required this.people,
    required this.payer,
    this.size = 96,
  });

  final int people;
  final int payer;
  final double size;

  @override
  Widget build(BuildContext context) {
    final still = MediaQuery.disableAnimationsOf(context);
    return ExcludeSemantics(
      child: RepaintBoundary(
        child: TweenAnimationBuilder<double>(
          key: ValueKey((people, payer, still)),
          tween: Tween(begin: still ? 1.0 : 0.0, end: 1.0),
          duration: still ? Duration.zero : const Duration(milliseconds: 480),
          curve: Curves.easeOutCubic,
          builder: (context, t, _) => CustomPaint(
            size: Size.square(size),
            painter: _Coin(people, payer, t),
          ),
        ),
      ),
    );
  }
}

class _Coin extends CustomPainter {
  const _Coin(this.n, this.payer, this.t);

  final int n;
  final int payer;
  final double t;

  static const _faces = [
    Color(0xffa0ddc4),
    Color(0xffffbc98),
    Color(0xfff7e9bd),
    Color(0xff7bc8bb),
  ];

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.shortestSide / 120;
    canvas.save();
    canvas.translate(size.width / 2, size.height / 2 + 3 * s);
    canvas.scale(s, s);
    canvas.drawOval(
      Rect.fromCenter(center: const Offset(0, 22), width: 86, height: 47),
      Paint()
        ..color = const Color(0x5500120c)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 6),
    );
    canvas.rotate(-.21 + (1 - t) * .28);
    canvas.scale(1, .78);
    final step = math.pi * 2 / n;
    final start = -math.pi / 2 - step / 2;
    final gap = math.min(.045, step * .14);
    final ring = Rect.fromCircle(center: Offset.zero, radius: 45);
    final hole = Rect.fromCircle(center: Offset.zero, radius: 17);
    final brush = Paint()..strokeJoin = StrokeJoin.round;
    // Draw from the back of the disc forward, then lift the payer's piece.
    final order = List.generate(n, (i) => i)
      ..sort((a, b) => math.sin(start + (a + .5) * step)
          .compareTo(math.sin(start + (b + .5) * step)));
    if (payer >= 0) {
      order
        ..remove(payer)
        ..add(payer);
    }
    for (final i in order) {
      final angle = start + i * step;
      final mid = angle + step / 2;
      final face = i == payer ? SplitwizePalette.lime : _faces[i % 4];
      final distance = (i == payer ? 8 : 2) * t;
      final wedge = Path()
        ..arcTo(ring, angle + gap, step - 2 * gap, true)
        ..arcTo(hole, angle + step - gap, 2 * gap - step, false)
        ..close();
      canvas.save();
      canvas.translate(distance * math.cos(mid),
          distance * math.sin(mid) - (i == payer ? 6 * t : 0));
      brush
        ..style = PaintingStyle.fill
        ..shader = null
        ..color = Color.lerp(face, SplitwizePalette.forestDark, .46)!;
      for (var z = 11; z > 0; z--) {
        canvas.drawPath(wedge.shift(Offset(0, z.toDouble())), brush);
      }
      brush.shader = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [Color.lerp(face, Colors.white, .42)!, face],
      ).createShader(ring);
      canvas.drawPath(wedge, brush);
      brush
        ..shader = null
        ..style = PaintingStyle.stroke
        ..strokeWidth = .85
        ..color = const Color(0x91ffffff);
      canvas.drawPath(wedge, brush);
      canvas.restore();
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_Coin oldDelegate) =>
      oldDelegate.n != n || oldDelegate.payer != payer || oldDelegate.t != t;
}
