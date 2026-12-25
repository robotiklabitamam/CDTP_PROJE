import 'dart:async';
import 'dart:collection';
import 'dart:math' as math;

import 'package:camera/camera.dart';
import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';

import 'aruco_detector.dart';
import 'calibration_store.dart';
import 'geometry.dart';
import 'marker_pose.dart';
import 'motion_analyzer.dart';
import 'robot_tracker.dart';
import 'vision_config.dart';
import 'vision_settings.dart';
import 'vision_worker.dart';

/// İşlenen bir karenin test motoru için özeti (zaman: [VisionPipeline.now]).
class FrameObservation {
  const FrameObservation({
    required this.t,
    required this.robotVisible,
    this.ground,
    required this.boxVisible,
    this.boxRel,
    this.marker,
    this.intrinsics,
  });

  final Duration t;
  final bool robotVisible;
  final GroundPose? ground;
  final bool boxVisible;
  final ({double x, double y})? boxRel;

  /// Ham köşeler: zemin düzlemi yenilenince poz yeniden hesaplanabilsin diye.
  final DetectedMarker? marker;
  final CameraIntrinsics? intrinsics;
}

/// Kamera karelerini alır, isolate'te ArUco tespiti yapar, robotu izler ve
/// 1 Hz hareket kararı üretir. UI bu nesneyi dinler.
class VisionPipeline extends ChangeNotifier {
  final RobotTracker tracker = RobotTracker();
  final Stopwatch _clock = clock.stopwatch()..start();

  VisionWorker? _worker;
  Future<VisionWorker>? _starting;
  Timer? _decisionTimer;
  bool _disposed = false;

  CameraCalibration? calibration;

  /// Son işlenen karenin sonuçları.
  List<DetectedMarker> markers = const [];
  int imageWidth = 0;
  int imageHeight = 0;
  double processMs = 0;
  double processHz = 0;

  /// Her marker ID'sinin en son görüldüğü an.
  final Map<int, Duration> lastSeen = {};

  MotionDecision decision = MotionDecision.initial;

  final _frames = StreamController<FrameObservation>.broadcast(sync: true);

  /// Her işlenen kare için bir gözlem (test kaydı bunu dinler).
  Stream<FrameObservation> get frames => _frames.stream;

  /// Testlerde kamera olmadan kare gözlemi üretmek için.
  @visibleForTesting
  void debugAddFrame(FrameObservation o) {
    if (o.robotVisible) lastSeen[settings.robotId] = o.t;
    if (o.boxVisible) lastSeen[VisionConfig.boxId] = o.t;
    _frames.add(o);
  }

  /// Son kararlar (en yeni başta), debug listesi için.
  final ListQueue<MotionDecision> history = ListQueue();

  // Kalibrasyon için robot marker'ının son kenar uzunlukları.
  final ListQueue<(Duration, double)> _robotSides = ListQueue();

  /// Her kamera karesini ArUco'dan bağımsız görür (istasyon ışığı).
  void Function(CameraImage image)? onImage;

  Duration _lastSubmit = Duration.zero;
  final ListQueue<Duration> _doneTimes = ListQueue();

  Duration get now => _clock.elapsed;

  bool isVisible(int id) {
    final t = lastSeen[id];
    return t != null && now - t < const Duration(milliseconds: 500);
  }

  DetectedMarker? markerById(int id) {
    for (final m in markers) {
      if (m.id == id) return m;
    }
    return null;
  }

  VisionSettings get settings => tracker.settings;

  /// Robot marker'ı şu anda görünüyor mu.
  bool get robotVisible => isVisible(settings.robotId);

  /// ArUco ayarlarını uygular ve telefona kaydeder. Başarılıysa null.
  Future<String?> updateSettings(VisionSettings s) async {
    _applySettings(s);
    try {
      await VisionSettingsStore.save(s);
    } catch (e) {
      return 'Ayar uygulandı ama kaydedilemedi: $e';
    }
    return null;
  }

  void _applySettings(VisionSettings s) {
    tracker.settings = s;
    markers = const [];
    lastSeen.clear();
    _robotSides.clear();
    decision = MotionDecision.initial;
    history.clear();
    notifyListeners();
  }

  /// Kalibrasyonu silip iPhone varsayılanına döner.
  Future<void> clearCalibration() async {
    calibration = null;
    tracker.fxPerWidth = null;
    notifyListeners();
    await CalibrationStore.clear();
  }

  Future<void> loadCalibration() async {
    final s = await VisionSettingsStore.load();
    if (_disposed) return;
    _applySettings(s);
    final c = await CalibrationStore.load();
    if (_disposed || c == null) return;
    calibration = c;
    tracker.fxPerWidth = c.fxPerWidth;
    notifyListeners();
  }

  /// İşlemeyi başlatır (isolate + 1 Hz karar zamanlayıcısı).
  void start() {
    _starting ??= VisionWorker.start().then((w) {
      if (_disposed) {
        w.dispose();
      } else {
        _worker = w;
      }
      return w;
    });
    _decisionTimer ??= Timer.periodic(VisionConfig.decisionPeriod, (_) => _decide());
  }

  /// İşlemeyi durdurur; izleme geçmişi silinir.
  void stop() {
    _decisionTimer?.cancel();
    _decisionTimer = null;
    markers = const [];
    tracker.analyzer.clear();
    decision = MotionDecision.initial;
    processHz = 0;
    _doneTimes.clear();
    if (!_disposed) notifyListeners();
  }

