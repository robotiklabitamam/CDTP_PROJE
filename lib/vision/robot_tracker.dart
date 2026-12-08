import 'dart:collection';
import 'dart:math' as math;

import 'aruco_detector.dart';
import 'geometry.dart';
import 'marker_pose.dart';
import 'motion_analyzer.dart';
import 'vision_config.dart';

/// Tespit sonuçlarından robotun (ID 0) zemin pozunu çıkarır ve 1 Hz karar verir.
///
/// Akış: köşeler → kare başına 3B poz → [PlaneEstimator] (zemin düzlemi,
/// ortalama) → köşe ışınları düzlemle kesiştirilir → [GroundPose] →
/// [MotionAnalyzer].
class RobotTracker {
  RobotTracker({double? fxPerWidth}) : _fxPerWidth = fxPerWidth; // ignore: prefer_initializing_formals

  double? _fxPerWidth;
  final plane = PlaneEstimator(markerSize: VisionConfig.markerSizeM);
  final analyzer = MotionAnalyzer();

  /// Son karedeki robot marker'ı (görünmüyorsa null).
  DetectedMarker? robotMarker;
  MarkerPose? robotPose;
  GroundPose? robotGround;

  /// Son karedeki kutu marker'ı (ID 1) ve robota göre konumu: robotun kendi
  /// çerçevesinde x = sağ, y = ileri (m). Robot ya da kutu görünmüyorsa null.
  DetectedMarker? boxMarker;
  ({double x, double y})? boxRel;

  /// Kutu marker'ının düzlemi robotunkine paraleldir ama daha yüksektedir.
  /// Köşeler zemin düzlemine indirilince marker boyundan (1 cm) büyük kare çıkar; bu
  /// oran kutu düzleminin uzaklık oranıdır. Son karelerin medyanı kullanılır.
  final _boxScale = ListQueue<double>();

  /// Kalibre edilmiş fx oranı; null ise kaba varsayılan kullanılır.
  double? get fxPerWidth => _fxPerWidth;
  bool get calibrated => _fxPerWidth != null;

  set fxPerWidth(double? v) {
    _fxPerWidth = v;
    reset(); // ölçek değişti, eski düzlem ve geçmiş geçersiz
  }

  void reset() {
    plane.clear();
    analyzer.clear();
    robotMarker = null;
    robotPose = null;
    robotGround = null;
    boxMarker = null;
    boxRel = null;
    _boxScale.clear();
  }

  CameraIntrinsics intrinsics(int width, int height) =>
      CameraIntrinsics.fromRatio(_fxPerWidth ?? VisionConfig.defaultFxPerWidth, width, height);

  void onFrame(Duration t, List<DetectedMarker> markers, int width, int height) {
    robotMarker = null;
    robotPose = null;
    robotGround = null;
    boxMarker = null;
    boxRel = null;
    for (final m in markers) {
      if (m.id == VisionConfig.robotId) robotMarker = m;
      if (m.id == VisionConfig.boxId) boxMarker = m;
    }
    final m = robotMarker;
    if (m == null) return;

    final k = intrinsics(width, height);
    robotPose = MarkerPose.estimate(m, k, VisionConfig.markerSizeM);
    if (robotPose != null) plane.add(robotPose!, m, k);

    final g = plane.plane?.poseOf(m, k);
    if (g != null) {
      robotGround = g;
      analyzer.add(t, g);
      _updateBox(g, k);
    }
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
    _boxScale.add(VisionConfig.markerSizeM / side);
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
