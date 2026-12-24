/// Kalibrasyonsuz ölçüm (uygulama.md 6.2): 80 cm yükseklik, 1 cm marker,
/// varsayılan odak uzaklığı. Gerçek odak uzaklığı ve yükseklik varsayılandan
/// farklı olsa da 1 m ve 90° kararı güvenilir olmalı.
library;

import 'dart:io';
import 'dart:math' as math;

import 'package:cdtp_robot_app/ble/fake_robot_link.dart';
import 'package:cdtp_robot_app/ble/robot_link.dart';
import 'package:cdtp_robot_app/protocol/robot_protocol.dart';
import 'package:cdtp_robot_app/records/record_store.dart';
import 'package:cdtp_robot_app/test_engine/test_runner.dart';
import 'package:cdtp_robot_app/test_engine/test_trace.dart';
import 'package:cdtp_robot_app/vision/aruco_detector.dart';
import 'package:cdtp_robot_app/vision/camera_session.dart';
import 'package:cdtp_robot_app/vision/motion_analyzer.dart';
import 'package:cdtp_robot_app/vision/robot_tracker.dart';
import 'package:cdtp_robot_app/vision/vision_config.dart';
import 'package:cdtp_robot_app/vision/vision_pipeline.dart';
import 'package:cdtp_robot_app/vision/vision_settings.dart';
import 'package:flutter_test/flutter_test.dart';

import 'synthetic_scene.dart';

class _NoDiskStore extends RecordStore {
  _NoDiskStore() : super(Directory('/nonexistent'));
  final reports = <Map<String, Object?>>[];

  @override
  Future<RecordSummary> write({
    required Map<String, Object?> report,
    required List<Map<String, Object?>> events,
    File? video,
    DateTime? now,
  }) async {
    reports.add(report);
    return RecordSummary(testId: 'T${reports.length}', dir: root, report: report.cast<String, dynamic>());
  }

  @override
  Future<List<RecordSummary>> list() async => const [];
}

/// Telefon dik tutulur (1080×1920), uzun kenar robotun gidiş yönünde.
/// [tilt]: düşeyden gidiş yönüne eğim (0 = tam aşağı).
SyntheticScene phone({double fx = 0.76, double height = 0.8, double tilt = 0, double markerCm = 1}) => SyntheticScene(
  width: 1080,
  height: 1920,
  f: fx * 1920,
  cameraHeight: height,
  tiltDeg: 90 - tilt,
  markerSize: markerCm / 100,
);

