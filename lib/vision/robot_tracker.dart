import 'dart:collection';
import 'dart:math' as math;

import 'aruco_detector.dart';
import 'geometry.dart';
import 'marker_pose.dart';
import 'motion_analyzer.dart';
import 'vision_config.dart';
import 'vision_settings.dart';

/// Tespit sonuçlarından robotun zemin pozunu çıkarır ve 1 Hz karar verir.
///
/// Yalnız [VisionSettings.robotId] marker'ı izlenir (kutu marker'ı isteğe bağlı).
/// Akış: köşeler → kare başına 3B poz → [PlaneEstimator] (zemin düzlemi) →
/// köşe ışınları düzlemle kesiştirilir → [GroundPose] (gerekirse 180° düzeltmeli)
/// → [MotionAnalyzer].
class RobotTracker {
  RobotTracker({double? fxPerWidth, VisionSettings settings = const VisionSettings()})
    : _fxPerWidth = fxPerWidth, // ignore: prefer_initializing_formals
      _settings = settings, // ignore: prefer_initializing_formals
      plane = PlaneEstimator(markerSize: settings.markerSizeM, heightM: settings.cameraHeightM);

  double? _fxPerWidth;
  VisionSettings _settings;
  final PlaneEstimator plane;
  final analyzer = MotionAnalyzer();

  /// Son karedeki robot marker'ı (görünmüyorsa null).
  DetectedMarker? robotMarker;
  MarkerPose? robotPose;
  GroundPose? robotGround;

  /// Son karedeki kutu marker'ı (izleniyorsa) ve robota göre konumu: robotun
  /// kendi çerçevesinde x = sağ, y = ileri (m). Robot ya da kutu yoksa null.
  DetectedMarker? boxMarker;
  ({double x, double y})? boxRel;

  /// Kutu marker'ının düzlemi robotunkine paraleldir ama daha yüksektedir.
  /// Köşeler zemin düzlemine indirilince marker boyundan büyük kare çıkar; bu
  /// oran kutu düzleminin uzaklık oranıdır. Son karelerin medyanı kullanılır.
  final _boxScale = ListQueue<double>();

  /// Son kareler: düzlem yenilenince hareket geçmişi yeni düzlemde yeniden hesaplanır.
  final _recent = ListQueue<(Duration, DetectedMarker, CameraIntrinsics)>();
  int _planeVersion = 0;

  /// Kalibre edilmiş fx oranı; null ise iPhone varsayılanı kullanılır.
  double? get fxPerWidth => _fxPerWidth;
  bool get calibrated => _fxPerWidth != null;

  set fxPerWidth(double? v) {
    _fxPerWidth = v;
    reset(); // ölçek değişti, eski düzlem ve geçmiş geçersiz
  }

  VisionSettings get settings => _settings;
  set settings(VisionSettings s) {
    _settings = s;
    plane
      ..markerSize = s.markerSizeM
      ..heightM = s.cameraHeightM;
    reset();
  }

  void reset() {
    plane.clear();
    analyzer.clear();
    _recent.clear();
    robotMarker = null;
    robotPose = null;
    robotGround = null;
    boxMarker = null;
    boxRel = null;
    _boxScale.clear();
  }

  CameraIntrinsics intrinsics(int width, int height) =>
      CameraIntrinsics.fromRatio(_fxPerWidth ?? VisionConfig.defaultFxPerWidth, width, height);

  /// Marker'ın güncel düzlemdeki pozu. Marker robota ters takılıysa yöne 180°
  /// eklenir: ileri/geri yer değiştirir, dönüşün işareti (sol/sağ) değişmez.
  GroundPose? groundOf(DetectedMarker m, CameraIntrinsics k) {
    final g = plane.plane?.poseOf(m, k);
    if (g == null || !_settings.markerReversed) return g;
    return GroundPose(g.x, g.y, wrapAngle(g.yaw + math.pi));
  }

  void onFrame(Duration t, List<DetectedMarker> markers, int width, int height) {
    robotMarker = _largest(markers, _settings.robotId);
    boxMarker = _largest(markers, _settings.boxId);
    robotPose = null;
    robotGround = null;
    boxRel = null;
    final m = robotMarker;
    if (m == null) return;

    final k = intrinsics(width, height);
    robotPose = MarkerPose.estimate(m, k, _settings.markerSizeM);
    if (robotPose != null) plane.add(robotPose!, m, k);

    _recent.add((t, m, k));
    while (t - _recent.first.$1 > MotionAnalyzer.keep) {
      _recent.removeFirst();
    }

    final g = groundOf(m, k);
    if (g == null) return;
    robotGround = g;
    if (plane.version != _planeVersion) {
      _planeVersion = plane.version;
      analyzer.clear();
      for (final (rt, rm, rk) in _recent) {
        final rg = groundOf(rm, rk);
        if (rg != null) analyzer.add(rt, rg);
      }
    } else {
      analyzer.add(t, g);
    }
    _updateBox(g, k);
  }

  /// Aynı ID birden çok yerde okunduysa en büyüğü (yanlış okumalar küçük olur).
  static DetectedMarker? _largest(List<DetectedMarker> markers, int? id) {
    DetectedMarker? best;
    for (final m in markers) {
      if (m.id == id && (best == null || m.meanSidePx > best.meanSidePx)) best = m;
    }
    return best;
  }

  void _updateBox(GroundPose g, CameraIntrinsics k) {
    final b = boxMarker, pl = plane.plane;
    if (b == null || pl == null) return;
    final p = <Pt>[];
    for (final c in b.corners) {
      final q = pl.toPlane(c, k);
      if (q == null) return;
      p.add(q);
    }
    var side = 0.0;
    for (var i = 0; i < 4; i++) {
      side += p[i].distanceTo(p[(i + 1) % 4]) / 4;
    }
    if (side < 1e-6) return;
    _boxScale.add(_settings.markerSizeM / side);
    while (_boxScale.length > 45) {
      _boxScale.removeFirst();
    }
    final scale = median(_boxScale);
    final cx = (p[0].x + p[1].x + p[2].x + p[3].x) / 4 * scale;
    final cy = (p[0].y + p[1].y + p[2].y + p[3].y) / 4 * scale;
    final dx = cx - g.x, dy = cy - g.y;
    final c = math.cos(g.yaw), s = math.sin(g.yaw);
    boxRel = (x: dx * c + dy * s, y: -dx * s + dy * c);
  }

  MotionDecision decide(Duration now) => analyzer.evaluate(now);
}
