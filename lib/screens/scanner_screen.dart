import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../models/scan_page.dart';
import '../services/pdf_export_service.dart';
import '../services/vision_service.dart';
import '../widgets/document_overlay_painter.dart';
import '../widgets/page_tray.dart';
import 'crop_screen.dart';
import 'edit_screen.dart';

class ScannerScreen extends StatefulWidget {
  const ScannerScreen({
    super.key,
    this.initialBatchMode = false,
  });

  final bool initialBatchMode;

  @override
  State<ScannerScreen> createState() => _ScannerScreenState();
}

class _ScannerScreenState extends State<ScannerScreen>
    with WidgetsBindingObserver {
  CameraController? _controller;
  final LiveEdgeDetectorIsolate _edgeIsolate = LiveEdgeDetectorIsolate();
  final ImagePicker _picker = ImagePicker();

  bool _isInitializing = true;
  bool _isReleasingCamera = false;
  String? _cameraError;
  bool _isCapturing = false;
  bool _showShutterFlash = false;
  bool _isExporting = false;
  bool _autoCaptureEnabled = true;
  late bool _isBatchMode;
  FlashMode _flashMode = FlashMode.off;

  DetectedQuad? _liveQuad;
  List<Offset>? _prevStableCorners;
  double _stabilityProgress = 0.0;
  DateTime _lastFrameTime = DateTime.fromMillisecondsSinceEpoch(0);

  Offset? _focusPointNorm;
  Timer? _focusHideTimer;

  final List<ScanPage> _pages = [];

  @override
  void initState() {
    super.initState();
    _isBatchMode = widget.initialBatchMode;
    WidgetsBinding.instance.addObserver(this);
    _initScanner();
  }

  Future<void> _initScanner() async {
    if (_isReleasingCamera) return;
    if (mounted) {
      setState(() {
        _isInitializing = true;
        _cameraError = null;
      });
    }

    try {
      await _edgeIsolate.start();
      final cameras = await availableCameras();
      if (cameras.isEmpty) {
        if (mounted) {
          setState(() {
            _cameraError = 'No camera available on this device.';
            _isInitializing = false;
          });
        }
        return;
      }

      final rear = cameras.firstWhere(
        (c) => c.lensDirection == CameraLensDirection.back,
        orElse: () => cameras.first,
      );

      final controller = CameraController(
        rear,
        ResolutionPreset.veryHigh,
        enableAudio: false,
        imageFormatGroup: Platform.isIOS
            ? ImageFormatGroup.bgra8888
            : ImageFormatGroup.yuv420,
      );

      await controller.initialize();
      await controller.setFlashMode(_flashMode);
      await controller.startImageStream(_onCameraFrame);

      if (!mounted) {
        await controller.dispose();
        return;
      }
      setState(() {
        _controller = controller;
        _isInitializing = false;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _cameraError = 'Camera initialization failed: $e';
          _isInitializing = false;
        });
      }
    }
  }

  Future<void> _releaseCamera() async {
    final controller = _controller;
    if (controller == null || _isReleasingCamera) return;
    _isReleasingCamera = true;
    _controller = null;
    try {
      if (controller.value.isStreamingImages) {
        await controller.stopImageStream().catchError((_) {});
      }
      await controller.dispose().catchError((_) {});
    } finally {
      _isReleasingCamera = false;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      _releaseCamera();
    } else if (state == AppLifecycleState.resumed) {
      if (_controller == null || !_controller!.value.isInitialized) {
        _initScanner();
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _focusHideTimer?.cancel();
    _releaseCamera();
    _edgeIsolate.dispose();
    super.dispose();
  }

  void _onCameraFrame(CameraImage image) {
    if (_isCapturing || _edgeIsolate.isBusy || !_edgeIsolate.isReady) return;

    final now = DateTime.now();
    if (now.difference(_lastFrameTime).inMilliseconds < 95) return;
    _lastFrameTime = now;

    final isBgra = image.format.group == ImageFormatGroup.bgra8888;
    final sensorOrientation = _controller?.description.sensorOrientation ?? 90;

    final payload = CameraFramePayload(
      yBytes: Uint8List.fromList(image.planes[0].bytes),
      uBytes: isBgra ? null : Uint8List.fromList(image.planes[1].bytes),
      vBytes: isBgra ? null : Uint8List.fromList(image.planes[2].bytes),
      yRowStride: image.planes[0].bytesPerRow,
      uvRowStride: isBgra ? 0 : image.planes[1].bytesPerRow,
      uvPixelStride: isBgra ? 0 : (image.planes[1].bytesPerPixel ?? 1),
      width: image.width,
      height: image.height,
      isBgra: isBgra,
      sensorOrientation: sensorOrientation,
    );

    _edgeIsolate.processFrame(payload).then((quad) {
      if (!mounted || _isCapturing) return;
      _updateStability(quad);
    });
  }

  void _updateStability(DetectedQuad? quad) {
    if (quad == null) {
      setState(() {
        _liveQuad = null;
        _prevStableCorners = null;
        _stabilityProgress = 0.0;
      });
      return;
    }

    // Temporal EMA smoothing to prevent jitter on patterned backgrounds
    List<Offset> smoothed = quad.corners;
    double nextProgress = 0.0;

    if (_prevStableCorners != null) {
      double maxDelta = 0;
      for (int i = 0; i < 4; i++) {
        final d = (quad.corners[i] - _prevStableCorners![i]).distance;
        maxDelta = math.max(maxDelta, d);
      }

      if (maxDelta < 0.14) {
        smoothed = List.generate(
          4,
          (i) => Offset(
            _prevStableCorners![i].dx * 0.65 + quad.corners[i].dx * 0.35,
            _prevStableCorners![i].dy * 0.65 + quad.corners[i].dy * 0.35,
          ),
        );
      }

      if (maxDelta < 0.022) {
        nextProgress = (_stabilityProgress + 0.15).clamp(0.0, 1.0);
      } else {
        nextProgress = 0.0;
      }
    }

    setState(() {
      _liveQuad = DetectedQuad(corners: smoothed, areaRatio: quad.areaRatio);
      _prevStableCorners = smoothed;
      _stabilityProgress = nextProgress;
    });

    if (_autoCaptureEnabled && nextProgress >= 1.0 && !_isCapturing) {
      _captureFromCamera();
    }
  }

  Future<void> _captureFromCamera() async {
    final controller = _controller;
    if (controller == null ||
        !controller.value.isInitialized ||
        _isCapturing) {
      return;
    }

    setState(() {
      _isCapturing = true;
      _showShutterFlash = true;
      _stabilityProgress = 0.0;
    });

    // Brief visual shutter flash so user sees exact capture moment
    Future.delayed(const Duration(milliseconds: 120), () {
      if (mounted) setState(() => _showShutterFlash = false);
    });

    try {
      // Take picture immediately BEFORE stopping image stream to minimize shutter lag
      final xFile = await controller.takePicture();
      if (controller.value.isStreamingImages) {
        await controller.stopImageStream().catchError((_) {});
      }
      final bytes = await xFile.readAsBytes();
      await _openCropperForBytes(bytes);
    } finally {
      if (mounted) {
        setState(() => _isCapturing = false);
        final c = _controller;
        if (c != null &&
            c.value.isInitialized &&
            !c.value.isStreamingImages) {
          await c.startImageStream(_onCameraFrame).catchError((_) {});
        }
      }
    }
  }

  Future<void> _importFromGallery() async {
    if (_isCapturing) return;
    final picked = await _picker.pickImage(source: ImageSource.gallery);
    if (picked == null) return;

    setState(() => _isCapturing = true);
    try {
      if (_controller?.value.isStreamingImages == true) {
        await _controller?.stopImageStream().catchError((_) {});
      }
      final bytes = await picked.readAsBytes();
      await _openCropperForBytes(bytes);
    } finally {
      if (mounted) {
        setState(() => _isCapturing = false);
        final c = _controller;
        if (c != null &&
            c.value.isInitialized &&
            !c.value.isStreamingImages) {
          await c.startImageStream(_onCameraFrame).catchError((_) {});
        }
      }
    }
  }

  Future<void> _openCropperForBytes(Uint8List imageBytes) async {
    final detected = await VisionService.detectPaperCorners(imageBytes);
    if (!mounted) return;

    final newPage = await Navigator.of(context).push<ScanPage>(
      MaterialPageRoute(
        builder: (_) => CropScreen(
          originalBytes: imageBytes,
          initialCorners: detected.corners,
        ),
      ),
    );

    if (newPage != null && mounted) {
      if (!_isBatchMode) {
        Navigator.of(context).pop([newPage]);
        return;
      }
      setState(() => _pages.add(newPage));
    }
  }

  Future<void> _editExistingPage(int index) async {
    final updated = await Navigator.of(context).push<ScanPage>(
      MaterialPageRoute(
        builder: (_) => EditScreen(page: _pages[index]),
      ),
    );
    if (updated != null && mounted) {
      setState(() => _pages[index] = updated);
    }
  }

  Future<void> _toggleFlash() async {
    final controller = _controller;
    if (controller == null) return;
    final next = switch (_flashMode) {
      FlashMode.off => FlashMode.auto,
      FlashMode.auto => FlashMode.torch,
      _ => FlashMode.off,
    };
    await controller.setFlashMode(next);
    setState(() => _flashMode = next);
  }

  Future<void> _handleTapToFocus(TapDownDetails details, Size size) async {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) return;

    final nx = (details.localPosition.dx / size.width).clamp(0.0, 1.0);
    final ny = (details.localPosition.dy / size.height).clamp(0.0, 1.0);
    final point = Offset(nx, ny);

    setState(() => _focusPointNorm = point);
    _focusHideTimer?.cancel();
    _focusHideTimer = Timer(const Duration(milliseconds: 1100), () {
      if (mounted) setState(() => _focusPointNorm = null);
    });

    await controller.setFocusPoint(point).catchError((_) {});
    await controller.setExposurePoint(point).catchError((_) {});
  }

  Future<void> _exportPdf() async {
    if (_pages.isEmpty || _isExporting) return;
    setState(() => _isExporting = true);
    try {
      await PdfExportService.exportAndSharePdf(_pages);
    } finally {
      if (mounted) setState(() => _isExporting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        child: Column(
          children: [
            _buildTopBar(),
            Expanded(
              child: _buildCameraViewport(),
            ),
            _buildCaptureControls(),
            if (_isBatchMode)
              PageTray(
                pages: _pages,
                isExporting: _isExporting,
                onSelectPage: _editExistingPage,
                onDeletePage: (idx) => setState(() => _pages.removeAt(idx)),
                onReorderPages: (oldIdx, newIdx) {
                  setState(() {
                    if (newIdx > oldIdx) newIdx -= 1;
                    final item = _pages.removeAt(oldIdx);
                    _pages.insert(newIdx, item);
                  });
                },
                onExportPdf: _exportPdf,
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildTopBar() {
    final flashIcon = switch (_flashMode) {
      FlashMode.auto => Icons.flash_auto_rounded,
      FlashMode.torch => Icons.flash_on_rounded,
      _ => Icons.flash_off_rounded,
    };

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      color: const Color(0xFF12161C),
      child: Row(
        children: [
          IconButton(
            onPressed: () => Navigator.of(context).pop(
              _pages.isEmpty ? null : List<ScanPage>.from(_pages),
            ),
            icon: const Icon(Icons.arrow_back_rounded),
            tooltip: 'Back to Main Menu',
          ),
          const Text(
            'DocScanning',
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w800,
            ),
          ),
          const Spacer(),
          IconButton(
            onPressed: () =>
                setState(() => _autoCaptureEnabled = !_autoCaptureEnabled),
            tooltip: _autoCaptureEnabled
                ? 'Auto-Capture: ON'
                : 'Auto-Capture: OFF',
            icon: Icon(
              _autoCaptureEnabled
                  ? Icons.hdr_auto_rounded
                  : Icons.hdr_auto_outlined,
              color: _autoCaptureEnabled
                  ? const Color(0xFF00E5FF)
                  : Colors.white54,
            ),
          ),
          IconButton(
            onPressed: _toggleFlash,
            tooltip: 'Flash mode',
            icon: Icon(
              flashIcon,
              color: _flashMode == FlashMode.off
                  ? Colors.white70
                  : const Color(0xFFFFD54F),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCameraViewport() {
    if (_isInitializing) {
      return const Center(
        child: CircularProgressIndicator(color: Color(0xFF00E5FF)),
      );
    }

    if (_cameraError != null || _controller == null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.videocam_off_rounded,
                  size: 48, color: Colors.white54),
              const SizedBox(height: 12),
              Text(
                _cameraError ?? 'Camera unavailable',
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white70),
              ),
              const SizedBox(height: 16),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  FilledButton.icon(
                    onPressed: _initScanner,
                    icon: const Icon(Icons.refresh_rounded),
                    label: const Text('Retry Camera'),
                  ),
                  const SizedBox(width: 12),
                  OutlinedButton.icon(
                    onPressed: _importFromGallery,
                    icon: const Icon(Icons.photo_library_rounded),
                    label: const Text('Gallery'),
                  ),
                ],
              ),
            ],
          ),
        ),
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: (details) =>
              _handleTapToFocus(details, constraints.biggest),
          child: Stack(
            fit: StackFit.expand,
            children: [
              ClipRect(
                child: FittedBox(
                  fit: BoxFit.cover,
                  child: SizedBox(
                    width: _controller!.value.previewSize?.height ??
                        constraints.maxWidth,
                    height: _controller!.value.previewSize?.width ??
                        constraints.maxHeight,
                    child: CameraPreview(_controller!),
                  ),
                ),
              ),
              CustomPaint(
                painter: DocumentOverlayPainter(
                  corners: _liveQuad?.corners,
                  stabilityProgress: _stabilityProgress,
                ),
              ),
              if (_showShutterFlash)
                Container(color: Colors.white.withValues(alpha: 0.7)),
              if (_focusPointNorm != null)
                Positioned(
                  left: _focusPointNorm!.dx * constraints.maxWidth - 28,
                  top: _focusPointNorm!.dy * constraints.maxHeight - 28,
                  child: IgnorePointer(
                    child: Container(
                      width: 56,
                      height: 56,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: const Color(0xFFFFD54F),
                          width: 2,
                        ),
                      ),
                    ),
                  ),
                ),
              if (_autoCaptureEnabled && _liveQuad != null)
                Positioned(
                  bottom: 14,
                  left: 0,
                  right: 0,
                  child: Center(
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 5,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.65),
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Text(
                        _stabilityProgress > 0.3
                            ? 'Hold steady... Auto-capturing'
                            : 'Paper detected',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildCaptureControls() {
    return Container(
      padding: const EdgeInsets.fromLTRB(20, 10, 20, 12),
      color: const Color(0xFF12161C),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // Single vs Batch mode selector
          SegmentedButton<bool>(
            segments: const [
              ButtonSegment(
                value: false,
                icon: Icon(Icons.crop_portrait_rounded, size: 16),
                label: Text('Single'),
              ),
              ButtonSegment(
                value: true,
                icon: Icon(Icons.burst_mode_rounded, size: 16),
                label: Text('Batch'),
              ),
            ],
            selected: {_isBatchMode},
            onSelectionChanged: (set) {
              setState(() => _isBatchMode = set.first);
            },
          ),
          const SizedBox(height: 12),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              IconButton(
                onPressed: _isCapturing ? null : _importFromGallery,
                iconSize: 30,
                icon: const Icon(Icons.photo_library_rounded),
                tooltip: 'Import from Gallery',
              ),
              GestureDetector(
                onTap: _isCapturing ? null : _captureFromCamera,
                child: Container(
                  width: 70,
                  height: 70,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(color: Colors.white, width: 4),
                  ),
                  padding: const EdgeInsets.all(5),
                  child: Container(
                    decoration: BoxDecoration(
                      color: _isCapturing
                          ? Colors.white38
                          : const Color(0xFF00E5FF),
                      shape: BoxShape.circle,
                    ),
                    child: _isCapturing
                        ? const Padding(
                            padding: EdgeInsets.all(16),
                            child: CircularProgressIndicator(
                              strokeWidth: 2.5,
                              color: Colors.black,
                            ),
                          )
                        : null,
                  ),
                ),
              ),
              SizedBox(
                width: 72,
                child: _isBatchMode && _pages.isNotEmpty
                    ? FilledButton(
                        onPressed: () => Navigator.of(context)
                            .pop(List<ScanPage>.from(_pages)),
                        style: FilledButton.styleFrom(
                          backgroundColor: const Color(0xFF00E676),
                          foregroundColor: Colors.black,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 8,
                          ),
                        ),
                        child: Text(
                          'Done (${_pages.length})',
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      )
                    : const SizedBox.shrink(),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