void main() {
  final detector = ArucoDetector();

  /// Alt testi gerçek TestRunner ile baştan sona koşar. Robot [y0]'dan başlar,
  /// komuttan 0,4 s sonra [distance] m gider ya da [turnDeg] döner, denge
  /// titremesi (±4 mm, ±1,5°) vardır. Marker robota TERS takılıdır.
  Future<(bool, Map<String, Criterion>, double height)> runTask(
    WidgetTester tester,
    SubTest task,
    SyntheticScene scene, {
    required double y0,
    double distance = 0,
    double turnDeg = 0,
    VisionSettings settings = const VisionSettings(),
    int seed = 1,
  }) async {
    final rng = math.Random(seed);
    final link = FakeRobotLink(poweredOn: true);
    final vision = VisionPipeline()..tracker.settings = settings;
    final camera = CameraSession(vision);
    final store = _NoDiskStore();
    final runner = TestRunner(store: () async => store);
    link.connect(const FoundDevice(id: FakeRobotLink.fakeId, name: 'sim', rssi: -40, isRobot: true));
    await tester.pump(const Duration(milliseconds: 500));
    runner.start(task: task, link: link, camera: camera);
    await tester.pump();

    Duration? cmdAt;
    link.cmdEvents.listen((e) {
      if (e.event.command?.isMotion ?? false) cmdAt = link.now;
    });
    var gloveSent = false;
    const dt = Duration(milliseconds: 100);
    for (var i = 0; i < 250 && runner.phase == RunPhase.running; i++) {
      if (!task.autoDrive && !gloveSent && runner.elapsed > const Duration(seconds: 2)) {
        gloveSent = true;
        link.simulateGloveCommand(RobotCommand.fromCode(task.commandCode!)!);
        link.simulateGloveCommand(RobotCommand.stop); // el hemen düzeldi
      }
      final since = cmdAt == null ? 0.0 : math.max(0.0, (link.now - cmdAt!).inMilliseconds / 1000 - 0.4);
      final moved = distance.sign * math.min(distance.abs(), since * 0.25);
      final turned = turnDeg.sign * math.min(turnDeg.abs(), since * 40);
      final found = scene.detectStrip(
        detector,
        id: settings.robotId,
        x: 0.03 + 0.004 * math.sin(i * 0.7),
        y: y0 + moved + 0.004 * math.cos(i * 0.5),
        // Robotun önü +y; marker ters olduğu için 180° dönük durur.
        headingDeg: (settings.markerReversed ? 180 : 0) + turned + 1.5 * math.sin(i * 0.9),
        rng: rng,
      );
      vision.debugAddMarkers(found, scene.width, scene.height);
      await tester.pump(dt);
    }
    await tester.pump(const Duration(milliseconds: 200));
    expect(runner.phase, RunPhase.done);
    final result = runner.result!;
    final height = (store.reports.single['vision'] as Map)['estimated_height_cm'] as double;
    runner.dispose();
    camera.dispose();
    vision.dispose();
    await link.disconnect();
    link.dispose();
    await tester.pump(const Duration(seconds: 1));
    return (result.pass, {for (final c in result.criteria) c.id: c}, height);
  }

  String why(Map<String, Criterion> c) => c.values.map((v) => '${v.id}: ${v.measured}').join(', ');

  group('80 cm, 1 cm marker, kalibrasyonsuz, marker ters', () {
    // (gerçek fx/uzun kenar, yükseklik, eğim, başlangıç y): 1 m'nin sığdığı düzenler.
    for (final (fx, h, tilt, y0) in [
      (0.69, 0.80, 0.0, -0.50), // 24 mm eşdeğeri
      (0.76, 0.80, 0.0, -0.49),
      (0.76, 0.80, 10.0, -0.32),
      (0.81, 0.85, 5.0, -0.40), // 28 mm eşdeğeri, 85 cm
      (0.76, 0.90, 0.0, -0.50), // yükseklik 10 cm yanlış
    ]) {
      testWidgets('1 m ileri: fx $fx, ${(h * 100).round()} cm, eğim $tilt°', (tester) async {
        final (pass, c, _) = await runTask(
          tester,
          SubTest.o1Forward,
          phone(fx: fx, height: h, tilt: tilt),
          y0: y0,
          distance: 0.98,
        );
        expect(pass, isTrue, reason: why(c));
        expect(c['distance']!.value!, closeTo(0.98, 0.03));
        // ignore: avoid_print
        print('  ölçülen ${c['distance']!.value!.toStringAsFixed(3)} m (gerçek 0,980)');
      });
    }

    testWidgets('1 m geri doğru sınıflanır', (tester) async {
      final (pass, c, _) = await runTask(tester, SubTest.o1Backward, phone(), y0: 0.49, distance: -0.98);
      expect(pass, isTrue, reason: why(c));
      expect(c['direction']!.measured, startsWith('Geri'));
    });

    testWidgets('180° düzeltmesi kapalıyken aynı ileri hareket "geri" görünür', (tester) async {
      // Marker fiziksel olarak ters ama ayar kapalı: düzeltmenin gerçekten iş yaptığını gösterir.
      final scene = phone();
      final tracker = RobotTracker(settings: const VisionSettings(markerReversed: false));
      final rng = math.Random(2);
      for (var i = 0; i < 20; i++) {
        final m = scene.detectStrip(detector, id: 0, x: 0, y: 0.02 * i, headingDeg: 180, rng: rng);
        tracker.onFrame(Duration(milliseconds: 100 * i), m, scene.width, scene.height);
      }
      expect(tracker.decide(const Duration(milliseconds: 1900)).direction, MotionDirection.backward);
    });

    for (final (task, sign) in [(SubTest.o2Left, 1.0), (SubTest.o2Right, -1.0)]) {
      testWidgets('${task.title}: 90° geçer; 70° ve 110° kalır; işaret doğru', (tester) async {
        for (final (deg, ok) in [(90.0, true), (78.0, true), (102.0, true), (70.0, false), (110.0, false)]) {
          final (pass, c, _) = await runTask(tester, task, phone(tilt: 10), y0: 0.1, turnDeg: sign * deg);
          expect(pass, ok, reason: '$deg° → ${why(c)}');
          expect(c['amount']!.value!, closeTo(sign * deg, 2.5));
          // ignore: avoid_print
          if (deg == 90) print('  ölçülen ${c['amount']!.value!.toStringAsFixed(1)}° (gerçek ${sign * deg})');
        }
      });
    }

    testWidgets('eldivenle 0,5 m ileri/geri geçer, 0,35 m kalır', (tester) async {
      for (final (task, d, ok) in [
        (SubTest.o2Forward, 0.5, true),
        (SubTest.o2Backward, -0.5, true),
        (SubTest.o2Forward, 0.35, false),
      ]) {
        final (pass, c, _) = await runTask(tester, task, phone(), y0: -d / 2, distance: d);
        expect(pass, ok, reason: why(c));
        expect(c['amount']!.value!, closeTo(d, 0.02));
      }
    });
  });

  testWidgets('karar sınırları: 0,77 ve 1,23 m kalır; 0,83 ve 1,17 m geçer (3 cm marker, 25° eğim)', (tester) async {
    const s = VisionSettings(markerSizeCm: 3, robotId: 7);
    for (final fx in [0.70, 0.81]) {
      for (final (d, ok) in [(0.77, false), (0.83, true), (1.17, true), if (fx < 0.8) (1.23, false)]) {
        final (pass, c, h) = await runTask(
          tester,
          SubTest.o1Forward,
          phone(fx: fx, tilt: 25, markerCm: 3),
          y0: -0.06,
          distance: d,
          settings: s,
        );
        expect(pass, ok, reason: 'fx $fx, $d m → ${why(c)}');
        expect(h, closeTo(80, 10));
      }
    }
  });

  group('okuma sınırı ve ayarlar', () {
    test('1 px bulanıklıkta ${VisionConfig.minReadableSidePx} px marker okunur, 11 px okunmaz', () {
      final rng = math.Random(1);
      int hits(double px) {
        final scene = SyntheticScene(width: 1080, height: 1920, f: px * 80, tiltDeg: 90);
        return [
          for (var i = 0; i < 20; i++)
            ...scene.detectStrip(detector, id: 0, x: 0, y: 0, headingDeg: rng.nextDouble() * 360, rng: rng),
        ].where((m) => m.id == 0).length;
      }

      expect(hits(VisionConfig.minReadableSidePx), greaterThanOrEqualTo(19));
      expect(hits(11), lessThan(10));
    });

    test('yalnız girilen ID izlenir; kutu yalnız istenirse', () {
      final scene = phone();
      final rng = math.Random(4);
      List<DetectedMarker> see(int id, double x) => scene.detectStrip(detector, id: id, x: x, y: 0, rng: rng);
      final both = [...see(0, 0), ...see(1, 0.05), ...see(7, 0.1)];
      expect(both.map((m) => m.id), [0, 1, 7]);

      final vision = VisionPipeline()..debugAddMarkers(both, 1080, 1920);
      expect(vision.markers.map((m) => m.id), [0]);
      expect(vision.tracker.boxMarker, isNull);
      vision.tracker.settings = const VisionSettings(robotId: 7);
      vision.debugAddMarkers(both, 1080, 1920);
      expect(vision.markers.map((m) => m.id), [7]);
      expect(vision.robotVisible, isTrue);
      vision.tracker.settings = const VisionSettings(trackBox: true);
      vision.debugAddMarkers(both, 1080, 1920);
      expect(vision.markers.map((m) => m.id), [0, 1]);
      vision.dispose();
    });

    test('ID doğrulaması', () {
      expect(VisionSettings.parseId(' 49 '), (49, null));
      for (final bad in ['50', '-1', '', 'abc', '3,5']) {
        expect(VisionSettings.parseId(bad).$1, isNull, reason: bad);
      }
      expect(const VisionSettings(robotId: 1, trackBox: true).boxId, isNull); // çakışma
    });
  });
}
