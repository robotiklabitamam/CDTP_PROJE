import 'dart:io';

import 'package:cdtp_robot_app/ble/fake_robot_link.dart';
import 'package:cdtp_robot_app/ble/robot_link.dart';
import 'package:cdtp_robot_app/protocol/robot_protocol.dart';
import 'package:cdtp_robot_app/records/record_store.dart';
import 'package:cdtp_robot_app/test_engine/test_runner.dart';
import 'package:cdtp_robot_app/test_engine/test_trace.dart';
import 'package:cdtp_robot_app/vision/camera_session.dart';
import 'package:cdtp_robot_app/vision/marker_pose.dart';
import 'package:cdtp_robot_app/vision/vision_pipeline.dart';
import 'package:flutter_test/flutter_test.dart';

/// Dosyaya yazmayan kayıt deposu (sahte zamanlı testte gerçek G/Ç kullanılamaz).
class _MemoryStore extends RecordStore {
  _MemoryStore() : super(Directory('/nonexistent'));

  final written = <Map<String, Object?>>[];

  @override
  Future<RecordSummary> write({
    required Map<String, Object?> report,
    required List<Map<String, Object?>> events,
    File? video,
    DateTime? now,
  }) async {
    written.add(report);
    return RecordSummary(testId: 'T${written.length}', dir: root, report: report.cast<String, dynamic>());
  }

  @override
  Future<List<RecordSummary>> list() async => [
        for (var i = written.length - 1; i >= 0; i--)
          RecordSummary(testId: 'T${i + 1}', dir: root, report: written[i].cast<String, dynamic>()),
      ];
}

/// Simülasyon robotu: telefondan gelen İLERİ/GERİ ile [speed] m/s gider,
/// DUR ile [overshoot] kadar kayıp durur. Kamera karesi 15 Hz.
class _SimRobot {
  _SimRobot(this.link, this.vision, {this.responds = true}) {
    link.cmdEvents.listen((e) {
      if (!responds) return;
      final c = e.event.command;
      if (c == RobotCommand.forward) dir = 1;
      if (c == RobotCommand.backward) dir = -1;
      if (c == RobotCommand.stop && dir != 0) {
        y += dir * overshoot;
        dir = 0;
      }
    });
  }

  final RobotLink link;
  final VisionPipeline vision;
  static const speed = 0.25;
  static const overshoot = 0.04;
  final bool responds;
  int dir = 0;
  double y = 1.0;

  Future<void> run(WidgetTester tester, Duration total, {bool Function()? until}) async {
    const dt = Duration(microseconds: 66667);
    var t = Duration.zero;
    while (t < total && !(until?.call() ?? false)) {
      y += dir * speed * dt.inMicroseconds / 1e6;
      vision.debugAddFrame(FrameObservation(
        t: vision.now,
        robotVisible: true,
        ground: GroundPose(0, y, 0),
        boxVisible: true,
        boxRel: (x: 0.0, y: -0.02),
      ));
      await tester.pump(dt);
      t += dt;
    }
  }
}

void main() {
  late FakeRobotLink link;
  late VisionPipeline vision;
  late CameraSession camera;
  late _MemoryStore store;
  late TestRunner runner;

  Future<void> setUpWorld(WidgetTester tester) async {
    link = FakeRobotLink();
    vision = VisionPipeline();
    camera = CameraSession(vision);
    store = _MemoryStore();
    runner = TestRunner(store: () async => store);
    link.connect(const FoundDevice(id: FakeRobotLink.fakeId, name: 'sim', rssi: -40, isRobot: true));
    await tester.pump(const Duration(milliseconds: 500));
    expect(link.isConnected, isTrue);
  }

  Future<void> tearDownWorld(WidgetTester tester) async {
    runner.dispose();
    camera.dispose();
    vision.dispose();
    await link.disconnect();
    link.dispose();
    await tester.pump(const Duration(seconds: 1));
  }

  testWidgets('Ö1.2: uygulama İLERİ gönderir, ~1 m\'de DUR verir, robot durunca GEÇTİ', (tester) async {
    await setUpWorld(tester);
    final robot = _SimRobot(link, vision);
    runner.start(task: SubTest.o1Forward, link: link, camera: camera);
    await tester.pump();
    expect(runner.phase, RunPhase.running);

    await robot.run(tester, const Duration(seconds: 20), until: () => runner.phase == RunPhase.done);
    await tester.pump(const Duration(milliseconds: 200));

    expect(runner.phase, RunPhase.done);
    expect(runner.endReason, EndReason.robotStopped);
    final r = runner.result!;
    expect(r.pass, isTrue, reason: r.criteria.map((c) => '${c.id}:${c.measured}').join(', '));
    expect(robot.y, closeTo(2.0, 0.08)); // 1 m gidildi

    final cmds = [for (final e in link.commandLog.reversed) e.command];
    expect(cmds, [RobotCommand.forward, RobotCommand.stop]);
    final report = store.written.single;
    expect(report['manual_command_used'], isFalse); // otomatik sürüş elle komut sayılmaz
    expect(report['points'], 5);
    expect((report['auto_drive'] as Map)['log'], hasLength(2));
    expect(link.testMode, isFalse);
    await tearDownWorld(tester);
  });

  testWidgets('Ö1.3: GERİ sürer; robot komuta tepki vermezse DUR gönderilir ve KALDI', (tester) async {
    await setUpWorld(tester);
    final robot = _SimRobot(link, vision, responds: false);
    runner.start(task: SubTest.o1Backward, link: link, camera: camera);
    await tester.pump();
    await robot.run(tester, const Duration(seconds: 20), until: () => runner.phase == RunPhase.done);
    await tester.pump(const Duration(milliseconds: 200));

    expect(runner.endReason, EndReason.autoDriveFailed);
    expect(runner.result!.pass, isFalse);
    expect(store.written.single['points'], 0);
    expect(link.commandLog.first.command, RobotCommand.stop); // robot yine de durduruldu
    expect(link.commandLog.last.command, RobotCommand.backward);
    await tearDownWorld(tester);
  });

  testWidgets('elle Testi Bitir: sürüş sürüyorsa önce DUR gönderilir', (tester) async {
    await setUpWorld(tester);
    final robot = _SimRobot(link, vision);
    runner.start(task: SubTest.o1Forward, link: link, camera: camera);
    await tester.pump();
    await robot.run(tester, const Duration(seconds: 4)); // komut gitti, robot yolda
    expect(robot.dir, 1);
    runner.finish();
    await robot.run(tester, const Duration(seconds: 1));
    expect(robot.dir, 0);
    expect(link.commandLog.first.command, RobotCommand.stop);
    expect(runner.result!.pass, isFalse); // mesafe eksik, 3 s durma yok
    await tearDownWorld(tester);
  });
}
