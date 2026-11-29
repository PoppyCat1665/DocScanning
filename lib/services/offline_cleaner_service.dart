import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

import 'package:opencv_dart/opencv_dart.dart' as cv;

enum TouchUpMode {
  eraseHandwriting('Erase Mark'),
  restoreOriginal('Restore Original');

  const TouchUpMode(this.label);
  final String label;
}

class TouchUpStroke {
  const TouchUpStroke({
    required this.points,
    required this.normalizedRadius,
    required this.mode,
  });

  /// Normalized [0..1] points along the stroke.
  final List<Offset> points;
  final double normalizedRadius;
  final TouchUpMode mode;
}

class CleanResult {
  const CleanResult({
    required this.cleanedBytes,
    required this.maskBytes,
  });

  final Uint8List cleanedBytes;
  final Uint8List maskBytes;
}

/// 100% Offline Two-Stage Handwriting Removal Engine (No API Key / No Cloud).
class OfflineCleanerService {
  /// Runs Stage 1 (Table & Printed Text Protection) + Stage 2 (Background-Aware Inpainting)
  /// completely on-device inside a background Isolate.
  static Future<CleanResult> removeHandwriting(Uint8List imageBytes) {
    return Isolate.run(() {
      final src = cv.imdecode(imageBytes, cv.IMREAD_COLOR);
      try {
        final finalMask = _buildHandwritingMask(src);
        try {
          final cleaned = cv.inpaint(
            src,
            finalMask,
            5.0,
            cv.INPAINT_TELEA,
          );
          try {
            final (_, cleanedPng) = cv.imencode('.png', cleaned);
            final (_, maskPng) = cv.imencode('.png', finalMask);
            return CleanResult(
              cleanedBytes: cleanedPng,
              maskBytes: maskPng,
            );
          } finally {
            cleaned.dispose();
          }
        } finally {
          finalMask.dispose();
        }
      } finally {
        src.dispose();
      }
    });
  }

  /// Applies a manual Brush (Erase Mark) or Eraser (Restore Original) touch-up
  /// stroke to the handwriting mask and re-inpaints locally.
  static Future<CleanResult> applyTouchUp({
    required Uint8List originalBytes,
    required Uint8List? currentMaskBytes,
    required TouchUpStroke stroke,
  }) {
    return Isolate.run(() {
      final src = cv.imdecode(originalBytes, cv.IMREAD_COLOR);
      try {
        final cv.Mat mask = currentMaskBytes != null
            ? cv.imdecode(currentMaskBytes, cv.IMREAD_GRAYSCALE)
            : cv.Mat.zeros(src.rows, src.cols, cv.MatType.CV_8UC1);

        try {
          final radiusPx = math.max(
            3,
            (stroke.normalizedRadius * math.min(src.cols, src.rows)).round(),
          );
          final paintValue =
              stroke.mode == TouchUpMode.eraseHandwriting ? 255 : 0;
          final color = cv.Scalar.all(paintValue.toDouble());

          if (stroke.points.length == 1) {
            final pt = _toCvPoint(stroke.points.first, src.cols, src.rows);
            cv.circle(mask, pt, radiusPx, color, thickness: -1);
          } else {
            for (int i = 0; i < stroke.points.length - 1; i++) {
              final p1 = _toCvPoint(stroke.points[i], src.cols, src.rows);
              final p2 = _toCvPoint(stroke.points[i + 1], src.cols, src.rows);
              cv.line(mask, p1, p2, color, thickness: radiusPx * 2);
            }
          }

          final cleaned = cv.inpaint(src, mask, 3.0, cv.INPAINT_TELEA);
          try {
            final (_, cleanedPng) = cv.imencode('.png', cleaned);
            final (_, maskPng) = cv.imencode('.png', mask);
            return CleanResult(
              cleanedBytes: cleanedPng,
              maskBytes: maskPng,
            );
          } finally {
            cleaned.dispose();
          }
        } finally {
          mask.dispose();
        }
      } finally {
        src.dispose();
      }
    });
  }

  static cv.Point _toCvPoint(Offset norm, int width, int height) {
    return cv.Point(
      (norm.dx * width).round().clamp(0, width - 1),
      (norm.dy * height).round().clamp(0, height - 1),
    );
  }

