import 'dart:async';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

import 'package:opencv_dart/opencv_dart.dart' as cv;

import '../models/scan_page.dart';

/// Raw camera frame payload sent to the background OpenCV Isolate.
class CameraFramePayload {
  CameraFramePayload({
    required this.yBytes,
    required this.uBytes,
    required this.vBytes,
    required this.yRowStride,
    required this.uvRowStride,
    required this.uvPixelStride,
    required this.width,
    required this.height,
    required this.isBgra,
    required this.sensorOrientation,
  });

  final Uint8List yBytes;
  final Uint8List? uBytes;
  final Uint8List? vBytes;
  final int yRowStride;
  final int uvRowStride;
  final int uvPixelStride;
  final int width;
  final int height;
  final bool isBgra;
  final int sensorOrientation;
}

/// Persistent background Isolate for 60fps live paper-edge detection.
class LiveEdgeDetectorIsolate {
  Isolate? _isolate;
  SendPort? _workerSendPort;
  ReceivePort? _responsePort;
  Completer<DetectedQuad?>? _pendingCompleter;
  bool _busy = false;

  bool get isReady => _workerSendPort != null;
  bool get isBusy => _busy;

  Future<void> start() async {
    if (_isolate != null) return;
    _responsePort = ReceivePort();
    final readyCompleter = Completer<SendPort>();

    _responsePort!.listen((message) {
      if (message is SendPort) {
        if (!readyCompleter.isCompleted) {
          readyCompleter.complete(message);
        }
        return;
      }
      _busy = false;
      final completer = _pendingCompleter;
      _pendingCompleter = null;
      if (completer != null && !completer.isCompleted) {
        if (message is List<double> && message.length == 9) {
          completer.complete(
            DetectedQuad(
              corners: [
                Offset(message[0], message[1]),
                Offset(message[2], message[3]),
                Offset(message[4], message[5]),
                Offset(message[6], message[7]),
              ],
              areaRatio: message[8],
            ),
          );
        } else {
          completer.complete(null);
        }
      }
    });

    _isolate = await Isolate.spawn(_workerEntry, _responsePort!.sendPort);
    _workerSendPort = await readyCompleter.future;
  }

  Future<DetectedQuad?> processFrame(CameraFramePayload payload) async {
    if (_workerSendPort == null || _busy) return null;
    _busy = true;
    final completer = Completer<DetectedQuad?>();
    _pendingCompleter = completer;
    _workerSendPort!.send(payload);
    return completer.future;
  }

  void dispose() {
    _workerSendPort?.send(null);
    _responsePort?.close();
    _isolate?.kill(priority: Isolate.immediate);
    _isolate = null;
    _workerSendPort = null;
    _responsePort = null;
    _busy = false;
  }

  static void _workerEntry(SendPort mainSendPort) {
    final workerPort = ReceivePort();
    mainSendPort.send(workerPort.sendPort);

    workerPort.listen((message) {
      if (message == null) {
        workerPort.close();
        return;
      }
      if (message is CameraFramePayload) {
        try {
          final result = _detectFromCameraFrame(message);
          mainSendPort.send(result);
        } catch (_) {
          mainSendPort.send(null);
        }
      }
    });
  }

