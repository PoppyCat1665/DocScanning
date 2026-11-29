import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../models/scan_page.dart';
import '../services/vision_service.dart';
import '../widgets/loupe_magnifier.dart';
import 'edit_screen.dart';

class CropScreen extends StatefulWidget {
  const CropScreen({
    super.key,
    required this.originalBytes,
    required this.initialCorners,
    this.pageSize = PageSizePreset.auto,
  });

  final Uint8List originalBytes;
  final List<Offset> initialCorners;
  final PageSizePreset pageSize;

  @override
  State<CropScreen> createState() => _CropScreenState();
}

class _CropScreenState extends State<CropScreen> {
  late List<Offset> _corners;
  ui.Image? _decodedImage;
  int? _activeCornerIndex;
  bool _isProcessing = false;

  @override
  void initState() {
    super.initState();
    _corners = List<Offset>.from(widget.initialCorners);
    _decodeUiImage();
  }

  Future<void> _decodeUiImage() async {
    final completer = Completer<ui.Image>();
    ui.decodeImageFromList(widget.originalBytes, completer.complete);
    final img = await completer.future;
    if (mounted) {
      setState(() => _decodedImage = img);
    }
  }

  @override
  void dispose() {
    _decodedImage?.dispose();
    super.dispose();
  }

  Future<void> _reAutoDetect() async {
    final img = _decodedImage;
    setState(() => _isProcessing = true);
    try {
      final detected = await VisionService.detectPaperCorners(
        widget.originalBytes,
        expectedWidth: img?.width,
        expectedHeight: img?.height,
      );
      if (mounted) {
        setState(() => _corners = List<Offset>.from(detected.corners));
      }
    } finally {
      if (mounted) setState(() => _isProcessing = false);
    }
  }

  Future<void> _confirmAndWarp() async {
    final img = _decodedImage;
    setState(() => _isProcessing = true);
    try {
      final croppedBytes = await VisionService.warpDocument(
        widget.originalBytes,
        _corners,
        expectedWidth: img?.width,
        expectedHeight: img?.height,
        pageSize: widget.pageSize,
      );
      final autoBw = await VisionService.applyFilter(
        croppedBytes,
        FilterPreset.crispBW,
      );

      final page = ScanPage(
        id: DateTime.now().microsecondsSinceEpoch.toString(),
        originalBytes: widget.originalBytes,
        croppedBytes: croppedBytes,
        displayBytes: autoBw,
        corners: List<Offset>.from(_corners),
        activeFilter: FilterPreset.crispBW,
        pageSize: widget.pageSize,
      );

      if (!mounted) return;
      final editedPage = await Navigator.of(context).push<ScanPage>(
        MaterialPageRoute(
          builder: (_) => EditScreen(page: page),
        ),
      );

      if (!mounted) return;
      if (editedPage != null) {
        Navigator.of(context).pop(editedPage);
      }
    } finally {
      if (mounted) setState(() => _isProcessing = false);
    }
  }

  int? _findNearestCorner(Offset localPos, Size viewportSize) {
    int? bestIdx;
    double bestDist = 44.0; // Touch hit radius in logical px
    for (int i = 0; i < _corners.length; i++) {
      final cornerPx = Offset(
        _corners[i].dx * viewportSize.width,
        _corners[i].dy * viewportSize.height,
      );
      final dist = (cornerPx - localPos).distance;
      if (dist < bestDist) {
        bestDist = dist;
        bestIdx = i;
      }
    }
    return bestIdx;
  }