  /// `CameraController.startImageStream` geri çağrısı.
  void onCameraImage(CameraImage image) {
    if (!_disposed && _decisionTimer != null) onImage?.call(image);
    final w = _worker;
    if (w == null || w.busy || _disposed || _decisionTimer == null) return;
    final t = now;
    final minGap = Duration(microseconds: (1e6 / VisionConfig.maxProcessHz).round());
    if (t - _lastSubmit < minGap) return;
    if (image.planes.isEmpty) return;
    _lastSubmit = t;

    // YUV420'de ilk düzlem Y (gri). BGRA gelirse işlenmez.
    final plane = image.planes.first;
    final stride = plane.bytesPerRow;
    if (image.format.group != ImageFormatGroup.yuv420 && image.format.group != ImageFormatGroup.nv21) return;

    w.process(plane.bytes, image.width, image.height, stride).then((r) => _onResult(t, r), onError: (_) {});
  }

  void _onResult(Duration t, FrameResult r) {
    if (_disposed || _decisionTimer == null) return;
    _ingest(t, r);
  }

  /// Testlerde kamera ve isolate olmadan tespit sonucu vermek için.
  @visibleForTesting
  void debugAddMarkers(List<DetectedMarker> found, int width, int height) =>
      _ingest(now, FrameResult(found, width, height, 0));

  void _ingest(Duration t, FrameResult r) {
    // Yalnız elle girilen ID (ve istenmişse kutu) izlenir; diğerleri yok sayılır.
    markers = [for (final m in r.markers) if (m.id == settings.robotId || m.id == settings.boxId) m];
    imageWidth = r.width;
    imageHeight = r.height;
    processMs = r.processMs;

    final done = now;
    _doneTimes.add(done);
    while (_doneTimes.isNotEmpty && done - _doneTimes.first > const Duration(seconds: 2)) {
      _doneTimes.removeFirst();
    }
    processHz = _doneTimes.length < 2
        ? 0
        : (_doneTimes.length - 1) / ((done - _doneTimes.first).inMicroseconds / 1e6);

    for (final m in markers) {
      lastSeen[m.id] = t;
    }
    tracker.onFrame(t, markers, r.width, r.height);
    if (_frames.hasListener) {
      _frames.add(FrameObservation(
        t: t,
        robotVisible: tracker.robotMarker != null,
        ground: tracker.robotGround,
        boxVisible: tracker.boxMarker != null,
        boxRel: tracker.boxRel,
        marker: tracker.robotMarker,
        intrinsics: tracker.intrinsics(r.width, r.height),
      ));
    }

    final robot = tracker.robotMarker;
    if (robot != null) _robotSides.add((t, robot.meanSidePx));
    while (_robotSides.isNotEmpty && t - _robotSides.first.$1 > const Duration(seconds: 1)) {
      _robotSides.removeFirst();
    }
    notifyListeners();
  }

  void _decide() {
    decision = tracker.decide(now);
    history.addFirst(decision);
    while (history.length > 6) {
      history.removeLast();
    }
    notifyListeners();
  }

  /// Robot marker'ının son 1 s'deki medyan kenar uzunluğu (px); yoksa null.
  double? get recentRobotSidePx {
    final recent = [for (final s in _robotSides) if (now - s.$1 < const Duration(seconds: 1)) s.$2];
    if (recent.length < 3) return null;
    return median(recent);
  }

  /// Kalibrasyon yokken/varken anlık mesafe tahmini (m), kameraya dik marker için.
  double? frontalDistanceM() {
    final side = recentRobotSidePx;
    if (side == null || imageWidth == 0) return null;
    final fx = (tracker.fxPerWidth ?? VisionConfig.defaultFxPerWidth) * math.max(imageWidth, imageHeight);
    return fx * settings.markerSizeM / side;
  }

  /// Robot marker'ı `distanceCm` uzaklıkta, kameraya dik dururken çağrılır.
  /// Başarılıysa null, değilse kullanıcıya gösterilecek hata döner.
  Future<String?> calibrate(double distanceCm) async {
    if (!(distanceCm >= 5 && distanceCm <= 500)) return 'Mesafe 5–500 cm arasında olmalı.';
    final side = recentRobotSidePx;
    if (side == null) return 'ID ${settings.robotId} marker son 1 saniyede yeterince görülmedi.';
    final ratio = calibrateFxPerWidth(
      meanSidePx: side,
      distanceM: distanceCm / 100,
      markerSizeM: settings.markerSizeM,
      width: imageWidth,
      height: imageHeight,
    );
    final c = CameraCalibration(
      fxPerWidth: ratio,
      distanceCm: distanceCm,
      sidePx: side,
      imageWidth: imageWidth,
      imageHeight: imageHeight,
      at: DateTime.now(),
    );
    calibration = c;
    tracker.fxPerWidth = ratio;
    notifyListeners();
    try {
      await CalibrationStore.save(c);
    } catch (e) {
      return 'Kalibrasyon uygulandı ama kaydedilemedi: $e';
    }
    return null;
  }

  @override
  void dispose() {
    _disposed = true;
    _decisionTimer?.cancel();
    _worker?.dispose();
    _frames.close();
    super.dispose();
  }
}