  static List<double>? _detectFromCameraFrame(CameraFramePayload frame) {
    // Downsample directly to <= 420px on the longest side for fast real-time detection.
    final maxDim = math.max(frame.width, frame.height);
    final step = math.max(1, (maxDim / 420).floor());
    final outW = frame.width ~/ step;
    final outH = frame.height ~/ step;

    final bgrData = Uint8List(outW * outH * 3);

    if (frame.isBgra) {
      final src = frame.yBytes;
      int dstIdx = 0;
      for (int y = 0; y < outH; y++) {
        final sy = y * step;
        final rowOffset = sy * frame.yRowStride;
        for (int x = 0; x < outW; x++) {
          final sx = x * step;
          final p = rowOffset + sx * 4;
          bgrData[dstIdx++] = src[p]; // B
          bgrData[dstIdx++] = src[p + 1]; // G
          bgrData[dstIdx++] = src[p + 2]; // R
        }
      }
    } else {
      // YUV420 -> BGR conversion on downsampled grid
      final yPlane = frame.yBytes;
      final uPlane = frame.uBytes!;
      final vPlane = frame.vBytes!;
      int dstIdx = 0;
      for (int y = 0; y < outH; y++) {
        final sy = y * step;
        final yRow = sy * frame.yRowStride;
        final uvRow = (sy >> 1) * frame.uvRowStride;
        for (int x = 0; x < outW; x++) {
          final sx = x * step;
          final yVal = yPlane[yRow + sx];
          final uvIdx = uvRow + (sx >> 1) * frame.uvPixelStride;
          final uVal = uPlane[uvIdx] - 128;
          final vVal = vPlane[uvIdx] - 128;

          final r = (yVal + 1.370705 * vVal).round().clamp(0, 255);
          final g = (yVal - 0.337633 * uVal - 0.698001 * vVal).round().clamp(0, 255);
          final b = (yVal + 1.732446 * uVal).round().clamp(0, 255);

          bgrData[dstIdx++] = b;
          bgrData[dstIdx++] = g;
          bgrData[dstIdx++] = r;
        }
      }
    }

    cv.Mat mat = cv.Mat.fromList(
      outH,
      outW,
      cv.MatType.CV_8UC3,
      bgrData,
    );

    // Rotate if sensor orientation requires alignment with portrait UI
    if (frame.sensorOrientation == 90) {
      final rotated = cv.rotate(mat, cv.ROTATE_90_CLOCKWISE);
      mat.dispose();
      mat = rotated;
    } else if (frame.sensorOrientation == 270) {
      final rotated = cv.rotate(mat, cv.ROTATE_90_COUNTERCLOCKWISE);
      mat.dispose();
      mat = rotated;
    } else if (frame.sensorOrientation == 180) {
      final rotated = cv.rotate(mat, cv.ROTATE_180);
      mat.dispose();
      mat = rotated;
    }

    try {
      final quad = VisionService._detectQuadInMat(mat);
      if (quad == null) return null;
      return [
        quad.corners[0].dx,
        quad.corners[0].dy,
        quad.corners[1].dx,
        quad.corners[1].dy,
        quad.corners[2].dx,
        quad.corners[2].dy,
        quad.corners[3].dx,
        quad.corners[3].dy,
        quad.areaRatio,
      ];
    } finally {
      mat.dispose();
    }
  }
}

/// On-device OpenCV computer vision service (100% offline).
class VisionService {
  /// Default fallback corners (slightly inset rectangle) when auto-detection finds no page.
  static List<Offset> get defaultCorners => const [
        Offset(0.08, 0.08),
        Offset(0.92, 0.08),
        Offset(0.92, 0.92),
        Offset(0.08, 0.92),
      ];

  /// Detect paper corners from encoded image bytes (used after capture or gallery import).
  static Future<DetectedQuad> detectPaperCorners(
    Uint8List imageBytes, {
    int? expectedWidth,
    int? expectedHeight,
  }) {
    return Isolate.run(() {
      cv.Mat mat = cv.imdecode(imageBytes, cv.IMREAD_COLOR);
      if (expectedWidth != null &&
          expectedHeight != null &&
          ((mat.cols > mat.rows) != (expectedWidth > expectedHeight))) {
        final rotated = cv.rotate(mat, cv.ROTATE_90_CLOCKWISE);
        mat.dispose();
        mat = rotated;
      }
      try {
        // Resize down to max 720px for fast, clean contour detection
        final maxDim = math.max(mat.cols, mat.rows);
        cv.Mat working = mat;
        if (maxDim > 720) {
          final scale = 720.0 / maxDim;
          working = cv.resize(
            mat,
            ((mat.cols * scale).round(), (mat.rows * scale).round()),
          );
        }
        try {
          final quad = _detectQuadInMat(working);
          return quad ??
              DetectedQuad(
                corners: defaultCorners,
                areaRatio: 0.70,
              );
        } finally {
          if (!identical(working, mat)) working.dispose();
        }
      } finally {
        mat.dispose();
      }
    });
  }

