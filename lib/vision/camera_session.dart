import 'dart:async';

import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'vision_pipeline.dart';

/// Telefon kamerasını açar/kapatır, kareleri [VisionPipeline]'a verir ve
/// test sırasında video kaydeder (uygulama.md 6.3).
///
/// Debug ve Test sekmeleri aynı oturumu paylaşır; kamera yalnızca biri
/// görünürken ya da test sürerken açık tutulur.
class CameraSession extends ChangeNotifier {
  CameraSession(this.vision);

  final VisionPipeline vision;

  CameraController? _controller;
  CameraController? get controller => _controller;

  List<CameraDescription> _cameras = const [];
  int _cameraIndex = 0;

  String? _error;

  /// Kamera açılamadıysa kullanıcıya gösterilecek neden.
  String? get error => _error;

  String? _streamError;

  /// Kare akışı başlatılamadıysa nedeni (kamera yine de gösterilir).
  String? get streamError => _streamError;

  bool _opening = false;
  bool get opening => _opening;

  bool _disposed = false;

  /// Her açma/kapama isteğinde artar; geç biten eski açma işlemlerini ayıklar.
  int _generation = 0;

  bool get isOpen => _controller?.value.isInitialized ?? false;
  bool get recording => _controller?.value.isRecordingVideo ?? false;
  bool get canSwitch => _cameras.length > 1 && !_opening && !recording;

  Future<void> open() async {
    final gen = ++_generation;
    await _disposeController();
    _opening = true;
    _error = null;
    _notify();

    String? error;
    CameraController? controller;
    try {
      if (_cameras.isEmpty) {
        _cameras = await availableCameras();
        final back = _cameras.indexWhere((c) => c.lensDirection == CameraLensDirection.back);
        _cameraIndex = back < 0 ? 0 : back;
      }
      if (_cameras.isEmpty) {
        error = 'Bu cihazda kamera bulunamadı.';
      } else {
        controller = CameraController(
          _cameras[_cameraIndex],
          ResolutionPreset.veryHigh, // 1920x1080: 1 cm marker ~0,8 m'de ~15 px (okunabilir alt sınır)
          enableAudio: false, // video sessiz kaydedilir, mikrofon izni istenmez
          imageFormatGroup: ImageFormatGroup.yuv420, // ilk düzlem = gri (Y)
        );
        await controller.initialize();
      }
    } on CameraException catch (e) {
      error = switch (e.code) {
        'CameraAccessDenied' || 'CameraAccessDeniedWithoutPrompt' || 'CameraAccessRestricted' =>
          'Kamera izni verilmedi.\nAyarlar → Gizlilik ve Güvenlik → Kamera bölümünden izin verin.',
        _ => 'Kamera açılamadı (${e.code}).\n${e.description ?? ''}'.trim(),
      };
    } on MissingPluginException {
      error = 'Bu platformda kamera desteklenmiyor.\nUygulamayı iPhone ya da Android telefonda çalıştırın.';
    } catch (e) {
      error = 'Kamera açılamadı: $e';
    }

    if (_disposed || gen != _generation) {
      await controller?.dispose();
      return;
    }
    if (error != null) {
      await controller?.dispose();
      controller = null;
    }
    String? streamError;
    if (controller != null) {
      try {
        await controller.startImageStream(vision.onCameraImage);
      } catch (e) {
        streamError = 'Kare akışı başlatılamadı: $e';
      }
      if (_disposed || gen != _generation) {
        await controller.dispose();
        return;
      }
    }
    _controller = controller;
    _error = error;
    _streamError = streamError;
    _opening = false;
    _notify();
  }

  Future<void> close() async {
    _generation++;
    await _disposeController();
    _opening = false;
    _notify();
  }

  void switchCamera() {
    if (!canSwitch) return;
    _cameraIndex = (_cameraIndex + 1) % _cameras.length;
    vision.tracker.reset(); // farklı kamera, farklı geometri
    open();
  }

  /// Video kaydını kare akışıyla birlikte başlatır. Başarısızsa kare akışı
  /// eski hâline döner ve hata mesajı döner.
  Future<String?> startRecording() async {
    final c = _controller;
    if (c == null || !c.value.isInitialized) return 'Kamera açık değil';
    try {
      if (c.value.isStreamingImages) await c.stopImageStream();
      await c.startVideoRecording(onAvailable: vision.onCameraImage);
      _notify();
      return null;
    } catch (e) {
      try {
        if (!c.value.isStreamingImages && !c.value.isRecordingVideo) await c.startImageStream(vision.onCameraImage);
      } catch (_) {}
      _notify();
      return 'Video kaydı başlatılamadı: $e';
    }
  }

  /// Kaydı durdurur ve dosyayı döndürür; kare akışı tekrar başlar.
  Future<XFile?> stopRecording() async {
    final c = _controller;
    if (c == null || !c.value.isRecordingVideo) return null;
    XFile? file;
    try {
      file = await c.stopVideoRecording();
    } catch (_) {}
    try {
      if (!c.value.isStreamingImages) await c.startImageStream(vision.onCameraImage);
    } catch (_) {}
    _notify();
    return file;
  }

  /// Ham kare (sensör yönünde) ile ekrandaki önizleme arasındaki dönüş.
  static int quarterTurns(CameraController c) {
    final device = switch (c.value.deviceOrientation) {
      DeviceOrientation.portraitUp => 0,
      DeviceOrientation.landscapeLeft => 90,
      DeviceOrientation.portraitDown => 180,
      DeviceOrientation.landscapeRight => 270,
    };
    final sensor = c.description.sensorOrientation;
    final deg = c.description.lensDirection == CameraLensDirection.front
        ? (sensor + device) % 360
        : (sensor - device + 360) % 360;
    return deg ~/ 90;
  }

  Future<void> _disposeController() async {
    final c = _controller;
    if (c == null) return;
    _controller = null;
    _notify();
    try {
      if (c.value.isRecordingVideo) await c.stopVideoRecording();
    } catch (_) {}
    try {
      if (c.value.isStreamingImages) await c.stopImageStream();
    } catch (_) {}
    await c.dispose();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _generation++;
    _controller?.dispose();
    super.dispose();
  }
}
