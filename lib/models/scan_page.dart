import 'dart:typed_data';
import 'dart:ui';

enum FilterPreset {
  original('Original'),
  smartColor('Smart Color'),
  crispBW('Crisp B&W');

  const FilterPreset(this.label);
  final String label;
}

enum PageSizePreset {
  auto('Auto', null),
  a4('A4', 297.0 / 210.0),
  a3('A3', 420.0 / 297.0),
  letter('US Letter', 11.0 / 8.5),
  legal('US Legal', 14.0 / 8.5);

  const PageSizePreset(this.label, this.portraitAspectRatio);
  final String label;

  /// Height / Width in portrait orientation. Null means keep natural aspect ratio.
  final double? portraitAspectRatio;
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
    this.pageSize = PageSizePreset.auto,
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
  final PageSizePreset pageSize;
  final bool handwritingRemoved;

  ScanPage copyWith({
    Uint8List? croppedBytes,
    Uint8List? displayBytes,
    Uint8List? preCleanBytes,
    Uint8List? handwritingMaskBytes,
    List<Offset>? corners,
    FilterPreset? activeFilter,
    PageSizePreset? pageSize,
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
      pageSize: pageSize ?? this.pageSize,
      handwritingRemoved: handwritingRemoved ?? this.handwritingRemoved,
    );
  }
}