  /// Core LAB-space paper & table edge detection.
  ///
  /// Separates white paper on a white/light table (via subtle L-channel shadows)
  /// as well as colored/pastel paper (via A/B chromatic edges), then bridges outer
  /// border gaps using MORPH_CLOSE while ignoring internal table gridlines.
  static DetectedQuad? _detectQuadInMat(cv.Mat bgr) {
    // Light median blur suppresses repeating fabric/bedsheet patterns while
    // keeping sharp outer paper corners intact.
    final denoised = cv.medianBlur(bgr, 5);
    final lab = cv.cvtColor(denoised, cv.COLOR_BGR2Lab);
    denoised.dispose();
    final channels = cv.split(lab);
    lab.dispose();

    final lChan = channels[0];
    final aChan = channels[1];
    final bChan = channels[2];

    // Sensitive edge detection on L (shadows on white-on-white) + A/B (colored/pastel paper)
    final lBlur = cv.gaussianBlur(lChan, (5, 5), 1.2);
    final aBlur = cv.gaussianBlur(aChan, (5, 5), 1.2);
    final bBlur = cv.gaussianBlur(bChan, (5, 5), 1.2);

    final lEdges = cv.canny(lBlur, 25, 80);
    final aEdges = cv.canny(aBlur, 22, 70);
    final bEdges = cv.canny(bBlur, 22, 70);

    final abEdges = cv.bitwiseOR(aEdges, bEdges);
    final combinedEdges = cv.bitwiseOR(lEdges, abEdges);

    // Lightly dilate then close to hug the true outer paper border without shrinking inward
    final dilateKernel = cv.getStructuringElement(cv.MORPH_RECT, (3, 3));
    final dilated = cv.dilate(combinedEdges, dilateKernel);
    final closeKernel = cv.getStructuringElement(cv.MORPH_RECT, (9, 9));
    final closedEdges = cv.morphologyEx(dilated, cv.MORPH_CLOSE, closeKernel);
    dilateKernel.dispose();
    dilated.dispose();

    // Clean up intermediate Mats
    lChan.dispose();
    aChan.dispose();
    bChan.dispose();
    lBlur.dispose();
    aBlur.dispose();
    bBlur.dispose();
    lEdges.dispose();
    aEdges.dispose();
    bEdges.dispose();
    abEdges.dispose();
    combinedEdges.dispose();
    closeKernel.dispose();

    final (contours, hierarchy) = cv.findContours(
      closedEdges,
      cv.RETR_LIST,
      cv.CHAIN_APPROX_SIMPLE,
    );
    closedEdges.dispose();
    hierarchy.dispose();

    final frameArea = (bgr.cols * bgr.rows).toDouble();
    final minArea = frameArea * 0.12;
    final maxArea = frameArea * 0.96;

    List<Offset>? bestCorners;
    double bestArea = 0;

    for (int i = 0; i < contours.length; i++) {
      final contour = contours[i];
      final area = cv.contourArea(contour);
      if (area < minArea || area > maxArea || area <= bestArea) continue;

      final minRect = cv.minAreaRect(contour);
      final rectArea = minRect.size.width * minRect.size.height;
      if (rectArea <= 0 || (area / rectArea) < 0.68) continue;

      // Use convexHull so small border dents or internal graphics touching
      // the book edge don't break 4-corner detection up close.
      final hullMat = cv.convexHull(contour);
      final hullPts = <cv.Point>[];
      for (int r = 0; r < hullMat.rows; r++) {
        hullPts.add(cv.Point(hullMat.at<int>(r, 0), hullMat.at<int>(r, 1)));
      }
      hullMat.dispose();
      final hullVec = cv.VecPoint.fromList(hullPts);

      final peri = cv.arcLength(hullVec, true);
      bool matched = false;
      for (final factor in [0.012, 0.02, 0.03, 0.045]) {
        final approx = cv.approxPolyDP(hullVec, factor * peri, true);
        if (approx.length == 4 && cv.isContourConvex(approx)) {
          final pts = <Offset>[];
          for (int k = 0; k < 4; k++) {
            final pt = approx[k];
            pts.add(Offset(
              (pt.x / bgr.cols).clamp(0.0, 1.0),
              (pt.y / bgr.rows).clamp(0.0, 1.0),
            ));
          }
          approx.dispose();
          bestArea = area;
          bestCorners = _orderCorners(pts);
          matched = true;
          break;
        }
        approx.dispose();
      }

      // Fallback for up-close rectangular books whose hull has 5-6 slight vertices
      if (!matched && (area / rectArea) >= 0.78) {
        final box = cv.boxPoints(minRect);
        final pts = <Offset>[];
        for (int k = 0; k < box.length; k++) {
          pts.add(Offset(
            (box[k].x / bgr.cols).clamp(0.0, 1.0),
            (box[k].y / bgr.rows).clamp(0.0, 1.0),
          ));
        }
        box.dispose();
        if (pts.length == 4) {
          bestArea = area;
          bestCorners = _orderCorners(pts);
        }
      }

      hullVec.dispose();
    }

    contours.dispose();

    if (bestCorners == null) return null;
    return DetectedQuad(
      corners: bestCorners,
      areaRatio: bestArea / frameArea,
    );
  }

