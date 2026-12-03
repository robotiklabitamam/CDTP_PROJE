import 'aruco_detector.dart';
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
  }

  CameraIntrinsics intrinsics(int width, int height) =>
      CameraIntrinsics.fromRatio(_fxPerWidth ?? VisionConfig.defaultFxPerWidth, width, height);

  void onFrame(Duration t, List<DetectedMarker> markers, int width, int height) {
    robotMarker = null;
    robotPose = null;
    robotGround = null;
    for (final m in markers) {
      if (m.id == VisionConfig.robotId) robotMarker = m;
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
    }
  }

  MotionDecision decide(Duration now) => analyzer.evaluate(now);
}
