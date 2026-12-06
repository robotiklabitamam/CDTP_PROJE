import 'dart:math' as math;

import 'package:cdtp_robot_app/test_engine/evaluators.dart';
import 'package:cdtp_robot_app/test_engine/test_trace.dart';
import 'package:flutter_test/flutter_test.dart' hide Evaluation;

/// Sentetik ölçüm dizisi üretir: 15 Hz kare, 1 Hz telemetri.
///
/// [pose]: t (s) → (x, y, yaw) ya da null (robot görünmüyor).
/// [box]: t → kutunun robota göre konumu ya da null (kutu görünmüyor).
TestTrace synth(
  TestTask task, {
  required double seconds,
  required (double, double, double)? Function(double t) pose,
  (double, double)? Function(double t)? box,
  double Function(double t)? tilt,
  List<CommandSample> commands = const [],
  ExpectedDirection? direction,
}) {
  final trace = TestTrace(task: task, expectedDirection: direction, commands: [...commands]);
  final frames = (seconds * 15).floor();
  for (var i = 1; i <= frames; i++) {
    final t = i / 15;
    // ±4 mm, ±1,5° denge titreşimi.
    final jx = 0.004 * math.sin(t * 7.3), jy = 0.004 * math.cos(t * 5.1), jw = 0.026 * math.sin(t * 3.7);
    final p = pose(t);
    final b = p == null ? null : (box ?? (_) => (0.0, -0.02))(t);
    trace.poses.add(PoseSample(
      t: _d(t),
      robotVisible: p != null,
      x: p == null ? null : p.$1 + jx,
      y: p == null ? null : p.$2 + jy,
      yaw: p == null ? null : p.$3 + jw,
      boxVisible: b != null,
      boxRelX: b == null ? null : b.$1 + jy / 2,
      boxRelY: b == null ? null : b.$2 + jx / 2,
    ));
  }
  for (var s = 0.5; s <= seconds; s += 1) {
    trace.telemetry.add(TelemetrySample(
      t: _d(s),
      tiltDeg: (tilt ?? (t) => 3 * math.sin(t / 4))(s),
      charging: false,
      batteryPct: 80,
    ));
  }
  return trace;
}

Duration _d(double s) => Duration(microseconds: (s * 1e6).round());

CommandSample cmd(double t, {int code = 0x01, String source = 'glove'}) => CommandSample(
      t: _d(t),
      code: code,
      label: 'İLERİ',
      source: source,
      applied: true,
      gloveLatencyMs: source == 'glove' ? 150 : null,
    );

Criterion crit(Evaluation e, String id) => e.criteria.firstWhere((c) => c.id == id);

/// Hasta robotu senaryosu (B): [cmdAt]'ta komut, [delay] sonra [speed] ile
/// ileri (+y, yaw = 0) [distance] metre gider ve durur.
(double, double, double) Function(double) drive({
  double cmdAt = 2,
  double delay = 0.5,
  double distance = 1.0,
  double speed = 0.25,
  double sign = 1,
}) {
  final start = cmdAt + delay;
  return (t) {
    final moved = t < start ? 0.0 : math.min(distance, (t - start) * speed);
    return (0.0, 1.0 + sign * moved, 0.0);
  };
}

double stopTime({double cmdAt = 2, double delay = 0.5, double distance = 1.0, double speed = 0.25}) =>
    cmdAt + delay + distance / speed;

