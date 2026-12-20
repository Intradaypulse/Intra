import 'dart:async';
import 'dart:io' show File, Platform;

import 'package:camera/camera.dart';
import 'package:document_scan/document_scan.dart';
import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart' show openAppSettings;

import 'manual_crop_screen.dart';
import 'scan_temp_session.dart';
import 'scan_draft_store.dart';
import 'scan_capture_gate.dart';
import 'serial_executor.dart';

class LiveScannerScreen extends StatefulWidget {
  const LiveScannerScreen({super.key, this.photoMode = false});
  final bool photoMode;

  @override
  State<LiveScannerScreen> createState() => _LiveScannerScreenState();
}

class _LiveScannerScreenState extends State<LiveScannerScreen>
    with WidgetsBindingObserver {
  final _detector = DocumentDetector();
  final _analyzer = ScanCaptureGate();
  final _captureClock = Stopwatch()..start();

  CameraController? _controller;
  StreamController<ScanInput>? _frames;
  StreamSubscription<DetectionEvent>? _detectionSub;

  late final ScanImageFormat _frameFormat = Platform.isIOS
      ? ScanImageFormat.bgra8888
      : ScanImageFormat.yuv420;

  DocumentCorners? _corners;
  AutoCaptureStatus _captureStatus = AutoCaptureStatus.searching;
  final List<File> _pages = [];
  final ScanTempSession _tempSession = ScanTempSession();

  // CameraX owns a shared native session. A scanner route can dispose
  // asynchronously while a new route is already mounting. Wait for the old
  // route's retirement before opening the new controller.
  static final _cameraQueue = SerialExecutor();
  bool _foreground = true;
  bool _disposed = false;
  bool _leaving = false;
  bool _confirmingExit = false;
  final _drafts = ScanDraftStore();

  Future<void> _queueCamera(Future<void> Function() action) async {
    try {
      await _cameraQueue.run(action);
    } catch (_) {
      _fail('The camera stopped responding. Try again.');
    }
  }

  bool _starting = false;
  bool _capturing = false;
  bool _autoCapture = true;
  bool _torch = false;
  bool _ready = false;
  String _hint = 'Starting camera…';
  String? _error;
  bool _cameraPermissionRecovery = false;
  double? _detectAspect;

  String get _idleHint => widget.photoMode ? 'Frame the photo, then tap capture' : 'Point at a document';

  @override
  void initState() {
    super.initState();
    _autoCapture = !widget.photoMode;
    WidgetsBinding.instance.addObserver(this);
    _start();
  }

  Future<void> _start() => _queueCamera(_startCamera);

  Future<void> _startCamera() async {
    if (_disposed || _leaving || !_foreground || !mounted) return;
    if (_controller != null || _starting) return;
    setState(() {
      _starting = true;
      _error = null;
      _cameraPermissionRecovery = false;
      _hint = 'Starting camera…';
    });
    try {
      final cameras = await availableCameras();
      if (cameras.isEmpty) {
        _fail('No camera available.');
        return;
      }

      final back = cameras.firstWhere(
        (c) => c.lensDirection == CameraLensDirection.back,
        orElse: () => cameras.first,
      );

      final controller = CameraController(
        back,
        widget.photoMode ? ResolutionPreset.max : ResolutionPreset.veryHigh,
        enableAudio: false,
        imageFormatGroup: Platform.isIOS
            ? ImageFormatGroup.bgra8888
            : ImageFormatGroup.yuv420,
      );
      _controller = controller;
      await controller.initialize();

      if (!mounted || _disposed || !_foreground) {
        await _teardownCamera();
        return;
      }

      // Original-photo capture needs a camera preview, not document analysis.
      if (!widget.photoMode) await _resumeStream(controller);
      if (!mounted) return;
      setState(() {
        _ready = true;
        _torch = false;
        _error = null;
        _hint = _idleHint;
      });
    } on CameraException catch (e) {
      await _teardownCamera();
      final failure = scannerCameraFailure(e.code);
      _fail(failure.message, offerSettings: failure.offerSettings);
    } catch (_) {
      await _teardownCamera();
      _fail('Could not start the camera. Try again.');
    } finally {
      _starting = false;
    }
  }

  void _fail(String value, {bool offerSettings = false}) {
    if (!mounted || _disposed) return;
    setState(() {
      _ready = false;
      _error = value;
      _hint = value;
      _cameraPermissionRecovery = offerSettings;
    });
  }

  void _retryCamera() {
    if (_starting || _capturing || _confirmingExit || !_foreground || _disposed) return;
    setState(() {
      _ready = false;
      _error = null;
      _cameraPermissionRecovery = false;
      _hint = 'Starting camera…';
    });
    unawaited(_queueCamera(() async {
      await _teardownCamera();
      await _startCamera();
    }));
  }

  Future<void> _openCameraSettings() async {
    try {
      if (await openAppSettings()) return;
    } catch (_) {
      // A settings intent can be unavailable. The scanner remains retryable.
    }
    if (mounted && !_disposed) {
      _fail('Allow camera access in device settings, then try again.',
          offerSettings: true);
    }
  }

  ScanInput? _toScanInput(CameraImage image, int rotation) {
    if (image.planes.isEmpty) return null;

    if (_frameFormat == ScanImageFormat.bgra8888) {
      final plane = image.planes.first;
      return ScanInput.bgraFrame(
        width: image.width,
        height: image.height,
        rotation: rotation,
        bytes: plane.bytes,
        bytesPerRow: plane.bytesPerRow,
      );
    }

    if (image.planes.length < 3) return null;
    final y = image.planes[0];
    final u = image.planes[1];
    final v = image.planes[2];

    return ScanInput.yuvFrame(
      width: image.width,
      height: image.height,
      rotation: rotation,
      yBytes: y.bytes,
      uBytes: u.bytes,
      vBytes: v.bytes,
      yRowStride: y.bytesPerRow,
      uvRowStride: u.bytesPerRow,
      uvPixelStride: u.bytesPerPixel ?? 1,
    );
  }

  void _onDetection(DetectionEvent event) {
    if (!mounted || _disposed || _leaving || !_ready || _capturing || _confirmingExit || !_foreground || widget.photoMode) return;

    final shouldCapture = _analyzer.add(event, _captureClock.elapsed);
    _captureStatus = _analyzer.status;

    switch (event) {
      case DetectionSuccess(:final corners):
        setState(() {
          _corners = corners;
          _error = null;
          _hint = shouldCapture
              ? 'Ready'
              : 'Document detected — hold steady';
        });
      case DetectionEmpty():
        setState(() {
          _corners = null;
          _error = null;
          _hint = 'Point at a document';
        });
      case DetectionSkipped():
        if (mounted) setState(() {});
      case DetectionError():
        setState(() {
          _corners = null;
          _error = 'Document detection failed. Adjust the page or capture manually.';
        });
    }

    if (shouldCapture && _autoCapture && !_capturing) {
      unawaited(_captureStill());
    }
  }

  Future<void> _resumeStream(CameraController controller) async {
    final frames = StreamController<ScanInput>();
    _frames = frames;

    _detectionSub = _detector
        .detectStream(
          frames.stream,
          stabilize: CornerStabilizer(smoothing: 0.45, resetDistance: 0.16),
          minInterval: const Duration(milliseconds: 100),
          sensitivity: DetectionSensitivity.strict,
        )
        .listen(_onDetection);

    final rotation = Platform.isIOS
        ? 0
        : controller.description.sensorOrientation;

    await controller.startImageStream((image) {
      if (!mounted || _disposed || _leaving || frames.isClosed || _capturing) return;

      if (_detectAspect == null) {
        final upright = rotation == 90 || rotation == 270;
        final width = (upright ? image.height : image.width).toDouble();
        final height = (upright ? image.width : image.height).toDouble();
        if (height > 0 && mounted) {
          setState(() => _detectAspect = width / height);
        }
      }

      final input = _toScanInput(image, rotation);
      if (input != null) frames.add(input);
    });
  }

  Future<void> _pauseStream() async {
    final controller = _controller;
    if (controller != null && controller.value.isStreamingImages) {
      await controller.stopImageStream();
    }
    await _detectionSub?.cancel();
    _detectionSub = null;
    await _frames?.close();
    _frames = null;
  }

  Future<XFile> _queueCapture(CameraController controller) async {
    XFile? result;
    Object? failure;
    await _queueCamera(() async {
      try {
        if (_disposed || !_foreground || !identical(controller, _controller)) {
          throw StateError('Camera is paused.');
        }
        await _pauseStream();
        result = await controller.takePicture();
      } catch (e) {
        failure = e;
      }
    });
    if (failure != null) throw failure!;
    return result!;
  }

  Future<void> _captureStill() async {
    final controller = _controller;
    if (!_foreground ||
        _disposed ||
        _leaving ||
        !_ready ||
        _capturing ||
        _confirmingExit ||
        controller == null ||
        !controller.value.isInitialized) {
      return;
    }

    _capturing = true;
    if (mounted) {
      setState(() {
        _corners = null;
        _error = null;
        _hint = 'Capturing…';
      });
    }

    String? capturedPhotoPath;
    try {
      final photo = await _queueCapture(controller);
      final capturedPath = photo.path;
      capturedPhotoPath = capturedPath;
      _tempSession.own(capturedPath);

      if (widget.photoMode) {
        // Persist the actual still-camera file, never an analyzer/preview frame.
        final file = await _drafts.append(await File(capturedPath).readAsBytes());
        _tempSession.own(file.path);
        if (mounted) setState(() { _pages.add(file); _hint = 'Photo ${_pages.length} added'; });
        return;
      }

      // The crop screen owns still-image detection and manual fallback.
      // A failed detector must never discard an otherwise usable photo.
      if (!mounted || _disposed || _leaving) return;
      final result = await Navigator.of(context).push<ManualCropResult>(
        MaterialPageRoute(
          builder: (_) => ManualCropScreen(
            imagePath: capturedPath,
          ),
        ),
      );

      if (result != null && mounted) {
        final file = await _drafts.append(result.bytes);
        _tempSession.own(file.path);
        if (!mounted) return;
        setState(() {
          _pages.add(file);
          _hint = 'Page ${_pages.length} added';
        });
      }
    } catch (_) {
      _showActionFailure('Could not capture the page. Try again.');
    } finally {
      if (capturedPhotoPath != null) {
        await _tempSession.deletePath(capturedPhotoPath);
      }
      _analyzer.reset();
      _capturing = false;
      final current = _controller;
      if (mounted &&
          !widget.photoMode &&
          !_disposed &&
          !_leaving &&
          _foreground &&
          current != null &&
          current.value.isInitialized &&
          !current.value.isStreamingImages) {
        try {
          await _queueCamera(() async {
            if (!_disposed &&
                !_leaving &&
                _foreground &&
                identical(current, _controller) &&
                !current.value.isStreamingImages) {
              await _resumeStream(current);
            }
          });
        } catch (_) {
          if (mounted) _fail('The camera could not restart. Try again.');
        }
      }
      if (mounted) {
        setState(() {
          _captureStatus = AutoCaptureStatus.searching;
          if (_ready) _hint = _idleHint;
        });
      }
    }
  }

  void _showActionFailure(String message) {
    if (!mounted || _disposed || _leaving) return;
    // A live detector may update its status immediately; keep action errors
    // visible long enough to read via the Scaffold instead.
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _toggleTorch() async {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) return;
    final next = !_torch;
    try {
      await controller.setFlashMode(next ? FlashMode.torch : FlashMode.off);
      if (mounted) setState(() => _torch = next);
    } catch (_) {
      _showActionFailure('Torch is not available on this camera.');
    }
  }

  Future<void> _requestExit() async {
    if (_capturing || _confirmingExit) return;
    _confirmingExit = true;
    final choice = await showDialog<String>(context: context, builder: (context) => AlertDialog(
      title: const Text('Keep your captured images?'),
      content: const Text('Continue to choose JPG or PDF, keep scanning, or discard these images.'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, 'continue'), child: const Text('Continue scanning')),
        TextButton(onPressed: () => Navigator.pop(context, 'discard'), child: const Text('Discard')),
        FilledButton(onPressed: () => Navigator.pop(context, 'save'), child: const Text('Continue to save')),
      ],
    ));
    _confirmingExit = false;
    if (!mounted) return;
    // A stable page must complete a fresh hold after a modal interrupts scanning.
    _analyzer.reset();
    setState(() => _captureStatus = AutoCaptureStatus.searching);
    if (choice == 'save') { _finish(); }
    if (choice == 'discard') {
      setState(() => _leaving = true);
      WidgetsBinding.instance.addPostFrameCallback((_) { if (mounted) Navigator.of(context).pop(); });
    }
  }

  void _finish() {
    if (_capturing) return;
    if (_pages.isEmpty) {
      Navigator.of(context).pop<List<String>>();
      return;
    }
    final paths = _tempSession.handOff([for (final page in _pages) page.path]);
    setState(() => _leaving = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) Navigator.of(context).pop<List<String>>(paths);
    });
  }

  Future<void> _editPages(List<File> pages, {File? removed}) async {
    if (_capturing || _confirmingExit) return;
    setState(() => _capturing = true);
    try {
      final paths = pages.map((page) => page.path).toList();
      if (removed == null) {
        await _drafts.persistOrder(paths);
      } else {
        await _drafts.removePage(paths, removed.path);
        _tempSession.forget(removed.path);
      }
      if (!mounted) return;
      setState(() { _pages.clear(); _pages.addAll(pages); });
    } catch (_) {
      _showActionFailure('Could not update scan pages. Try again.');
    } finally {
      if (mounted) setState(() => _capturing = false);
    }
  }

  Future<void> _teardown() => _queueCamera(_teardownCamera);

  Future<void> _teardownCamera() async {
    // A paused/restarted camera cannot inherit an overlay or stable hold.
    _analyzer.reset();
    _corners = null;
    _captureStatus = AutoCaptureStatus.searching;
    _detectAspect = null;
    final controller = _controller;
    await retireScannerCamera(
      stopAnalysis: _pauseStream,
      pauseAndroidPreview: Platform.isAndroid &&
              controller != null &&
              controller.value.isInitialized &&
              !controller.value.isPreviewPaused
          ? controller.pausePreview
          : null,
      disposeCamera: () async {
        _controller = null;
        await controller?.dispose();
      },
    );
    if (mounted && !_disposed) setState(() => _ready = false);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused) {
      _foreground = false;
      unawaited(_teardown());
    } else if (state == AppLifecycleState.resumed) {
      _foreground = true;
      unawaited(_start());
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _foreground = false;
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_teardown());
    unawaited(_tempSession.cleanupOwned());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;

    return PopScope(
      canPop: _leaving || (!_capturing && _pages.isEmpty),
      onPopInvokedWithResult: (didPop, result) { if (!didPop) _requestExit(); },
      child: Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: Text(
          _pages.isEmpty ? (widget.photoMode ? 'Capture original photo' : 'Scan document') : '${_pages.length} page(s)',
        ),
        actions: [
          IconButton(
            tooltip: 'Torch',
            onPressed: _ready ? _toggleTorch : null,
            icon: Icon(_torch ? Icons.flash_on : Icons.flash_off),
          ),
          TextButton(
            onPressed: (_pages.isEmpty || _capturing) ? null : _finish,
            child: const Text('Done'),
          ),
        ],
      ),
      body: Column(children: [
        ScannerAutoCaptureToggle(
          photoMode: widget.photoMode,
          value: _autoCapture,
          onChanged: _capturing || _leaving
              ? null
              : (value) => setState(() {
                    _autoCapture = value;
                    _analyzer.reset();
                    _captureStatus = AutoCaptureStatus.searching;
                  }),
        ),
        Expanded(child: !_ready || controller == null || !controller.value.isInitialized
          ? ScannerCameraStatus(
              message: _error ?? _hint,
              waiting: _error == null,
              onRetry: _retryCamera,
              onOpenSettings: _cameraPermissionRecovery ? _openCameraSettings : null,
            )
          : Column(
              children: [
                Expanded(
                  child: Center(
                    child: AspectRatio(
                      aspectRatio:
                          _detectAspect ?? (1 / controller.value.aspectRatio),
                      child: CameraPreview(
                        controller,
                        child: CustomPaint(
                          painter: _LiveDocumentPainter(_corners),
                          child: Stack(
                            children: [
                              Positioned(
                                top: 14,
                                left: 14,
                                right: 14,
                                child: _StatusChip(
                                  status: _captureStatus,
                                  message: _error ?? _hint,
                                ),
                              ),
                              Positioned(
                                bottom: 18,
                                left: 0,
                                right: 0,
                                child: Center(
                                  child: FloatingActionButton.large(
                                    heroTag: 'scanner_shutter',
                                    tooltip: widget.photoMode ? 'Capture photo' : 'Capture document page',
                                    backgroundColor: Colors.white,
                                    foregroundColor: Colors.black,
                                    onPressed: _capturing
                                        ? null
                                        : _captureStill,
                                    child: const Icon(Icons.camera_alt_rounded),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                if (_pages.isNotEmpty)
                  Container(
                    height: 112,
                    color: const Color(0xFF101010),
                    child: ReorderableListView.builder(
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.all(8),
                      itemCount: _pages.length,
                      onReorderItem: (oldIndex, newIndex) {
                        if (_capturing) return;
                        final reordered = List<File>.from(_pages);
                        final page = reordered.removeAt(oldIndex);
                        reordered.insert(newIndex, page);
                        unawaited(_editPages(reordered));
                      },
                      itemBuilder: (context, index) {
                        return Container(
                          key: ValueKey(_pages[index].path),
                          width: 82,
                          margin: const EdgeInsets.only(right: 8),
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              ClipRRect(
                                borderRadius: BorderRadius.circular(8),
                                child: Image.file(
                                  _pages[index],
                                  cacheWidth: 240,
                                  cacheHeight: 320,
                                  fit: BoxFit.cover,
                                ),
                              ),
                              Positioned(
                                top: 2,
                                right: 2,
                                child: Material(
                                  color: Colors.black54,
                                  shape: const CircleBorder(),
                                  child: IconButton(
                                    tooltip: 'Remove page ${index + 1}',
                                    constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                                    onPressed: _capturing ? null : () {
                                      final page = _pages[index];
                                      final remaining = List<File>.from(_pages)..removeAt(index);
                                      unawaited(_editPages(remaining, removed: page));
                                    },
                                    icon: const Icon(
                                      Icons.close,
                                      color: Colors.white,
                                      size: 18,
                                    ),
                                  ),
                                ),
                              ),
                              Positioned(
                                left: 5,
                                bottom: 4,
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 5,
                                    vertical: 2,
                                  ),
                                  decoration: BoxDecoration(
                                    color: Colors.black54,
                                    borderRadius: BorderRadius.circular(4),
                                  ),
                                  child: Text(
                                    '${index + 1}',
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 11,
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        );
                      },
                    ),
                  ),
              ],
            ),
        ),
      ]),
    ));
  }
}

/// Map plugin error codes to actionable text without displaying raw exceptions,
/// which can contain device or file details.
({String message, bool offerSettings}) scannerCameraFailure(String code) {
  final normalized = code.toLowerCase();
  if (normalized.contains('accessrestricted')) {
    return (message: 'Camera access is restricted on this device.', offerSettings: true);
  }
  if (normalized.contains('accessdenied') || normalized.contains('permission')) {
    return (message: 'Camera permission is required to scan. Allow it in device settings, or try again.', offerSettings: true);
  }
  return (message: 'Could not start the camera. Try again.', offerSettings: false);
}

/// Separated from the app bar so narrow screens keep the title and Done action.
class ScannerAutoCaptureToggle extends StatelessWidget {
  const ScannerAutoCaptureToggle({
    super.key,
    required this.photoMode,
    required this.value,
    required this.onChanged,
  });

  final bool photoMode;
  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    if (photoMode) return const SizedBox.shrink();
    return SwitchListTile(
      value: value,
      onChanged: onChanged,
      dense: true,
      title: const Text('Auto', style: TextStyle(color: Colors.white)),
      subtitle: const Text('Capture when steady',
          style: TextStyle(color: Colors.white70)),
      activeThumbColor: Colors.white,
      activeTrackColor: Colors.green.shade700,
      inactiveThumbColor: Colors.white70,
      inactiveTrackColor: Colors.grey.shade700,
    );
  }
}

/// CameraX 0.7.5+1 releases the Flutter surface before unbinding its use cases
/// in dispose(). On Android 7's legacy camera shim, in-flight capture callbacks
/// can then reach the abandoned surface and crash the process. Explicitly
/// unbind Preview first, give native callbacks a short drain window, and only
/// then dispose; this reduces the race without changing the camera backend.
@visibleForTesting
Future<void> retireScannerCamera({
  required Future<void> Function() stopAnalysis,
  required Future<void> Function() disposeCamera,
  Future<void> Function()? pauseAndroidPreview,
  Duration pauseTimeout = const Duration(seconds: 2),
  Duration previewDrain = const Duration(milliseconds: 250),
}) async {
  try {
    await stopAnalysis();
  } catch (_) {}
  if (pauseAndroidPreview != null) {
    try {
      await pauseAndroidPreview().timeout(pauseTimeout);
      if (previewDrain > Duration.zero) {
        await Future<void>.delayed(previewDrain);
      }
    } catch (_) {
      // A failed or stuck native pause must not prevent cleanup/retry.
      debugPrint('ScanLumo: camera preview pause did not complete.');
    }
  }
  try {
    await disposeCamera();
  } catch (_) {}
}

/// The camera status/recovery view can be tested without a real camera plugin.
class ScannerCameraStatus extends StatelessWidget {
  const ScannerCameraStatus({super.key, required this.message,
    required this.waiting, required this.onRetry, this.onOpenSettings});

  final String message;
  final bool waiting;
  final VoidCallback onRetry;
  final VoidCallback? onOpenSettings;

  @override
  Widget build(BuildContext context) {
    return Center(child: SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 420),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          if (waiting) const CircularProgressIndicator(color: Colors.white)
          else const Icon(Icons.camera_alt_outlined, color: Colors.white, size: 48),
          const SizedBox(height: 16),
          Semantics(liveRegion: true, child: Text(message,
            textAlign: TextAlign.center, style: const TextStyle(color: Colors.white))),
          if (!waiting) ...[
            const SizedBox(height: 20),
            FilledButton.icon(onPressed: onRetry, icon: const Icon(Icons.refresh),
              label: const Text('Retry camera')),
            if (onOpenSettings != null) TextButton(onPressed: onOpenSettings,
              style: TextButton.styleFrom(foregroundColor: Colors.white),
              child: const Text('Open device settings')),
          ],
        ]),
      ),
    ));
  }
}

class _LiveDocumentPainter extends CustomPainter {
  const _LiveDocumentPainter(this.corners);

  final DocumentCorners? corners;

  @override
  void paint(Canvas canvas, Size size) {
    final c = corners;
    if (c == null) return;

    Offset point(({double x, double y}) p) =>
        Offset(p.x * size.width, p.y * size.height);

    final tl = point(c.topLeft);
    final tr = point(c.topRight);
    final br = point(c.bottomRight);
    final bl = point(c.bottomLeft);

    final path = Path()
      ..moveTo(tl.dx, tl.dy)
      ..lineTo(tr.dx, tr.dy)
      ..lineTo(br.dx, br.dy)
      ..lineTo(bl.dx, bl.dy)
      ..close();

    canvas.drawPath(
      path,
      Paint()
        ..color = const Color(0x334DFF88)
        ..style = PaintingStyle.fill,
    );
    canvas.drawPath(
      path,
      Paint()
        ..color = const Color(0xFF4DFF88)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3.5,
    );

    for (final p in [tl, tr, br, bl]) {
      canvas.drawCircle(p, 6, Paint()..color = Colors.white);
      canvas.drawCircle(p, 4, Paint()..color = const Color(0xFF4DFF88));
    }
  }

  @override
  bool shouldRepaint(covariant _LiveDocumentPainter oldDelegate) =>
      oldDelegate.corners != corners;
}

class _StatusChip extends StatelessWidget {
  const _StatusChip({required this.status, required this.message});

  final AutoCaptureStatus status;
  final String message;

  @override
  Widget build(BuildContext context) {
    final color = switch (status) {
      AutoCaptureStatus.searching => Colors.black54,
      AutoCaptureStatus.detecting => Colors.orange.shade800,
      AutoCaptureStatus.ready => Colors.green.shade700,
    };

    return Align(
      alignment: Alignment.topCenter,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
        decoration: BoxDecoration(
          color: color,
          borderRadius: BorderRadius.circular(24),
        ),
        child: Semantics(liveRegion: true, child: Text(
          message,
          textAlign: TextAlign.center,
          style: const TextStyle(color: Colors.white),
        )),
      ),
    );
  }
}