  @override
  Widget build(BuildContext context) {
    final img = _decodedImage;

    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: const Color(0xFF12161C),
        title: const Text('Adjust Corners'),
        actions: [
          TextButton.icon(
            onPressed: _isProcessing ? null : _reAutoDetect,
            icon: const Icon(Icons.auto_fix_high, size: 18),
            label: const Text('Auto'),
          ),
          TextButton(
            onPressed: _isProcessing
                ? null
                : () => setState(
                      () => _corners =
                          List<Offset>.from(VisionService.defaultCorners),
                    ),
            child: const Text('Full'),
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: Center(
              child: img == null
                  ? const CircularProgressIndicator()
                  : AspectRatio(
                      aspectRatio: img.width / img.height,
                      child: LayoutBuilder(
                        builder: (context, constraints) {
                          final viewport = constraints.biggest;
                          return GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onPanStart: (details) {
                              final idx = _findNearestCorner(
                                details.localPosition,
                                viewport,
                              );
                              if (idx != null) {
                                setState(() => _activeCornerIndex = idx);
                              }
                            },
                            onPanUpdate: (details) {
                              final idx = _activeCornerIndex;
                              if (idx == null) return;
                              final nx = (details.localPosition.dx /
                                      viewport.width)
                                  .clamp(0.0, 1.0);
                              final ny = (details.localPosition.dy /
                                      viewport.height)
                                  .clamp(0.0, 1.0);
                              setState(() {
                                _corners[idx] = Offset(nx, ny);
                              });
                            },
                            onPanEnd: (_) {
                              setState(() => _activeCornerIndex = null);
                            },
                            onPanCancel: () {
                              setState(() => _activeCornerIndex = null);
                            },
                            child: Stack(
                              fit: StackFit.expand,
                              children: [
                                Image.memory(
                                  widget.originalBytes,
                                  fit: BoxFit.fill,
                                ),
                                CustomPaint(
                                  painter: _CropQuadPainter(
                                    corners: _corners,
                                    activeIndex: _activeCornerIndex,
                                  ),
                                ),
                                if (_activeCornerIndex != null)
                                  LoupeMagnifier(
                                    image: img,
                                    normalizedFocalPoint:
                                        _corners[_activeCornerIndex!],
                                    viewportSize: viewport,
                                  ),
                              ],
                            ),
                          );
                        },
                      ),
                    ),
            ),
          ),
          SafeArea(
            top: false,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
              color: const Color(0xFF12161C),
              child: Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: _isProcessing
                          ? null
                          : () => Navigator.of(context).pop(),
                      style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        side: const BorderSide(color: Colors.white24),
                      ),
                      child: const Text('Retake'),
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    flex: 2,
                    child: FilledButton.icon(
                      onPressed: _isProcessing ? null : _confirmAndWarp,
                      style: FilledButton.styleFrom(
                        backgroundColor: const Color(0xFF00E5FF),
                        foregroundColor: Colors.black,
                        padding: const EdgeInsets.symmetric(vertical: 14),
                      ),
                      icon: _isProcessing
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.black,
                              ),
                            )
                          : const Icon(Icons.crop_rounded),
                      label: Text(
                        _isProcessing ? 'Flattening...' : 'Flatten Page',
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _CropQuadPainter extends CustomPainter {
  const _CropQuadPainter({
    required this.corners,
    required this.activeIndex,
  });

  final List<Offset> corners;
  final int? activeIndex;

  @override
  void paint(Canvas canvas, Size size) {
    final pts = corners
        .map((c) => Offset(c.dx * size.width, c.dy * size.height))
        .toList();

    // Darken outside the selected quad
    final outer = Path()..addRect(Offset.zero & size);
    final inner = Path()
      ..moveTo(pts[0].dx, pts[0].dy)
      ..lineTo(pts[1].dx, pts[1].dy)
      ..lineTo(pts[2].dx, pts[2].dy)
      ..lineTo(pts[3].dx, pts[3].dy)
      ..close();
    final overlayPath = Path.combine(PathOperation.difference, outer, inner);
    canvas.drawPath(
      overlayPath,
      Paint()..color = Colors.black.withOpacity(0.48),
    );

    // Quad border
    canvas.drawPath(
      inner,
      Paint()
        ..color = const Color(0xFF00E5FF)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.5,
    );

    // 4 draggable corner handles
    for (int i = 0; i < pts.length; i++) {
      final isActive = i == activeIndex;
      canvas.drawCircle(
        pts[i],
        isActive ? 15 : 12,
        Paint()..color = const Color(0xFF00E5FF).withOpacity(0.3),
      );
      canvas.drawCircle(
        pts[i],
        isActive ? 9 : 7,
        Paint()..color = const Color(0xFF00E5FF),
      );
      canvas.drawCircle(
        pts[i],
        isActive ? 9 : 7,
        Paint()
          ..color = Colors.white
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _CropQuadPainter oldDelegate) {
    return oldDelegate.corners != corners ||
        oldDelegate.activeIndex != activeIndex;
  }
}