  static cv.Mat _buildHandwritingMask(cv.Mat bgr) {
    final w = bgr.cols;
    final h = bgr.rows;

    final gray = cv.cvtColor(bgr, cv.COLOR_BGR2GRAY);
    final lab = cv.cvtColor(bgr, cv.COLOR_BGR2Lab);
    final labChannels = cv.split(lab);
    final lChannel = labChannels[0];
    lab.dispose();

    // Adaptive foreground mask (dark ink, pencil, and table lines)
    final fgBinary = cv.adaptiveThreshold(
      gray,
      255,
      cv.ADAPTIVE_THRESH_GAUSSIAN_C,
      cv.THRESH_BINARY_INV,
      25,
      10,
    );

    // -----------------------------------------------------------------------
    // STAGE 1A: Table Gridline Protection (Horizontal & Vertical Morph Kernels)
    // -----------------------------------------------------------------------
    final hLen = math.max(25, w ~/ 25);
    final vLen = math.max(25, h ~/ 25);
    final hKernel = cv.getStructuringElement(cv.MORPH_RECT, (hLen, 1));
    final vKernel = cv.getStructuringElement(cv.MORPH_RECT, (1, vLen));

    final hLines = cv.morphologyEx(fgBinary, cv.MORPH_OPEN, hKernel);
    final vLines = cv.morphologyEx(fgBinary, cv.MORPH_OPEN, vKernel);
    final rawTableLines = cv.bitwiseOR(hLines, vLines);

    // Dilate table lines slightly to lock border anti-aliasing
    final lockKernel = cv.getStructuringElement(cv.MORPH_RECT, (3, 3));
    final protectedTableMask = cv.dilate(rawTableLines, lockKernel);

    hKernel.dispose();
    vKernel.dispose();
    hLines.dispose();
    vLines.dispose();
    rawTableLines.dispose();

    // -----------------------------------------------------------------------
    // STAGE 1B: HSV Color Isolation (Thin Pen Strokes Only) + Graphite Pencil
    // -----------------------------------------------------------------------
    final hsv = cv.cvtColor(bgr, cv.COLOR_BGR2HSV);
    // Colored pen ink: noticeable saturation (S >= 35) AND must be a thin foreground stroke
    // (intersected with fgBinary so solid colored banners/illustrations are never erased!)
    final lowSatLower = cv.Mat.fromList(1, 3, cv.MatType.CV_8UC1, [0, 35, 25]);
    final lowSatUpper = cv.Mat.fromList(1, 3, cv.MatType.CV_8UC1, [180, 255, 240]);
    final rawColored = cv.inRange(hsv, lowSatLower, lowSatUpper);
    final coloredInkMask = cv.bitwiseAND(rawColored, fgBinary);
    hsv.dispose();
    lowSatLower.dispose();
    lowSatUpper.dispose();
    rawColored.dispose();

    // Light/medium gray graphite pencil: foreground pixels with mid-range L
    final pencilLower = cv.Mat.fromList(1, 1, cv.MatType.CV_8UC1, [75]);
    final pencilUpper = cv.Mat.fromList(1, 1, cv.MatType.CV_8UC1, [205]);
    final midGray = cv.inRange(lChannel, pencilLower, pencilUpper);
    final graphiteMask = cv.bitwiseAND(fgBinary, midGray);
    pencilLower.dispose();
    pencilUpper.dispose();
    midGray.dispose();

    // Combine color pen + graphite candidates
    final colorAndGraphite = cv.bitwiseOR(coloredInkMask, graphiteMask);
    coloredInkMask.dispose();
    graphiteMask.dispose();

    // -----------------------------------------------------------------------
    // STAGE 1C: Protect Printed Text & Graphic Designs vs. Thin Handwriting
    // -----------------------------------------------------------------------
    final notTable = cv.bitwiseNOT(protectedTableMask);
    final fgNoTable = cv.bitwiseAND(fgBinary, notTable);

    // Distance transform estimates local half-stroke width for each foreground pixel
    final (distTransform, distLabels) = cv.distanceTransform(
      fgNoTable,
      cv.DIST_L2,
      cv.DIST_MASK_3,
      cv.DIST_LABEL_CCOMP,
    );
    distLabels.dispose();

    final labels = cv.Mat.empty();
    final stats = cv.Mat.empty();
    final centroids = cv.Mat.empty();
    final numLabels = cv.connectedComponentsWithStats(
      fgNoTable,
      labels,
      stats,
      centroids,
      8,
      cv.MatType.CV_32S,
      cv.CCL_DEFAULT,
    );

    // Protect printed text & large graphics/illustrations; only target thin handwriting
    final protectedPrintedMask = cv.Mat.zeros(h, w, cv.MatType.CV_8UC1);
    final handwritingCompMask = cv.Mat.zeros(h, w, cv.MatType.CV_8UC1);
    final maxStrokeHalfWidth = math.max(5.5, math.min(w, h) * 0.008);

    for (int label = 1; label < numLabels; label++) {
      final compX = stats.at<int>(label, cv.CC_STAT_LEFT);
      final compY = stats.at<int>(label, cv.CC_STAT_TOP);
      final compW = stats.at<int>(label, cv.CC_STAT_WIDTH);
      final compH = stats.at<int>(label, cv.CC_STAT_HEIGHT);
      final area = stats.at<int>(label, cv.CC_STAT_AREA);

      if (area < 6) continue;

      final aspect = compW / math.max(1, compH);
      final bboxArea = math.max(1, compW * compH);
      final fillRatio = area / bboxArea;

      final swStats = _measureStrokeWidthStats(
        labels,
        distTransform,
        label,
        compX,
        compY,
        compW,
        compH,
      );

      // Protect large illustrations/logos/banners & thick printed headings
      final isLargeGraphicOrTitle =
          (compW > w ~/ 10 && compH > h ~/ 10) ||
          swStats.mean > maxStrokeHalfWidth ||
          (area > bboxArea * 0.62 && compH > 20);

      // Protect uniform printed glyphs
      final isUniformPrintedGlyph = compH >= 8 &&
          compH <= math.max(44, h ~/ 30) &&
          compW <= math.max(50, w ~/ 24) &&
          aspect >= 0.18 &&
          aspect <= 2.6 &&
          fillRatio >= 0.20 &&
          swStats.cvRatio < 0.38;

      if (isLargeGraphicOrTitle || isUniformPrintedGlyph) {
        cv.rectangle(
          protectedPrintedMask,
          cv.Rect(compX, compY, compW, compH),
          cv.Scalar.all(255),
          thickness: -1,
        );
      } else {
        cv.rectangle(
          handwritingCompMask,
          cv.Rect(compX, compY, compW, compH),
          cv.Scalar.all(255),
          thickness: -1,
        );
      }
    }

    labels.dispose();
    stats.dispose();
    centroids.dispose();
    distTransform.dispose();

    // Restrict masks to actual foreground pixels (never protect empty background)
    final protectedPrintedFg = cv.bitwiseAND(protectedPrintedMask, fgNoTable);
    protectedPrintedMask.dispose();
    final handwritingCompFg = cv.bitwiseAND(handwritingCompMask, fgNoTable);
    handwritingCompMask.dispose();

    // Candidate handwriting = (HSV colored pen | graphite pencil | variable/cursive components)
    final candidateHandwriting = cv.bitwiseOR(colorAndGraphite, handwritingCompFg);
    colorAndGraphite.dispose();
    handwritingCompFg.dispose();

    // -----------------------------------------------------------------------
    // STAGE 2: Subtract Protected Table + Printed Text Mask & Dilate for Inpaint
    // -----------------------------------------------------------------------
    final protectedAll = cv.bitwiseOR(protectedTableMask, protectedPrintedFg);
    protectedPrintedFg.dispose();
    final unprotected = cv.bitwiseNOT(protectedAll);
    final rawHandwriting = cv.bitwiseAND(candidateHandwriting, unprotected);

    // Dilate (5x5) to cover anti-aliased pen/pencil halos completely
    final haloKernel = cv.getStructuringElement(cv.MORPH_ELLIPSE, (5, 5));
    final finalHandwritingMask = cv.dilate(rawHandwriting, haloKernel);

    // Dispose all remaining intermediate Mats
    gray.dispose();
    for (final c in labChannels) {
      c.dispose();
    }
    fgBinary.dispose();
    lockKernel.dispose();
    protectedTableMask.dispose();
    notTable.dispose();
    fgNoTable.dispose();
    candidateHandwriting.dispose();
    protectedAll.dispose();
    unprotected.dispose();
    rawHandwriting.dispose();
    haloKernel.dispose();

    return finalHandwritingMask;
  }

