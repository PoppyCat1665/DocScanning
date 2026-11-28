import 'dart:typed_data';
import 'dart:ui';

enum FilterPreset {
  original('Original'),
  smartColor('Smart Color'),
  crispBW('Crisp B&W');

  const FilterPreset(this.label);
  final String label;
}

class DetectedQuad {
  const DetectedQuad({
    required this.corners,
    required this.areaRatio,
  });

  /// Normalized [0..1] corners ordered: topLeft, topRight, bottomRight, bottomLeft.
  final List<Offset> corners;
  final double areaRatio;
}

class ScanPage {
  ScanPage({
    required this.id,
    required this.originalBytes,
    required this.croppedBytes,
    required this.displayBytes,
    required this.corners,
    this.preCleanBytes,
    this.handwritingMaskBytes,
    this.activeFilter = FilterPreset.smartColor,
    this.handwritingRemoved = false,
  });

  final String id;
  final Uint8List originalBytes;
  final Uint8List croppedBytes;
  final Uint8List displayBytes;

  /// Filtered image before handwriting removal (used for Before/After slider & Restore brush).
  final Uint8List? preCleanBytes;

  /// Single-channel grayscale PNG mask (255 = handwriting to inpaint, 0 = keep original).
  final Uint8List? handwritingMaskBytes;

  /// Normalized [0..1] corners on [originalBytes].
  final List<Offset> corners;
  final FilterPreset activeFilter;
  final bool handwritingRemoved;

  ScanPage copyWith({
    Uint8List? croppedBytes,
    Uint8List? displayBytes,
    Uint8List? preCleanBytes,
    Uint8List? handwritingMaskBytes,
    List<Offset>? corners,
    FilterPreset? activeFilter,
    bool? handwritingRemoved,
  }) {
    return ScanPage(
      id: id,
      originalBytes: originalBytes,
      croppedBytes: croppedBytes ?? this.croppedBytes,
      displayBytes: displayBytes ?? this.displayBytes,
      preCleanBytes: preCleanBytes ?? this.preCleanBytes,
      handwritingMaskBytes: handwritingMaskBytes ?? this.handwritingMaskBytes,
      corners: corners ?? this.corners,
      activeFilter: activeFilter ?? this.activeFilter,
      handwritingRemoved: handwritingRemoved ?? this.handwritingRemoved,
    );
  }
}