  /// Order 4 points consistently: [topLeft, topRight, bottomRight, bottomLeft].
  static List<Offset> _orderCorners(List<Offset> pts) {
    final sortedBySum = List<Offset>.from(pts)
      ..sort((a, b) => (a.dx + a.dy).compareTo(b.dx + b.dy));
    final topLeft = sortedBySum.first;
    final bottomRight = sortedBySum.last;

    final remaining = pts.where((p) => p != topLeft && p != bottomRight).toList();
    if (remaining.length < 2) return pts;
    remaining.sort((a, b) => (a.dy - a.dx).compareTo(b.dy - b.dx));
    final topRight = remaining.first;
    final bottomLeft = remaining.last;

    return [topLeft, topRight, bottomRight, bottomLeft];
  }

  /// Flatten the document using cv.getPerspectiveTransform + cv.warpPerspective.
  static Future<Uint8List> warpDocument(
    Uint8List imageBytes,
    List<Offset> normalizedCorners, {
    int? expectedWidth,
    int? expectedHeight,
    PageSizePreset pageSize = PageSizePreset.auto,
  }) {
    return Isolate.run(() {
      cv.Mat src = cv.imdecode(imageBytes, cv.IMREAD_COLOR);
      if (expectedWidth != null &&
          expectedHeight != null &&
          ((src.cols > src.rows) != (expectedWidth > expectedHeight))) {
        final rotated = cv.rotate(src, cv.ROTATE_90_CLOCKWISE);
        src.dispose();
        src = rotated;
      }
      try {
        final w = src.cols.toDouble();
        final h = src.rows.toDouble();
        final ordered = _orderCorners(normalizedCorners);

        final tl = Offset(ordered[0].dx * w, ordered[0].dy * h);
        final tr = Offset(ordered[1].dx * w, ordered[1].dy * h);
        final br = Offset(ordered[2].dx * w, ordered[2].dy * h);
        final bl = Offset(ordered[3].dx * w, ordered[3].dy * h);

        final topWidth = (tr - tl).distance;
        final bottomWidth = (br - bl).distance;
        final leftHeight = (bl - tl).distance;
        final rightHeight = (br - tr).distance;

        int targetW = math.max(topWidth, bottomWidth).round().clamp(64, 4000);
        int targetH = math.max(leftHeight, rightHeight).round().clamp(64, 4000);

        final fixedRatio = pageSize.portraitAspectRatio;
        if (fixedRatio != null) {
          if (targetW >= targetH) {
            targetH = (targetW / fixedRatio).round().clamp(64, 4000);
          } else {
            targetH = (targetW * fixedRatio).round().clamp(64, 4000);
          }
        }

        final srcPts = cv.VecPoint.fromList([
          cv.Point(tl.dx.round(), tl.dy.round()),
          cv.Point(tr.dx.round(), tr.dy.round()),
          cv.Point(br.dx.round(), br.dy.round()),
          cv.Point(bl.dx.round(), bl.dy.round()),
        ]);
        final dstPts = cv.VecPoint.fromList([
          cv.Point(0, 0),
          cv.Point(targetW - 1, 0),
          cv.Point(targetW - 1, targetH - 1),
          cv.Point(0, targetH - 1),
        ]);

        final matrix = cv.getPerspectiveTransform(srcPts, dstPts);
        final warped = cv.warpPerspective(
          src,
          matrix,
          (targetW, targetH),
          flags: cv.INTER_LANCZOS4,
        );

        srcPts.dispose();
        dstPts.dispose();
        matrix.dispose();

        try {
          final (_, encoded) = cv.imencode('.png', warped);
          return encoded;
        } finally {
          warped.dispose();
        }
      } finally {
        src.dispose();
      }
    });
  }

