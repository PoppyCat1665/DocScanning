import 'dart:ui' as ui;

import 'package:flutter/material.dart';

/// Zoomed-in circular loupe magnifier rendered near the user's finger
/// when dragging one of the 4 perspective crop corners.
class LoupeMagnifier extends StatelessWidget {
  const LoupeMagnifier({
    super.key,
    required this.image,
    required this.normalizedFocalPoint,
    required this.viewportSize,
    this.magnification = 2.6,
    this.loupeDiameter = 128,
  });

  final ui.Image image;
  final Offset normalizedFocalPoint;
  final Size viewportSize;
  final double magnification;
  final double loupeDiameter;

  @override
  Widget build(BuildContext context) {
    final fingerX = normalizedFocalPoint.dx * viewportSize.width;
    final fingerY = normalizedFocalPoint.dy * viewportSize.height;

    // Place loupe above the finger unless near the top edge, then place below.
    final showBelow = fingerY < loupeDiameter + 36;
    final left = (fingerX - loupeDiameter / 2)
        .clamp(12.0, viewportSize.width - loupeDiameter - 12.0);
    final top = showBelow
        ? (fingerY + 42).clamp(12.0, viewportSize.height - loupeDiameter - 12.0)
        : (fingerY - loupeDiameter - 42)
            .clamp(12.0, viewportSize.height - loupeDiameter - 12.0);

    return Positioned(
      left: left,
      top: top,
      width: loupeDiameter,
      height: loupeDiameter,
      child: IgnorePointer(
        child: Container(
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(color: const Color(0xFF00E5FF), width: 3),
            boxShadow: const [
              BoxShadow(
                color: Colors.black54,
                blurRadius: 12,
                spreadRadius: 2,
              ),
            ],
          ),
          child: ClipOval(
            child: CustomPaint(
              painter: _LoupePainter(
                image: image,
                normalizedFocalPoint: normalizedFocalPoint,
                magnification: magnification,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _LoupePainter extends CustomPainter {
  const _LoupePainter({
    required this.image,
    required this.normalizedFocalPoint,
    required this.magnification,
  });

  final ui.Image image;
  final Offset normalizedFocalPoint;
  final double magnification;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(
      Offset.zero & size,
      Paint()..color = Colors.black,
    );

    final imgW = image.width.toDouble();
    final imgH = image.height.toDouble();
    final focalX = normalizedFocalPoint.dx * imgW;
    final focalY = normalizedFocalPoint.dy * imgH;

    final srcSize = (imgW < imgH ? imgW : imgH) / (magnification * 2.2);
    final srcRect = Rect.fromCenter(
      center: Offset(focalX, focalY),
      width: srcSize,
      height: srcSize,
    );
    final dstRect = Offset.zero & size;

    canvas.drawImageRect(image, srcRect, dstRect, Paint()..filterQuality = FilterQuality.medium);

    // Crosshair at the exact corner
    final center = Offset(size.width / 2, size.height / 2);
    final crossPaint = Paint()
      ..color = const Color(0xFF00E5FF)
      ..strokeWidth = 1.5;
    canvas.drawLine(
      Offset(center.dx - 16, center.dy),
      Offset(center.dx + 16, center.dy),
      crossPaint,
    );
    canvas.drawLine(
      Offset(center.dx, center.dy - 16),
      Offset(center.dx, center.dy + 16),
      crossPaint,
    );
    canvas.drawCircle(
      center,
      4,
      Paint()
        ..color = const Color(0xFF00E5FF)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.8,
    );
  }

  @override
  bool shouldRepaint(covariant _LoupePainter oldDelegate) {
    return oldDelegate.normalizedFocalPoint != normalizedFocalPoint ||
        oldDelegate.image != image;
  }
}