void main() {
  group('A · Statik Denge', () {
    TestTrace balance({double seconds = 30, double Function(double)? tilt, double drift = 0}) => synth(
          TestTask.staticBalance,
          seconds: seconds,
          pose: (t) => (drift * t / seconds, 1.2, 0.3),
          tilt: tilt,
        );

    test('30 s yerinde duruyor → GEÇTİ', () {
      final e = evaluate(balance(), const Duration(seconds: 30));
      expect(e.pass, isTrue, reason: e.criteria.map((c) => '${c.id}:${c.measured}').join(', '));
      expect(crit(e, 'displacement').value! < 0.02, isTrue);
    });

    test('±2 s tolerans: 28,0 s geçer, 27,9 s kalır', () {
      expect(crit(evaluate(balance(seconds: 28), const Duration(seconds: 28)), 'duration').pass, isTrue);
      expect(
        crit(evaluate(balance(seconds: 27.9), const Duration(milliseconds: 27900)), 'duration').pass,
        isFalse,
      );
    });

    test('9 cm kayma geçer, 11 cm kayma kalır', () {
      expect(evaluate(balance(drift: 0.09), const Duration(seconds: 30)).pass, isTrue);
      final e = evaluate(balance(drift: 0.11), const Duration(seconds: 30));
      expect(e.pass, isFalse);
      expect(crit(e, 'displacement').pass, isFalse);
    });

    test('|eğim| 15° ve üstü kalır', () {
      final e = evaluate(balance(tilt: (t) => t > 10 && t < 12 ? -15.5 : 2), const Duration(seconds: 30));
      expect(crit(e, 'tilt').pass, isFalse);
      expect(e.pass, isFalse);
    });

    test('marker 1,5 s kaybolursa kalır; 0,5 s kayıp sorun değil', () {
      TestTrace withGap(double gap) => synth(
            TestTask.staticBalance,
            seconds: 30,
            pose: (t) => t > 10 && t < 10 + gap ? null : (0, 1.2, 0),
          );
      expect(evaluate(withGap(0.5), const Duration(seconds: 30)).pass, isTrue);
      final e = evaluate(withGap(1.5), const Duration(seconds: 30));
      expect(crit(e, 'marker_visible').pass, isFalse);
      expect(checkAutoEnd(withGap(1.5), const Duration(seconds: 12)), isNull); // kayıp kapandı
    });

    test('kutu düşerse kalır (6 cm kayma ya da 1 s+ görünmeme)', () {
      final slid = synth(TestTask.staticBalance, seconds: 30, pose: (_) => (0, 1.2, 0),
          box: (t) => t < 15 ? (0, -0.02) : (0.06, -0.02));
      expect(crit(evaluate(slid, const Duration(seconds: 30)), 'box_on_robot').pass, isFalse);

      final gone = synth(TestTask.staticBalance, seconds: 30, pose: (_) => (0, 1.2, 0),
          box: (t) => t < 15 ? (0, -0.02) : null);
      expect(crit(evaluate(gone, const Duration(seconds: 30)), 'box_on_robot').pass, isFalse);
      expect(checkAutoEnd(gone, const Duration(seconds: 17)), EndReason.boxDropped);

      final ok = synth(TestTask.staticBalance, seconds: 30, pose: (_) => (0, 1.2, 0),
          box: (t) => t < 15 ? (0, -0.02) : (0.03, -0.02));
      expect(crit(evaluate(ok, const Duration(seconds: 30)), 'box_on_robot').pass, isTrue);
    });

    test('kutu hiç görülmediyse kalır', () {
      final none = synth(TestTask.staticBalance, seconds: 30, pose: (_) => (0, 1.2, 0), box: (_) => null);
      expect(crit(evaluate(none, const Duration(seconds: 30)), 'box_on_robot').pass, isFalse);
    });

    test('otomatik bitiş: 30 s dolunca, düşmede ve marker kaybında', () {
      final t = balance();
      expect(checkAutoEnd(t, const Duration(seconds: 29)), isNull);
      expect(checkAutoEnd(t, const Duration(seconds: 30)), EndReason.durationReached);

      final fall = balance(tilt: (t) => t > 5 ? 50 : 0);
      expect(checkAutoEnd(fall, const Duration(seconds: 7)), EndReason.fall);

      final lost = synth(TestTask.staticBalance, seconds: 12, pose: (t) => t > 10 ? null : (0, 1.2, 0));
      expect(checkAutoEnd(lost, const Duration(milliseconds: 10900)), isNull);
      expect(checkAutoEnd(lost, const Duration(milliseconds: 11200)), EndReason.markerLost);
    });
  });

  group('B · Robot Yönlendirmesi', () {
    TestTrace guidance({
      double delay = 0.5,
      double distance = 1.0,
      double sign = 1,
      List<CommandSample>? commands,
      ExpectedDirection direction = ExpectedDirection.forward,
      double after = 3.5,
    }) {
      final end = stopTime(delay: delay, distance: distance) + after;
      return synth(
        TestTask.guidance,
        seconds: end,
        pose: drive(delay: delay, distance: distance, sign: sign),
        commands: commands ?? [cmd(2)],
        direction: direction,
      );
    }

    Duration endOf(TestTrace t) => t.poses.last.t;

    test('komuttan 0,5 s sonra ileri 1,0 m gidip duruyor → GEÇTİ', () {
      final t = guidance();
      final e = evaluate(t, endOf(t));
      expect(e.pass, isTrue, reason: e.criteria.map((c) => '${c.id}:${c.measured}').join(', '));
      final r = crit(e, 'reaction').value!;
      expect(r, greaterThan(0.5));
      expect(r, lessThan(0.9));
      expect(crit(e, 'distance').value!, closeTo(1.0, 0.02));
    });

    test('mesafe sınırları: 0,79 ve 1,21 kalır; 0,81 ve 1,19 geçer', () {
      for (final (d, ok) in [(0.79, false), (0.81, true), (1.19, true), (1.21, false)]) {
        final t = guidance(distance: d);
        final e = evaluate(t, endOf(t));
        expect(crit(e, 'distance').pass, ok, reason: '$d m → ${crit(e, 'distance').measured}');
        expect(e.pass, ok);
      }
    });

    test('komuttan sonra 2 s içinde harekete geçmezse kalır', () {
      final slow = guidance(delay: 2.2);
      final e = evaluate(slow, endOf(slow));
      expect(crit(e, 'reaction').pass, isFalse);
      expect(e.pass, isFalse);

      final ok = guidance(delay: 1.5);
      expect(crit(evaluate(ok, endOf(ok)), 'reaction').pass, isTrue);
    });

    test('komut hiç gelmezse kalır', () {
      final t = guidance(commands: []);
      final e = evaluate(t, endOf(t));
      expect(crit(e, 'command_received').pass, isFalse);
      expect(e.pass, isFalse);
    });

    test('komut gelmeden önce hareket ederse kalır', () {
      // Robot 2,5 s'de gitmeye başlıyor ama komut 4 s'de geliyor.
      final t = guidance(commands: [cmd(4)]);
      final e = evaluate(t, endOf(t));
      expect(crit(e, 'no_motion_before_command').pass, isFalse);
      expect(e.pass, isFalse);
    });

    test('komuta tepki vermeyen robot: ikinci komutta hareket yok → kalır', () {
      final t = guidance(commands: [cmd(2), cmd(stopTime() + 1)]);
      final e = evaluate(t, endOf(t));
      expect(crit(e, 'reaction').measured, contains('hareket yok'));
      expect(e.pass, isFalse);
    });

    test('yanlış yön kalır, geri beklenip geri gidince geçer', () {
      final wrong = guidance(sign: -1);
      expect(crit(evaluate(wrong, endOf(wrong)), 'direction').pass, isFalse);

      final back = guidance(sign: -1, direction: ExpectedDirection.backward, commands: [cmd(2, code: 0x02)]);
      expect(evaluate(back, endOf(back)).pass, isTrue);
    });

    test('sonda 3 s durmadan bitirilirse kalır', () {
      final t = guidance(after: 1.5);
      final e = evaluate(t, endOf(t));
      expect(crit(e, 'final_stop').pass, isFalse);
    });

    test('kutu yolda düşerse kalır', () {
      final t = synth(
        TestTask.guidance,
        seconds: stopTime() + 3.5,
        pose: drive(),
        box: (t) => t > 4 ? null : (0, -0.02),
        commands: [cmd(2)],
        direction: ExpectedDirection.forward,
      );
      final e = evaluate(t, endOf(t));
      expect(crit(e, 'box_on_robot').pass, isFalse);
      expect(checkAutoEnd(t, const Duration(milliseconds: 5200)), EndReason.boxDropped);
    });

    test('otomatik bitiş: komut + yol + 3 s durma; öncesinde bitmez', () {
      final t = guidance(after: 6);
      final stop = stopTime();
      expect(checkAutoEnd(t, const Duration(seconds: 1)), isNull); // komut yok
      expect(checkAutoEnd(t, _d(stop - 0.5)), isNull); // hâlâ gidiyor
      expect(checkAutoEnd(t, _d(stop + 1.5)), isNull); // 3 s dolmadı
      expect(checkAutoEnd(t, _d(stop + 3.3)), EndReason.robotStopped);
    });

    test('komut geldi ama robot gitmedi: otomatik bitmez, zaman aşımı', () {
      final t = synth(TestTask.guidance, seconds: 10, pose: (_) => (0, 1, 0), commands: [cmd(2)]);
      expect(checkAutoEnd(t, const Duration(seconds: 10)), isNull);
      expect(checkAutoEnd(t, const Duration(seconds: 120)), EndReason.timeout);
    });
  });
}
