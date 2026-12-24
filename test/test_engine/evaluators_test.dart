import 'dart:math' as math;

import 'package:cdtp_robot_app/test_engine/evaluators.dart';
import 'package:cdtp_robot_app/test_engine/test_trace.dart';
import 'package:flutter_test/flutter_test.dart' hide Evaluation;

/// Sentetik ölçüm dizisi üretir: 15 Hz kare, 1 Hz telemetri (t = 0,5; 1,5; …).
///
/// [pose]: t (s) → (x, y, yaw) ya da null (robot görünmüyor).
/// [box]: t → kutunun robota göre konumu ya da null (kutu görünmüyor).
/// [tiltSeq]: verilirse telemetri eğimleri sırayla bunlardır.
TestTrace synth(
  SubTest task, {
  required double seconds,
  required (double, double, double)? Function(double t) pose,
  (double, double)? Function(double t)? box,
  double Function(double t)? tilt,
  List<double>? tiltSeq,
  List<CommandSample> commands = const [],
}) {
  final trace = TestTrace(task: task, commands: [...commands]);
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
  final n = tiltSeq?.length ?? seconds.floor();
  for (var k = 0; k < n; k++) {
    final s = k + 0.5;
    trace.telemetry.add(TelemetrySample(
      t: _d(s),
      tiltDeg: tiltSeq?[k] ?? (tilt ?? (t) => 3 * math.sin(t / 4))(s),
      charging: false,
      batteryPct: 80,
    ));
  }
  return trace;
}

Duration _d(double s) => Duration(microseconds: (s * 1e6).round());

CommandSample cmd(double t, {int code = 0x01, String source = 'glove', bool applied = true}) => CommandSample(
      t: _d(t),
      code: code,
      label: const ['DUR', 'İLERİ', 'GERİ', 'SOLA DÖN', 'SAĞA DÖN'][code],
      source: source,
      applied: applied,
      gloveLatencyMs: source == 'glove' ? 150 : null,
    );

Criterion crit(Evaluation e, String id) => e.criteria.firstWhere((c) => c.id == id);

String why(Evaluation e) => e.criteria.map((c) => '${c.id}:${c.measured}').join(', ');

/// [start]'ta [speed] ile ileri (+y, yaw = 0) [distance] metre gidip durur.
(double, double, double) Function(double) drive({
  double start = 2.5,
  double distance = 1.0,
  double speed = 0.25,
  double sign = 1,
}) =>
    (t) {
      final moved = t < start ? 0.0 : math.min(distance, (t - start) * speed);
      return (0.0, 1.0 + sign * moved, 0.0);
    };

/// [start]'ta [rate] °/s ile [deg] derece döner (+ = sola) ve durur; merkez biraz kayar.
(double, double, double) Function(double) turn({double start = 2.5, double deg = 90, double rate = 60}) => (t) {
      final done = t < start ? 0.0 : math.min(deg.abs(), (t - start) * rate);
      final a = done * deg.sign * math.pi / 180;
      return (0.01 * math.sin(a), 1.0, a);
    };

