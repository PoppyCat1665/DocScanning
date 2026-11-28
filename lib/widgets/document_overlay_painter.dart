import 'package:flutter/material.dart';

class DocumentOverlayPainter extends CustomPainter {
  const DocumentOverlayPainter({
    required this.corners,
    required this.stabilityProgress,
  });

  /// Normalized [0..1] corners: topLeft, topRight, bottomRight, bottomLeft.
  final List<Offset>? corners;

  /// 0.0 to 1.0 auto-capture stability progress.
  final double stabilityProgress;

  @override
  void paint(Canvas canvas, Size size) {
    if (corners == null || corners!.length != 4) return;

    final pts = corners!
        .map((c) => Offset(c.dx * size.width, c.dy * size.height))
        .toList();

    final path = Path()
      ..moveTo(pts[0].dx, pts[0].dy)
      ..lineTo(pts[1].dx, pts[1].dy)
      ..lineTo(pts[2].dx, pts[2].dy)
      ..lineTo(pts[3].dx, pts[3].dy)
      ..close();

    final color = Color.lerp(
      const Color(0xFF00E5FF),
      const Color(0xFF00E676),
      stabilityProgress.clamp(0.0, 1.0),
    )!;

    final fillPaint = Paint()
      ..color = color.withOpacity(0.14 + 0.10 * stabilityProgress)
      ..style = PaintingStyle.fill;
    canvas.drawPath(path, fillPaint);

    final strokePaint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.5 + 1.5 * stabilityProgress
      ..strokeJoin = StrokeJoin.round;
    canvas.drawPath(path, strokePaint);

    final dotPaint = Paint()..color = color;
    final dotBorder = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2;

    for (final pt in pts) {
      canvas.drawCircle(pt, 6, dotPaint);
      canvas.drawCircle(pt, 6, dotBorder);
    }
  }

  @override
  bool shouldRepaint(covariant DocumentOverlayPainter oldDelegate) {
    return oldDelegate.corners != corners ||
        oldDelegate.stabilityProgress != stabilityProgress;
  }
}
