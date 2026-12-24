import 'dart:collection';
import 'dart:math' as math;

import 'geometry.dart';
import 'marker_pose.dart';
import 'vision_config.dart';

enum MotionState {
  /// Pencerelerde yeterli marker görüntüsü yok.
  unknown('Belirsiz'),
  moving('Hareket ediyor'),
  turning('Dönüyor'),
  balancing('Dengede (statik)');

  const MotionState(this.label);
  final String label;
}

enum MotionDirection {
  none('—'),
  forward('İleri'),
  backward('Geri'),
  left('Sol'),
  right('Sağ');

  const MotionDirection(this.label);
  final String label;
}

/// 1 Hz'de verilen bir hareket kararı.
class MotionDecision {
  const MotionDecision({
    required this.at,
    required this.state,
    required this.direction,
    this.forwardM = 0,
    this.lateralM = 0,
    this.yawDeg = 0,
    this.speedMps = 0,
    this.angularDps = 0,
    this.samplesPast = 0,
    this.samplesNow = 0,
  });

  static const initial = MotionDecision(at: Duration.zero, state: MotionState.unknown, direction: MotionDirection.none);

  final Duration at;
  final MotionState state;
  final MotionDirection direction;

  /// İki pencere arasındaki yer değiştirme, robotun kendi yönüne göre (m).
  final double forwardM;
  final double lateralM;

  /// İki pencere arasındaki dönüş (°, + = sola / saat yönünün tersi, yukarıdan bakınca).
  final double yawDeg;

  final double speedMps;
  final double angularDps;
  final int samplesPast;
  final int samplesNow;
}

/// Robot marker'ının poz geçmişini tutar ve 1 Hz'de hareket kararı verir.
///
/// Denge robotu yerinde dururken de birkaç mm–cm salınır. Bu yüzden kare kare
/// hız hesaplanmaz: karar anından ~1 s önceki kısa pencerenin ve son kısa
/// pencerenin **medyan** pozları karşılaştırılır.
class MotionAnalyzer {
  final _samples = ListQueue<(Duration, GroundPose)>();

  /// Karar için saklanan geçmiş.
  static final keep = VisionConfig.pastWindowCenter + VisionConfig.pastWindowHalf + const Duration(milliseconds: 500);

  void add(Duration t, GroundPose pose) {
    _samples.add((t, pose));
    while (_samples.isNotEmpty && t - _samples.first.$1 > keep) {
      _samples.removeFirst();
    }
  }

  void clear() => _samples.clear();

  MotionDecision evaluate(Duration now) {
    final pastLo = now - VisionConfig.pastWindowCenter - VisionConfig.pastWindowHalf;
    final pastHi = now - VisionConfig.pastWindowCenter + VisionConfig.pastWindowHalf;
    final nowLo = now - VisionConfig.nowWindow;

    final past = [for (final s in _samples) if (s.$1 >= pastLo && s.$1 <= pastHi) s];
    final cur = [for (final s in _samples) if (s.$1 > nowLo && s.$1 <= now) s];

    if (past.length < VisionConfig.minSamplesPerWindow || cur.length < VisionConfig.minSamplesPerWindow) {
      return MotionDecision(
        at: now,
        state: MotionState.unknown,
        direction: MotionDirection.none,
        samplesPast: past.length,
        samplesNow: cur.length,
      );
    }

    // Açılar, "önce" penceresinin ortadaki karesine göre açılır (sarma yok).
    final ref = past[past.length ~/ 2].$2.yaw;
    ({double x, double y, double yaw, double t}) summarize(List<(Duration, GroundPose)> w) => (
          x: median(w.map((s) => s.$2.x)),
          y: median(w.map((s) => s.$2.y)),
          yaw: ref + median(w.map((s) => wrapAngle(s.$2.yaw - ref))),
          t: median(w.map((s) => s.$1.inMicroseconds / 1e6)),
        );

    final a = summarize(past);
    final b = summarize(cur);
    final dt = math.max(b.t - a.t, 0.2);

    final dYaw = wrapAngle(b.yaw - a.yaw);
    final dx = b.x - a.x, dy = b.y - a.y;
    // İleri yönü (zeminde): yaw açısındaki birim vektör; iki pencerenin ortalaması.
    final mid = a.yaw + dYaw / 2;
    final hx = -math.sin(mid), hy = math.cos(mid);
    final forward = dx * hx + dy * hy;
    final lateral = dx * hy - dy * hx;

    final dist = math.sqrt(dx * dx + dy * dy);
    final speed = dist / dt;
    final angular = dYaw * 180 / math.pi / dt;

    final turningFast = angular.abs() >= VisionConfig.angularSpeedThreshold;
    final MotionState state;
    final MotionDirection direction;
    if (turningFast && speed < VisionConfig.maxLinearSpeedWhileTurning) {
      state = MotionState.turning;
      direction = angular > 0 ? MotionDirection.left : MotionDirection.right;
    } else if (speed >= VisionConfig.linearSpeedThreshold) {
      state = MotionState.moving;
      direction = forward >= 0 ? MotionDirection.forward : MotionDirection.backward;
    } else if (turningFast) {
      state = MotionState.turning;
      direction = angular > 0 ? MotionDirection.left : MotionDirection.right;
    } else {
      state = MotionState.balancing;
      direction = MotionDirection.none;
    }

    return MotionDecision(
      at: now,
      state: state,
      direction: direction,
      forwardM: forward,
      lateralM: lateral,
      yawDeg: dYaw * 180 / math.pi,
      speedMps: speed,
      angularDps: angular,
      samplesPast: past.length,
      samplesNow: cur.length,
    );
  }
}
