import 'dart:math' as math;

import 'package:cdtp_robot_app/vision/aruco_detector.dart';
import 'package:cdtp_robot_app/vision/aruco_dictionary.dart';
import 'package:cdtp_robot_app/vision/marker_pose.dart';
import 'package:cdtp_robot_app/vision/motion_analyzer.dart';
import 'package:cdtp_robot_app/vision/robot_tracker.dart';
import 'package:cdtp_robot_app/vision/vision_config.dart';
import 'package:cdtp_robot_app/vision/vision_settings.dart';
import 'package:flutter_test/flutter_test.dart';

import 'synthetic_scene.dart';

void main() {
  final detector = ArucoDetector();

  group('sözlük', () {
    test('dört dönüşte de doğru ID ve dönüş bulunuyor', () {
      for (var id = 0; id < 50; id++) {
        var code = ArucoDict4x4.codes[id];
        for (var k = 0; k < 4; k++) {
          final match = ArucoDict4x4.identify(code);
          expect(match, isNotNull);
          expect(match!.$1, id);
          // Gözlenen = orijinalin k kez döndürülmüşü; geri getirmek için (4-k)%4 dönüş.
          expect(match.$2, (4 - k) % 4);
          code = ArucoDict4x4.rotateCw(code);
        }
      }
    });

    test('1 bit hata düzeltiliyor', () {
      final code = ArucoDict4x4.codes[2] ^ (1 << 5);
      expect(ArucoDict4x4.identify(code)!.$1, 2);
    });
  });

  group('tespit', () {
    // Tepeden bakan kamera: marker kameradan 50 cm uzakta, yüzü kameraya dönük.
    final top = SyntheticScene(tiltDeg: 90, cameraHeight: 0.8);

    for (final id in [0, 1, 2]) {
      for (final heading in [0.0, 37.0, 90.0, 180.0, -110.0]) {
        test('ID $id, ${heading.toStringAsFixed(0)}°: köşeler ve sıra doğru', () {
          final img = top.render(id: id, x: 0.03, y: -0.02, headingDeg: heading);
          final found = detector.detect(img);
          expect(found, hasLength(1));
          expect(found.single.id, id);
          final truth = top.markerCorners(0.03, -0.02, 0.3, heading);
          for (var i = 0; i < 4; i++) {
            expect(found.single.corners[i].distanceTo(truth[i]), lessThan(1.0),
                reason: 'köşe $i: ${found.single.corners[i]} beklenen ${truth[i]}');
          }
        });
      }
    }

    test('eğik bakışta ve gürültüde bulunuyor', () {
      final scene = SyntheticScene();
      final img = scene.render(id: 0, x: 0.1, y: 0.7, headingDeg: 25, noise: 8, rng: math.Random(3));
      final found = detector.detect(img);
      expect(found.map((m) => m.id), [0]);
      final truth = scene.markerCorners(0.1, 0.7, 0.3, 25);
      for (var i = 0; i < 4; i++) {
        expect(found.single.corners[i].distanceTo(truth[i]), lessThan(1.5));
      }
    });

    test('boş sahnede marker yok', () {
      final scene = SyntheticScene();
      final img = scene.render(id: 0, x: 5, y: 50); // görüntü dışında
      expect(detector.detect(img), isEmpty);
    });
  });

  group('kalibrasyon ve poz', () {
    test('bilinen mesafeden fx doğru hesaplanıyor', () {
      final top = SyntheticScene(tiltDeg: 90, cameraHeight: 0.8); // marker 50 cm'de
      final m = detector.detect(top.render(id: 0, x: 0, y: 0)).single;
      final ratio = calibrateFxPerWidth(
        meanSidePx: m.meanSidePx,
        distanceM: 0.5,
        markerSizeM: VisionConfig.markerSizeM,
        width: top.width,
        height: top.height,
      );
      expect(ratio * top.width, closeTo(top.f, top.f * 0.02));
    });

    test('zemin düzlemi: öteleme ve dönüş doğru ölçülüyor', () {
      final scene = SyntheticScene();
      final tracker = RobotTracker(
        fxPerWidth: scene.f / scene.width,
        settings: const VisionSettings(markerReversed: false), // sahnede marker düz
      );
      final rng = math.Random(7);
      // Düzlem kestirimi için robot birkaç saniye dolaşır.
      for (var i = 0; i < 60; i++) {
        final x = (rng.nextDouble() - 0.5) * 0.4, y = 0.5 + rng.nextDouble() * 0.4;
        final img = scene.render(id: 0, x: x, y: y, headingDeg: rng.nextDouble() * 360, noise: 4, rng: rng);
        tracker.onFrame(Duration(milliseconds: i * 100), detector.detect(img), scene.width, scene.height);
      }
      expect(tracker.plane.plane, isNotNull);

      GroundPose at(double x, double y, double h) {
        final img = scene.render(id: 0, x: x, y: y, headingDeg: h, noise: 4, rng: rng);
        tracker.onFrame(const Duration(seconds: 10), detector.detect(img), scene.width, scene.height);
        return tracker.robotGround!;
      }

      final a = at(0, 0.6, 0);
      final b = at(0, 0.7, 0); // 10 cm ileri
      expect(b.y - a.y, closeTo(0.10, 0.015));
      expect((b.x - a.x).abs(), lessThan(0.01));
      final c = at(0.1, 0.6, 0); // 10 cm sağa
      expect(c.x - a.x, closeTo(0.10, 0.015));
      for (final h in [30.0, -60.0, 135.0]) {
        final d = at(0, 0.6, h);
        expect(d.yaw * 180 / math.pi, closeTo(h, 3), reason: 'yön $h°');
      }
    });
  });

  group('1 Hz hareket kararı (uçtan uca)', () {
    final scene = SyntheticScene();
    /// 10 Hz kare, 1,2 s boyunca; robot durumu zamana göre fonksiyonla verilir.
    MotionDecision run((double, double, double) Function(double t) robot, {int seed = 1}) {
      final rng = math.Random(seed);
      final tracker = RobotTracker(
        fxPerWidth: scene.f / scene.width,
        settings: const VisionSettings(markerReversed: false), // sahnede marker düz
      );
      // Önce 2 s: robot başlangıç noktasında dengede (düzlem kestirimi oluşur).
      final (x0, y0, h0) = robot(0);
      for (var i = 0; i < 20; i++) {
        final img = scene.render(id: 0, x: x0, y: y0, headingDeg: h0, noise: 4, rng: rng);
        tracker.onFrame(Duration(milliseconds: i * 100), detector.detect(img), scene.width, scene.height);
      }
      const start = Duration(seconds: 2);
      for (var i = 0; i <= 12; i++) {
        final t = i / 10;
        final (x, y, h) = robot(t);
        final img = scene.render(id: 0, x: x, y: y, headingDeg: h, noise: 4, rng: rng);
        tracker.onFrame(start + Duration(milliseconds: (t * 1000).round()), detector.detect(img), scene.width, scene.height);
      }
      return tracker.decide(start + const Duration(milliseconds: 1200));
    }

    test('ileri gidiyor (15 cm/s, robot 20° dönük)', () {
      const h = 20.0;
      final d = run((t) {
        final s = 0.15 * t;
        return (-math.sin(h * math.pi / 180) * s, 0.6 + math.cos(h * math.pi / 180) * s, h);
      });
      expect(d.state, MotionState.moving);
      expect(d.direction, MotionDirection.forward);
      expect(d.speedMps, closeTo(0.15, 0.04));
    });

    test('uzakta (1 cm marker ~14 px) ileri gidiyor', () {
      final d = run((t) => (-0.15, 0.72 + 0.1 * t, 0.0), seed: 5);
      expect(d.state, MotionState.moving);
      expect(d.direction, MotionDirection.forward);
      expect(d.speedMps, closeTo(0.10, 0.04));
    });

    test('geri gidiyor', () {
      final d = run((t) => (0.0, 0.75 - 0.12 * t, 0.0));
      expect(d.state, MotionState.moving);
      expect(d.direction, MotionDirection.backward);
    });

    test('sola dönüyor (45°/s)', () {
      final d = run((t) => (0.0, 0.65, 45 * t));
      expect(d.state, MotionState.turning);
      expect(d.direction, MotionDirection.left);
      expect(d.angularDps, closeTo(45, 8));
    });

    test('sağa dönüyor (−40°/s)', () {
      final d = run((t) => (0.05, 0.65, -40 * t));
      expect(d.state, MotionState.turning);
      expect(d.direction, MotionDirection.right);
    });

    test('dengede: ±1 cm ve ±3° titreşim hareket sayılmıyor', () {
      final d = run((t) => (0.0, 0.65 + 0.01 * math.sin(2 * math.pi * 2.3 * t), 3 * math.sin(2 * math.pi * 1.7 * t)));
      expect(d.state, MotionState.balancing);
      expect(d.direction, MotionDirection.none);
    });

    test('marker görünmüyorsa belirsiz', () {
      final analyzer = MotionAnalyzer();
      expect(analyzer.evaluate(const Duration(seconds: 2)).state, MotionState.unknown);
    });
  });
}