void main() {
  group('Ö1.1 · 30 s statik denge', () {
    TestTrace balance({double seconds = 30, double Function(double)? tilt, double drift = 0}) => synth(
          SubTest.o1Balance,
          seconds: seconds,
          pose: (t) => (drift * t / seconds, 1.2, 0.3),
          tilt: tilt,
        );

    test('30 s yerinde duruyor → GEÇTİ', () {
      final e = evaluate(balance(), const Duration(seconds: 30));
      expect(e.pass, isTrue, reason: why(e));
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
      expect(crit(e, 'displacement').pass, isFalse);
      expect(e.pass, isFalse);
    });

    test('|eğim| 15° ve üstü kalır', () {
      final e = evaluate(balance(tilt: (t) => t > 10 && t < 12 ? -15.5 : 2), const Duration(seconds: 30));
      expect(crit(e, 'tilt').pass, isFalse);
    });

    test('marker 1,5 s kaybolursa kalır; 0,5 s kayıp sorun değil', () {
      TestTrace withGap(double gap) => synth(
            SubTest.o1Balance,
            seconds: 30,
            pose: (t) => t > 10 && t < 10 + gap ? null : (0, 1.2, 0),
          );
      expect(evaluate(withGap(0.5), const Duration(seconds: 30)).pass, isTrue);
      expect(crit(evaluate(withGap(1.5), const Duration(seconds: 30)), 'marker_visible').pass, isFalse);
    });

    test('kutu düşerse kalır (6 cm kayma ya da 1 s+ görünmeme), 3 cm kayma sorun değil', () {
      TestTrace box((double, double)? Function(double) f) =>
          synth(SubTest.o1Balance, seconds: 30, pose: (_) => (0, 1.2, 0), box: f);
      final d = const Duration(seconds: 30);
      expect(crit(evaluate(box((t) => t < 15 ? (0, -0.02) : (0.06, -0.02)), d), 'box_on_robot').pass, isFalse);
      final gone = box((t) => t < 15 ? (0, -0.02) : null);
      expect(crit(evaluate(gone, d), 'box_on_robot').pass, isFalse);
      expect(checkAutoEnd(gone, const Duration(seconds: 17)), EndReason.boxDropped);
      expect(crit(evaluate(box((t) => t < 15 ? (0, -0.02) : (0.03, -0.02)), d), 'box_on_robot').pass, isTrue);
    });

    test('kutu marker\'ı yoksa: ölçülmedi, geçti sayılmaz ama sonucu da engellemez', () {
      final t = synth(SubTest.o1Balance, seconds: 30, pose: (_) => (0, 1.2, 0), box: (_) => null);
      final e = evaluate(t, const Duration(seconds: 30));
      final c = crit(e, 'box_on_robot');
      expect(c.notMeasured, isTrue);
      expect(c.pass, isFalse);
      expect(c.measured, contains('ölçülmedi'));
      expect(e.pass, isTrue, reason: why(e));
      expect(e.notMeasured, [c]);
      // Kayda null yazılır ve geri okununca yine ölçülmedi olur; eski kayıtlar da okunur.
      expect(c.toJson()['pass'], isNull);
      expect(Criterion.fromJson(c.toJson()).notMeasured, isTrue);
      final old = Criterion.fromJson({...c.toJson(), 'pass': false});
      expect(old.failed, isTrue);
      // Ölçülmeyen kutu, başka bir kriterin kalmasını örtmez.
      final drift = synth(SubTest.o1Balance, seconds: 30, pose: (t) => (0.2 * t / 30, 1.2, 0), box: (_) => null);
      expect(evaluate(drift, const Duration(seconds: 30)).pass, isFalse);
    });

    test('otomatik bitiş: 30 s dolunca, düşmede ve marker kaybında', () {
      final t = balance();
      expect(checkAutoEnd(t, const Duration(seconds: 29)), isNull);
      expect(checkAutoEnd(t, const Duration(seconds: 30)), EndReason.durationReached);
      expect(checkAutoEnd(balance(tilt: (t) => t > 5 ? 50 : 0), const Duration(seconds: 7)), EndReason.fall);
      final lost = synth(SubTest.o1Balance, seconds: 12, pose: (t) => t > 10 ? null : (0, 1.2, 0));
      expect(checkAutoEnd(lost, const Duration(milliseconds: 10900)), isNull);
      expect(checkAutoEnd(lost, const Duration(milliseconds: 11200)), EndReason.markerLost);
    });
  });

  group('Ö1.2 / Ö1.3 · ~1 m ileri / geri + 3 s dur', () {
    TestTrace move(SubTest task, {double distance = 1.0, double sign = 1, double after = 3.5, List<CommandSample>? cmds}) {
      final end = 2.5 + distance / 0.25 + after;
      return synth(task, seconds: end, pose: drive(distance: distance, sign: sign), commands: cmds ?? [cmd(2)]);
    }

    Duration endOf(TestTrace t) => t.poses.last.t;

    test('ileri 1,0 m gidip duruyor → Ö1.2 GEÇTİ', () {
      final t = move(SubTest.o1Forward);
      final e = evaluate(t, endOf(t));
      expect(e.pass, isTrue, reason: why(e));
      expect(crit(e, 'direction').measured, 'İleri');
    });

    test('geri 1,0 m → Ö1.3 GEÇTİ; ileri giderse Ö1.3 KALDI', () {
      final back = move(SubTest.o1Backward, sign: -1, cmds: [cmd(2, code: 2)]);
      expect(evaluate(back, endOf(back)).pass, isTrue, reason: why(evaluate(back, endOf(back))));
      final wrong = move(SubTest.o1Backward);
      expect(crit(evaluate(wrong, endOf(wrong)), 'direction').pass, isFalse);
    });

    test('mesafe ölçülmez: karara girmez, raporda "ölçülmedi" ve sayı yok', () {
      for (final d in [0.5, 1.0, 1.6]) {
        final t = move(SubTest.o1Forward, distance: d);
        final e = evaluate(t, endOf(t));
        final c = crit(e, 'distance');
        expect((c.notMeasured, c.pass, c.value, c.toJson()['pass']), (true, false, null, null));
        expect(e.pass, isTrue, reason: '$d m: ${why(e)}');
        expect(e.notMeasured, contains(c));
        expect(e.measurements.keys, ['reactions']); // yol, konum yazılmaz
        for (final x in e.criteria.where((x) => x.id == 'direction')) {
          expect(x.value, isNull);
          expect(x.measured, 'İleri');
        }
      }
    });

    test('yerinde titreme hareket sayılmaz', () {
      final t = move(SubTest.o1Forward, distance: 0.05);
      final c = crit(evaluate(t, endOf(t)), 'direction');
      expect(c.pass, isFalse);
      expect(c.measured, 'hareket yok');
    });

    test('robot kendisi durmayıp uygulamanın güvenlik DUR\'uyla durduysa kalır', () {
      final t = move(SubTest.o1Forward, cmds: [cmd(2, source: 'phone'), cmd(6, code: 0, source: 'phone')]);
      final e = evaluate(t, endOf(t));
      expect(crit(e, 'final_stop').pass, isFalse);
      expect(e.pass, isFalse);
    });

    test('sonda 3 s durmadan bitirilirse kalır', () {
      final t = move(SubTest.o1Forward, after: 1.5);
      expect(crit(evaluate(t, endOf(t)), 'final_stop').pass, isFalse);
    });

    test('kutu yolda düşerse kalır', () {
      final t = synth(SubTest.o1Forward, seconds: 10, pose: drive(), box: (t) => t > 4 ? null : (0, -0.02));
      expect(crit(evaluate(t, endOf(t)), 'box_on_robot').pass, isFalse);
      expect(checkAutoEnd(t, const Duration(milliseconds: 5200)), EndReason.boxDropped);
    });

    test('otomatik bitiş: yol alıp 3 s durunca; öncesinde bitmez', () {
      final t = move(SubTest.o1Forward, after: 6);
      const stop = 6.5;
      expect(checkAutoEnd(t, const Duration(seconds: 2)), isNull); // henüz gitmedi
      expect(checkAutoEnd(t, _d(stop - 0.5)), isNull); // hâlâ gidiyor
      expect(checkAutoEnd(t, _d(stop + 1.5)), isNull); // 3 s dolmadı
      expect(checkAutoEnd(t, _d(stop + 3.3)), EndReason.robotStopped);
    });
  });

  group('Ö1.4 · ±10° eğimden toparlanma', () {
    TestTrace tilt(List<num> seq) =>
        synth(SubTest.o1TiltRecovery, seconds: seq.length.toDouble(), pose: (_) => (0, 1, 0), tiltSeq: [for (final v in seq) v.toDouble()]);
    Duration endOf(TestTrace t) => _d(t.telemetry.length.toDouble());

    const good = [1.0, 1, 1, 10, 10, 3, 2, 1, 1, 1, -10, -9, -2, 1, 0, 0, 0];

    test('+10° ve −10°, ikisi de ~1 s içinde toparlanıyor → GEÇTİ', () {
      final t = tilt(good);
      final e = evaluate(t, endOf(t));
      expect(e.pass, isTrue, reason: why(e));
      expect(crit(e, 'recovery_plus').value, closeTo(1.0, 0.01));
      expect(crit(e, 'recovery_minus').value, closeTo(1.0, 0.01));
    });

    test('toparlanma 10 s\'den uzun sürerse kalır', () {
      final seq = [1.0, 10, 10, for (var i = 0; i < 11; i++) 6, 2, 2, -10, -10, 1, 1];
      final e = evaluate(tilt(seq), _d(seq.length.toDouble()));
      expect(crit(e, 'recovery_plus').pass, isFalse, reason: crit(e, 'recovery_plus').measured);
      expect(crit(e, 'recovery_minus').pass, isTrue);
      expect(e.pass, isFalse);
    });

    test('yalnız bir yön yapıldıysa kalır (her iki yön birlikte sağlanmalı)', () {
      final e = evaluate(tilt([1, 10, 10, 2, 1, 1, 1]), _d(7));
      expect(crit(e, 'recovery_plus').pass, isTrue);
      expect(crit(e, 'recovery_minus').pass, isFalse);
      expect(e.pass, isFalse);
    });

    test('toparlanırken karşı yöne aşma yeni deneme sayılmaz', () {
      final t = tilt([1, 10, 10, -8, 2, 1, 1, 1, -10, -10, 1, 1, 0]);
      final a = tiltAttempts(t, endOf(t));
      expect(a[-1]!.release, _d(9.5));
      expect(evaluate(t, endOf(t)).pass, isTrue);
    });

    test('düşerse kalır ve test hemen biter', () {
      final t = tilt([1, 10, 10, 30, 60]);
      expect(evaluate(t, endOf(t)).pass, isFalse);
      expect(checkAutoEnd(t, endOf(t)), EndReason.fall);
    });

    test('otomatik bitiş: iki yön ölçülünce', () {
      final t = tilt(good);
      final partial = tilt(good.sublist(0, 11));
      expect(checkAutoEnd(partial, _d(11)), isNull);
      expect(checkAutoEnd(t, endOf(t)), EndReason.recovered);
    });
  });

  group('Ö2 · eldiven komutları', () {
    /// Komut 2 s'de, hareket [reaction] sonra başlar, DUR hareket bitince + 0,3 s.
    TestTrace glove(
      SubTest task, {
      double reaction = 0.5,
      double distance = 0.5,
      double deg = 90,
      double after = 3.5,
      String source = 'glove',
      String stopSource = 'glove',
      bool sendStop = true,
      int? code,
      bool keepMoving = false,
    }) {
      final want = code ?? task.commandCode!;
      final start = 2 + reaction;
      final isTurn = want == 3 || want == 4;
      final moveEnd = start + (isTurn ? deg.abs() / 60 : distance / 0.25);
      final pose = isTurn
          ? turn(start: start, deg: want == 3 ? deg : -deg)
          : drive(start: start, distance: keepMoving ? 5 : distance, sign: want == 2 ? -1 : 1);
      return synth(
        task,
        seconds: moveEnd + 0.3 + after,
        pose: pose,
        commands: [
          cmd(2, code: want, source: source),
          if (sendStop) cmd(moveEnd + 0.3, code: 0, source: stopSource),
        ],
      );
    }

    Duration endOf(TestTrace t) => t.poses.last.t;

    test('dört komut da doğru yapılınca GEÇTİ', () {
      for (final task in [SubTest.o2Forward, SubTest.o2Backward, SubTest.o2Left, SubTest.o2Right]) {
        final t = glove(task);
        final e = evaluate(t, endOf(t));
        expect(e.pass, isTrue, reason: '${task.id}: ${why(e)}');
      }
    });

    test('komut telefondan geldiyse ya da yanlış komutsa kalır', () {
      final phone = glove(SubTest.o2Forward, source: 'phone');
      expect(crit(evaluate(phone, endOf(phone)), 'command').pass, isFalse);
      final wrong = glove(SubTest.o2Forward, code: 2);
      expect(crit(evaluate(wrong, endOf(wrong)), 'command').pass, isFalse);
    });

    test('tepki 2 s\'yi geçerse kalır', () {
      final slow = glove(SubTest.o2Left, reaction: 2.3);
      final e = evaluate(slow, endOf(slow));
      expect(crit(e, 'reaction').pass, isFalse, reason: crit(e, 'reaction').measured);
      final ok = glove(SubTest.o2Left, reaction: 1.4);
      expect(crit(evaluate(ok, endOf(ok)), 'reaction').pass, isTrue);
    });

    test('mesafe ve dönüş açısı ölçülmez; yön doğruysa geçer, tersse ya da hareket yoksa kalır', () {
      for (final d in [0.3, 0.5, 0.8]) {
        final t = glove(SubTest.o2Forward, distance: d);
        final e = evaluate(t, endOf(t));
        expect(e.pass, isTrue, reason: '$d m: ${why(e)}');
        expect(crit(e, 'amount').notMeasured, isTrue);
        expect(crit(e, 'amount').value, isNull);
      }
      // 180°'yi aşan dönüşte de yön doğru (sağa) okunur.
      for (final deg in [60.0, 90.0, 220.0]) {
        final t = glove(SubTest.o2Right, deg: deg);
        final e = evaluate(t, endOf(t));
        expect(crit(e, 'direction').measured, 'Sağa', reason: '$deg');
        expect(crit(e, 'direction').pass, isTrue);
        expect(crit(e, 'amount').notMeasured, isTrue);
      }
      final opposite = glove(SubTest.o2Right, code: 3); // sola döndü
      expect(crit(evaluate(opposite, endOf(opposite)), 'direction').pass, isFalse);
      final little = glove(SubTest.o2Right, deg: 12);
      expect(crit(evaluate(little, endOf(little)), 'direction').measured, 'hareket yok');
    });

    test('DUR gelmezse, telefondan gelirse ya da robot durmazsa kalır', () {
      final none = glove(SubTest.o2Forward, sendStop: false);
      expect(crit(evaluate(none, endOf(none)), 'stop').pass, isFalse);
      final phone = glove(SubTest.o2Forward, stopSource: 'phone');
      expect(crit(evaluate(phone, endOf(phone)), 'stop').pass, isFalse);
      final runaway = glove(SubTest.o2Forward, keepMoving: true);
      final e = evaluate(runaway, endOf(runaway));
      expect(crit(e, 'stop').pass, isFalse);
      expect(e.pass, isFalse);
    });

    test('el hemen düzelir (DUR hareket sürerken gelir), robot 0,5 m\'yi tamamlayıp durur → GEÇTİ', () {
      for (final task in [SubTest.o2Forward, SubTest.o2Left]) {
        final turning = task == SubTest.o2Left;
        final t = synth(
          task,
          seconds: 8,
          pose: turning ? turn(start: 2.8) : drive(start: 2.8, distance: 0.5, speed: 0.2),
          commands: [cmd(2, code: task.commandCode!), cmd(2.4, code: 0)],
        );
        // Tepkiden önce ve yoldayken test bitmez.
        for (final s in [2.6, 3.5, 4.0]) {
          expect(checkAutoEnd(t, _d(s)), isNull, reason: '${task.id} $s s');
        }
        final endAt = [for (var s = 4.0; s < 8; s += 0.1) s].firstWhere((s) => checkAutoEnd(t, _d(s)) != null);
        expect(checkAutoEnd(t, _d(endAt)), EndReason.robotStopped);
        final cut = TestTrace(
          task: task,
          poses: [for (final p in t.poses) if (p.t <= _d(endAt)) p],
          telemetry: t.telemetry,
          commands: t.commands,
        );
        final e = evaluate(cut, _d(endAt));
        expect(e.pass, isTrue, reason: '${task.id} $endAt s: ${why(e)}');
      }
    });

    test('hareket komuttan 10 s sonra hâlâ sürüyorduysa "geç durdu"', () {
      final t = synth(
        SubTest.o2Forward,
        seconds: 16,
        pose: drive(start: 2.5, distance: 0.5, speed: 0.045),
        commands: [cmd(2), cmd(2.4, code: 0)],
      );
      final e = evaluate(t, endOf(t));
      expect(crit(e, 'direction').pass, isTrue);
      expect(crit(e, 'stop').pass, isFalse, reason: why(e));
    });

    test('otomatik bitiş: DUR\'dan sonra robot durunca', () {
      final t = glove(SubTest.o2Forward, after: 5);
      const stopAt = 2 + 0.5 + 2 + 0.3; // DUR anı
      expect(checkAutoEnd(t, _d(stopAt + 0.8)), isNull);
      expect(checkAutoEnd(t, _d(stopAt + 1.2)), EndReason.robotStopped);
      final noStop = glove(SubTest.o2Forward, sendStop: false, after: 10);
      expect(checkAutoEnd(noStop, endOf(noStop)), isNull);
      expect(checkAutoEnd(noStop, const Duration(seconds: 60)), EndReason.timeout);
    });
  });
}
