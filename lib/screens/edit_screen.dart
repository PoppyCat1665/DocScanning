import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../models/scan_page.dart';
import '../services/offline_cleaner_service.dart';
import '../services/vision_service.dart';
import '../widgets/before_after_slider.dart';

enum _PreviewViewMode {
  splitCompare,
  cleanedOnly,
  touchUpBrush,
}

class _CleanSnapshot {
  const _CleanSnapshot({
    required this.displayBytes,
    required this.maskBytes,
  });

  final Uint8List displayBytes;
  final Uint8List maskBytes;
}

class EditScreen extends StatefulWidget {
  const EditScreen({
    super.key,
    required this.page,
  });

  final ScanPage page;

  @override
  State<EditScreen> createState() => _EditScreenState();
}

class _EditScreenState extends State<EditScreen> {
  late ScanPage _page;
  bool _isBusy = false;
  String _busyLabel = '';

  _PreviewViewMode _viewMode = _PreviewViewMode.cleanedOnly;
  TouchUpMode _brushMode = TouchUpMode.eraseHandwriting;
  double _brushRadiusNorm = 0.025;
  List<Offset> _activeStrokePoints = [];
  final List<_CleanSnapshot> _undoStack = [];

  @override
  void initState() {
    super.initState();
    _page = widget.page;
    if (_page.handwritingRemoved && _page.preCleanBytes != null) {
      _viewMode = _PreviewViewMode.splitCompare;
    }
  }