  /// Apply color-safe enhancement filters on-device using OpenCV.
  static Future<Uint8List> applyFilter(
    Uint8List croppedBytes,
    FilterPreset preset,
  ) {
    if (preset == FilterPreset.original) {
      return Future.value(croppedBytes);
    }

    return Isolate.run(() {
      final src = cv.imdecode(croppedBytes, cv.IMREAD_COLOR);
      try {
        late cv.Mat result;
        if (preset == FilterPreset.smartColor) {
          result = _applySmartColorPaperSafe(src);
        } else {
          result = _applyCrispBWWithLinePreservation(src);
        }
        try {
          final (_, encoded) = cv.imencode('.png', result);
          return encoded;
        } finally {
          result.dispose();
        }
      } finally {
        src.dispose();
      }
    });
  }

  /// Illumination normalization using morphological dilation on L (lifts shadows
  /// to crisp white paper) + mild A/B chroma boost so colors stay rich and vibrant.
  static cv.Mat _applySmartColorPaperSafe(cv.Mat bgr) {
    final lab = cv.cvtColor(bgr, cv.COLOR_BGR2Lab);
    final channels = cv.split(lab);
    lab.dispose();

    final l = channels[0];
    final a = channels[1];
    final b = channels[2];

    // Estimate local paper/illumination ceiling via dilation + blur so shadows
    // are lifted without washing out colored regions to white.
    final minDim = math.min(bgr.cols, bgr.rows);
    int kSize = (minDim / 18).round();
    if (kSize.isEven) kSize += 1;
    kSize = kSize.clamp(15, 65);

    final dilKernel = cv.getStructuringElement(cv.MORPH_ELLIPSE, (kSize, kSize));
    final dilatedL = cv.dilate(l, dilKernel);
    final bgSurface = cv.gaussianBlur(dilatedL, (kSize, kSize), 0);

    // Divide L by the local highlight ceiling, then blend 65/35 with original L
    // to keep midtones/colors rich while brightening shadowed paper.
    final divL = cv.divide(l, bgSurface, scale: 245.0);
    final balancedL = cv.addWeighted(divL, 0.65, l, 0.35, 0.0);

    // Gently boost A and B chroma around neutral 128 so colors don't look pale
    final aFloat = a.convertTo(cv.MatType.CV_32FC1);
    final bFloat = b.convertTo(cv.MatType.CV_32FC1);
    final aBoost = cv.addWeighted(aFloat, 1.18, aFloat, 0.0, -128.0 * 0.18);
    final bBoost = cv.addWeighted(bFloat, 1.18, bFloat, 0.0, -128.0 * 0.18);
    final aOut = aBoost.convertTo(cv.MatType.CV_8UC1);
    final bOut = bBoost.convertTo(cv.MatType.CV_8UC1);

    final merged = cv.merge(cv.VecMat.fromList([balancedL, aOut, bOut]));
    final out = cv.cvtColor(merged, cv.COLOR_Lab2BGR);

    l.dispose();
    a.dispose();
    b.dispose();
    dilKernel.dispose();
    dilatedL.dispose();
    bgSurface.dispose();
    divL.dispose();
    balancedL.dispose();
    aFloat.dispose();
    bFloat.dispose();
    aBoost.dispose();
    bBoost.dispose();
    aOut.dispose();
    bOut.dispose();
    merged.dispose();

    return out;
  }