  static _StrokeStats _measureStrokeWidthStats(
    cv.Mat labels,
    cv.Mat distTransform,
    int targetLabel,
    int x0,
    int y0,
    int width,
    int height,
  ) {
    // Stride sampling for fast O(1)-bounded check on large components
    final stepX = math.max(1, width ~/ 24);
    final stepY = math.max(1, height ~/ 24);

    double sum = 0;
    double sumSq = 0;
    int count = 0;

    for (int y = y0; y < y0 + height; y += stepY) {
      for (int x = x0; x < x0 + width; x += stepX) {
        if (labels.at<int>(y, x) == targetLabel) {
          final d = distTransform.at<double>(y, x);
          if (d > 0) {
            sum += d;
            sumSq += d * d;
            count++;
          }
        }
      }
    }

    if (count < 4) return const _StrokeStats(mean: 1.0, cvRatio: 0.3);
    final mean = sum / count;
    final variance = math.max(0.0, (sumSq / count) - (mean * mean));
    final stdDev = math.sqrt(variance);
    return _StrokeStats(
      mean: mean,
      cvRatio: mean > 0.001 ? stdDev / mean : 0.0,
    );
  }
}

class _StrokeStats {
  const _StrokeStats({required this.mean, required this.cvRatio});
  final double mean;
  final double cvRatio;
}