  Future<void> _selectFilter(FilterPreset preset) async {
    if (_isBusy || preset == _page.activeFilter) return;
    setState(() {
      _isBusy = true;
      _busyLabel = 'Applying ${preset.label}...';
    });

    try {
      final filtered =
          await VisionService.applyFilter(_page.croppedBytes, preset);
      if (!mounted) return;

      _undoStack.clear();
      setState(() {
        _page = ScanPage(
          id: _page.id,
          originalBytes: _page.originalBytes,
          croppedBytes: _page.croppedBytes,
          displayBytes: filtered,
          preCleanBytes: null,
          handwritingMaskBytes: null,
          corners: _page.corners,
          activeFilter: preset,
          handwritingRemoved: false,
        );
        _viewMode = _PreviewViewMode.cleanedOnly;
      });
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  Future<void> _toggleRemoveHandwriting() async {
    if (_isBusy) return;

    if (_page.handwritingRemoved && _page.preCleanBytes != null) {
      // Revert to pre-cleaned image
      _undoStack.clear();
      setState(() {
        _page = ScanPage(
          id: _page.id,
          originalBytes: _page.originalBytes,
          croppedBytes: _page.croppedBytes,
          displayBytes: _page.preCleanBytes!,
          preCleanBytes: null,
          handwritingMaskBytes: null,
          corners: _page.corners,
          activeFilter: _page.activeFilter,
          handwritingRemoved: false,
        );
        _viewMode = _PreviewViewMode.cleanedOnly;
      });
      return;
    }

    setState(() {
      _isBusy = true;
      _busyLabel = 'Removing handwriting offline...';
    });

    try {
      final sourceForClean = _page.displayBytes;
      final result =
          await OfflineCleanerService.removeHandwriting(sourceForClean);
      if (!mounted) return;

      _undoStack.clear();
      setState(() {
        _page = _page.copyWith(
          preCleanBytes: sourceForClean,
          displayBytes: result.cleanedBytes,
          handwritingMaskBytes: result.maskBytes,
          handwritingRemoved: true,
        );
        _viewMode = _PreviewViewMode.splitCompare;
      });
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  Future<void> _commitTouchUpStroke(List<Offset> points) async {
    if (points.isEmpty || _isBusy) return;
    final originalForInpaint = _page.preCleanBytes ?? _page.displayBytes;

    // Save undo snapshot
    if (_page.handwritingMaskBytes != null) {
      _undoStack.add(_CleanSnapshot(
        displayBytes: _page.displayBytes,
        maskBytes: _page.handwritingMaskBytes!,
      ));
    }

    setState(() {
      _isBusy = true;
      _busyLabel = 'Updating touch-up...';
    });

    try {
      final result = await OfflineCleanerService.applyTouchUp(
        originalBytes: originalForInpaint,
        currentMaskBytes: _page.handwritingMaskBytes,
        stroke: TouchUpStroke(
          points: points,
          normalizedRadius: _brushRadiusNorm,
          mode: _brushMode,
        ),
      );

      if (!mounted) return;
      setState(() {
        _page = _page.copyWith(
          preCleanBytes: originalForInpaint,
          displayBytes: result.cleanedBytes,
          handwritingMaskBytes: result.maskBytes,
          handwritingRemoved: true,
        );
      });
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  void _undoTouchUp() {
    if (_undoStack.isEmpty || _isBusy) return;
    final prev = _undoStack.removeLast();
    setState(() {
      _page = _page.copyWith(
        displayBytes: prev.displayBytes,
        handwritingMaskBytes: prev.maskBytes,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final canCompare =
        _page.handwritingRemoved && _page.preCleanBytes != null;

    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: const Color(0xFF12161C),
        title: const Text('Enhance & Clean'),
        actions: [
          if (_viewMode == _PreviewViewMode.touchUpBrush &&
              _undoStack.isNotEmpty)
            IconButton(
              onPressed: _isBusy ? null : _undoTouchUp,
              icon: const Icon(Icons.undo_rounded),
              tooltip: 'Undo touch-up',
            ),
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: FilledButton(
              onPressed: _isBusy ? null : () => Navigator.of(context).pop(_page),
              style: FilledButton.styleFrom(
                backgroundColor: const Color(0xFF00E5FF),
                foregroundColor: Colors.black,
              ),
              child: const Text(
                'Save Page',
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
          ),
        ],
      ),
      body: Column(
        children: [
          // Top view mode bar when handwriting removal or brush mode is active
          if (canCompare || _viewMode == _PreviewViewMode.touchUpBrush)
            Container(
              color: const Color(0xFF161B22),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  if (canCompare)
                    ChoiceChip(
                      label: const Text('Split Compare'),
                      selected: _viewMode == _PreviewViewMode.splitCompare,
                      onSelected: (_) => setState(
                          () => _viewMode = _PreviewViewMode.splitCompare),
                    ),
                  if (canCompare) const SizedBox(width: 8),
                  ChoiceChip(
                    label: const Text('Result'),
                    selected: _viewMode == _PreviewViewMode.cleanedOnly,
                    onSelected: (_) => setState(
                        () => _viewMode = _PreviewViewMode.cleanedOnly),
                  ),
                  const SizedBox(width: 8),
                  ChoiceChip(
                    avatar: const Icon(Icons.brush_rounded, size: 16),
                    label: const Text('Touch-Up'),
                    selected: _viewMode == _PreviewViewMode.touchUpBrush,
                    onSelected: (_) => setState(
                        () => _viewMode = _PreviewViewMode.touchUpBrush),
                  ),
                ],
              ),
            ),

          // Main image preview area
          Expanded(
            child: Stack(
              fit: StackFit.expand,
              children: [
                if (_viewMode == _PreviewViewMode.splitCompare && canCompare)
                  BeforeAfterSlider(
                    beforeBytes: _page.preCleanBytes!,
                    afterBytes: _page.displayBytes,
                  )
                else if (_viewMode == _PreviewViewMode.touchUpBrush)
                  _buildBrushTouchUpCanvas()
                else
                  InteractiveViewer(
                    minScale: 1.0,
                    maxScale: 4.0,
                    child: Center(
                      child: Image.memory(
                        _page.displayBytes,
                        fit: BoxFit.contain,
                        gaplessPlayback: true,
                      ),
                    ),
                  ),

                if (_isBusy)
                  Container(
                    color: Colors.black54,
                    child: Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const CircularProgressIndicator(
                            color: Color(0xFF00E5FF),
                          ),
                          const SizedBox(height: 12),
                          Text(
                            _busyLabel,
                            style: const TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),

          // Brush Touch-Up controls when in Touch-Up mode
          if (_viewMode == _PreviewViewMode.touchUpBrush)
            _buildTouchUpControls(),

          // Bottom Filters & Offline Handwriting Removal bar
          SafeArea(
            top: false,
            child: Container(
              color: const Color(0xFF12161C),
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      for (final preset in FilterPreset.values) ...[
                        Expanded(
                          child: _FilterChipButton(
                            label: preset.label,
                            selected: _page.activeFilter == preset,
                            onTap: () => _selectFilter(preset),
                          ),
                        ),
                        if (preset != FilterPreset.values.last)
                          const SizedBox(width: 8),
                      ],
                    ],
                  ),
                  const SizedBox(height: 10),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      onPressed: _isBusy ? null : _toggleRemoveHandwriting,
                      style: FilledButton.styleFrom(
                        backgroundColor: _page.handwritingRemoved
                            ? const Color(0xFF00E676)
                            : const Color(0xFF232B36),
                        foregroundColor: _page.handwritingRemoved
                            ? Colors.black
                            : Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 13),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      icon: Icon(
                        _page.handwritingRemoved
                            ? Icons.check_circle_rounded
                            : Icons.cleaning_services_rounded,
                      ),
                      label: Text(
                        _page.handwritingRemoved
                            ? 'Handwriting Removed (Offline) — Tap to Revert'
                            : 'Remove Handwriting (100% Offline)',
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

  Widget _buildBrushTouchUpCanvas() {
    return Center(
      child: LayoutBuilder(
        builder: (context, constraints) {
          return GestureDetector(
            behavior: HitTestBehavior.opaque,
            onPanStart: (details) {
              if (_isBusy) return;
              final norm = Offset(
                (details.localPosition.dx / constraints.maxWidth)
                    .clamp(0.0, 1.0),
                (details.localPosition.dy / constraints.maxHeight)
                    .clamp(0.0, 1.0),
              );
              setState(() => _activeStrokePoints = [norm]);
            },
            onPanUpdate: (details) {
              if (_isBusy) return;
              final norm = Offset(
                (details.localPosition.dx / constraints.maxWidth)
                    .clamp(0.0, 1.0),
                (details.localPosition.dy / constraints.maxHeight)
                    .clamp(0.0, 1.0),
              );
              setState(() {
                _activeStrokePoints = [..._activeStrokePoints, norm];
              });
            },
            onPanEnd: (_) {
              final stroke = List<Offset>.from(_activeStrokePoints);
              setState(() => _activeStrokePoints = []);
              _commitTouchUpStroke(stroke);
            },
            child: Stack(
              fit: StackFit.expand,
              children: [
                Image.memory(
                  _page.displayBytes,
                  fit: BoxFit.contain,
                  gaplessPlayback: true,
                ),
                CustomPaint(
                  painter: _LiveBrushStrokePainter(
                    points: _activeStrokePoints,
                    normalizedRadius: _brushRadiusNorm,
                    color: _brushMode == TouchUpMode.eraseHandwriting
                        ? const Color(0xFFFF5252).withOpacity(0.55)
                        : const Color(0xFF00E676).withOpacity(0.55),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _buildTouchUpControls() {
    return Container(
      color: const Color(0xFF1A2029),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      child: Row(
        children: [
          SegmentedButton<TouchUpMode>(
            segments: const [
              ButtonSegment(
                value: TouchUpMode.eraseHandwriting,
                icon: Icon(Icons.auto_fix_off_rounded, size: 16),
                label: Text('Erase'),
              ),
              ButtonSegment(
                value: TouchUpMode.restoreOriginal,
                icon: Icon(Icons.restore_rounded, size: 16),
                label: Text('Restore'),
              ),
            ],
            selected: {_brushMode},
            onSelectionChanged: (set) {
              setState(() => _brushMode = set.first);
            },
          ),
          const SizedBox(width: 12),
          const Text('Size', style: TextStyle(fontSize: 12)),
          Expanded(
            child: Slider(
              value: _brushRadiusNorm,
              min: 0.01,
              max: 0.06,
              activeColor: const Color(0xFF00E5FF),
              onChanged: (v) => setState(() => _brushRadiusNorm = v),
            ),
          ),
        ],
      ),
    );
  }
}

class _FilterChipButton extends StatelessWidget {
  const _FilterChipButton({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 10),
        decoration: BoxDecoration(
          color: selected ? const Color(0xFF00E5FF) : const Color(0xFF1D242E),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: selected ? const Color(0xFF00E5FF) : Colors.white12,
          ),
        ),
        alignment: Alignment.center,
        child: Text(
          label,
          style: TextStyle(
            color: selected ? Colors.black : Colors.white,
            fontSize: 12,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
    );
  }
}

class _LiveBrushStrokePainter extends CustomPainter {
  const _LiveBrushStrokePainter({
    required this.points,
    required this.normalizedRadius,
    required this.color,
  });

  final List<Offset> points;
  final double normalizedRadius;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    if (points.isEmpty) return;
    final radiusPx = normalizedRadius * size.shortestSide;
    final paint = Paint()
      ..color = color
      ..strokeWidth = radiusPx * 2
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..style = PaintingStyle.stroke;

    if (points.length == 1) {
      canvas.drawCircle(
        Offset(points.first.dx * size.width, points.first.dy * size.height),
        radiusPx,
        Paint()..color = color,
      );
      return;
    }

    final path = Path()
      ..moveTo(points.first.dx * size.width, points.first.dy * size.height);
    for (int i = 1; i < points.length; i++) {
      path.lineTo(points[i].dx * size.width, points[i].dy * size.height);
    }
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(covariant _LiveBrushStrokePainter oldDelegate) {
    return oldDelegate.points != points ||
        oldDelegate.normalizedRadius != normalizedRadius ||
        oldDelegate.color != color;
  }
}
