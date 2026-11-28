import 'dart:typed_data';

import 'package:flutter/material.dart';

/// Interactive Before / After split-slider widget for comparing
/// the cleaned scan against the original pre-clean image.
class BeforeAfterSlider extends StatefulWidget {
  const BeforeAfterSlider({
    super.key,
    required this.beforeBytes,
    required this.afterBytes,
    this.beforeLabel = 'BEFORE',
    this.afterLabel = 'CLEANED',
  });

  final Uint8List beforeBytes;
  final Uint8List afterBytes;
  final String beforeLabel;
  final String afterLabel;

  @override
  State<BeforeAfterSlider> createState() => _BeforeAfterSliderState();
}

class _BeforeAfterSliderState extends State<BeforeAfterSlider> {
  double _splitFraction = 0.5;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final dividerX = width * _splitFraction;

        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onHorizontalDragUpdate: (details) {
            setState(() {
              _splitFraction =
                  ((_splitFraction * width + details.delta.dx) / width)
                      .clamp(0.05, 0.95);
            });
          },
          onTapDown: (details) {
            setState(() {
              _splitFraction =
                  (details.localPosition.dx / width).clamp(0.05, 0.95);
            });
          },
          child: Stack(
            fit: StackFit.expand,
            children: [
              // Right side: After (Cleaned)
              Image.memory(
                widget.afterBytes,
                fit: BoxFit.contain,
                gaplessPlayback: true,
              ),

              // Left side: Before (Original) clipped to splitFraction
              ClipRect(
                clipper: _LeftSplitClipper(_splitFraction),
                child: Image.memory(
                  widget.beforeBytes,
                  fit: BoxFit.contain,
                  gaplessPlayback: true,
                ),
              ),

              // Labels
              Positioned(
                top: 12,
                left: 12,
                child: _SplitBadge(label: widget.beforeLabel),
              ),
              Positioned(
                top: 12,
                right: 12,
                child: _SplitBadge(label: widget.afterLabel, highlight: true),
              ),

              // Vertical divider line + handle
              Positioned(
                left: dividerX - 1.5,
                top: 0,
                bottom: 0,
                child: Container(
                  width: 3,
                  color: const Color(0xFF00E5FF),
                ),
              ),
              Positioned(
                left: dividerX - 18,
                top: constraints.maxHeight / 2 - 18,
                child: Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(
                    color: const Color(0xFF00E5FF),
                    shape: BoxShape.circle,
                    border: Border.all(color: Colors.white, width: 2),
                    boxShadow: const [
                      BoxShadow(color: Colors.black45, blurRadius: 8),
                    ],
                  ),
                  child: const Icon(
                    Icons.compare_arrows_rounded,
                    color: Colors.black,
                    size: 20,
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _LeftSplitClipper extends CustomClipper<Rect> {
  const _LeftSplitClipper(this.fraction);
  final double fraction;

  @override
  Rect getClip(Size size) {
    return Rect.fromLTWH(0, 0, size.width * fraction, size.height);
  }

  @override
  bool shouldReclip(covariant _LeftSplitClipper oldClipper) {
    return oldClipper.fraction != fraction;
  }
}

class _SplitBadge extends StatelessWidget {
  const _SplitBadge({required this.label, this.highlight = false});
  final String label;
  final bool highlight;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: highlight
            ? const Color(0xFF00E5FF).withOpacity(0.88)
            : Colors.black.withOpacity(0.65),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Text(
        label,
        style: TextStyle(
          color: highlight ? Colors.black : Colors.white,
          fontSize: 11,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.6,
        ),
      ),
    );
  }
}