  /// Adaptive thresholding tuned with morphological horizontal/vertical line
  /// preservation so thin table borders remain unbroken.
  static cv.Mat _applyCrispBWWithLinePreservation(cv.Mat bgr) {
    final gray = cv.cvtColor(bgr, cv.COLOR_BGR2GRAY);

    // Illumination normalization before thresholding
    final minDim = math.min(bgr.cols, bgr.rows);
    int kSize = (minDim / 12).round();
    if (kSize.isEven) kSize += 1;
    kSize = kSize.clamp(15, 81);
    final bg = cv.gaussianBlur(gray, (kSize, kSize), 0);
    final normGray = cv.divide(gray, bg, scale: 255.0);

    // Primary adaptive threshold
    final bw = cv.adaptiveThreshold(
      normGray,
      255,
      cv.ADAPTIVE_THRESH_GAUSSIAN_C,
      cv.THRESH_BINARY,
      25,
      11,
    );

    // Extract thin horizontal & vertical table gridlines from inverted normGray
    final inv = cv.bitwiseNOT(normGray);
    final edgeLines = cv.adaptiveThreshold(
      normGray,
      255,
      cv.ADAPTIVE_THRESH_MEAN_C,
      cv.THRESH_BINARY_INV,
      15,
      5,
    );

    final hLen = math.max(25, bgr.cols ~/ 30);
    final vLen = math.max(25, bgr.rows ~/ 30);
    final hKernel = cv.getStructuringElement(cv.MORPH_RECT, (hLen, 1));
    final vKernel = cv.getStructuringElement(cv.MORPH_RECT, (1, vLen));

    final hLines = cv.morphologyEx(edgeLines, cv.MORPH_OPEN, hKernel);
    final vLines = cv.morphologyEx(edgeLines, cv.MORPH_OPEN, vKernel);
    final allLines = cv.bitwiseOR(hLines, vLines);

    // Force detected table lines to black (0) on the white background B&W output
    final notLines = cv.bitwiseNOT(allLines);
    final preserved = cv.bitwiseAND(bw, notLines);
    // Subtle anti-aliasing pass removes jagged binary stair-stepping on text edges
    final antiAliased = cv.gaussianBlur(preserved, (3, 3), 0.55);
    final outBgr = cv.cvtColor(antiAliased, cv.COLOR_GRAY2BGR);

    gray.dispose();
    bg.dispose();
    normGray.dispose();
    bw.dispose();
    inv.dispose();
    edgeLines.dispose();
    hKernel.dispose();
    vKernel.dispose();
    hLines.dispose();
    vLines.dispose();
    allLines.dispose();
    notLines.dispose();
    preserved.dispose();
    antiAliased.dispose();

    return outBgr;
  }
}
