import 'package:cdtp_robot_app/test_engine/evaluators.dart';
import 'package:cdtp_robot_app/test_engine/test_trace.dart';
import 'package:cdtp_robot_app/vision/charge_light.dart';
import 'package:flutter_test/flutter_test.dart' hide Evaluation;

const blue = ChargeLight.blue, red = ChargeLight.red, none = ChargeLight.none;

Duration s(double v) => Duration(microseconds: (v * 1e6).round());

/// (renk, süre s) parçalarından 10 Hz ışık kaydı.
(List<LightSample>, double) lights(List<(ChargeLight, double)> parts, {double from = 0}) {
  final out = <LightSample>[];
  var t = from;
  for (final (c, len) in parts) {
    for (var i = 0; i < (len * 10).round(); i++, t += 0.1) {
      out.add(LightSample(t: s(t), light: c));
    }
  }
  return (out, t);
}

(Evaluation, EndReason?) run(SubTest task, List<(ChargeLight, double)> parts) {
  final (l, end) = lights(parts);
  final trace = TestTrace(task: task, lights: l);
  return (evaluate(trace, s(end)), checkAutoEnd(trace, s(end)));
}

CommandSample cmd(double t, {int code = 1, String source = 'glove', bool applied = true}) =>
    CommandSample(t: s(t), code: code, label: 'k', source: source, applied: applied);

void main() {
  group('Ö3.3 şarj başlangıcı', () {
    test('mavi → kırmızı GEÇTİ, test kendiliğinden biter', () {
      final (e, end) = run(SubTest.o3ChargeStart, [(blue, 3), (red, 2.5)]);
      expect(e.pass, isTrue);
      expect(end, EndReason.chargeConfirmed);
      // Kameranın göremediği şeyler geçti sayılmaz, "ölçülmedi" yazılır.
      expect(e.notMeasured.map((c) => c.id), containsAll(['autonomous_docking', 'dock_to_charge']));
    });
    test('baştan kırmızı, hiç kırmızı olmayan ve anlık kırmızı KALDI', () {
      for (final p in [
        [(red, 5.0)],
        [(blue, 5.0)],
        [(blue, 3.0), (red, 0.3), (blue, 3.0)],
        [(none, 5.0)],
        <(ChargeLight, double)>[],
      ]) {
        final (e, end) = run(SubTest.o3ChargeStart, p);
        expect(e.pass, isFalse, reason: '$p');
        expect(end, isNull, reason: '$p');
      }
    });
  });

  group('Ö3.4 çekilince söner, gelince yanar', () {
    test('kırmızı → mavi → kırmızı GEÇTİ', () {
      final (e, end) = run(SubTest.o3Reconnect, [(red, 2), (blue, 3), (red, 2.5)]);
      expect(e.pass, isTrue);
      expect(end, EndReason.chargeConfirmed);
    });
    test('sönmezse ya da yeniden yanmazsa KALDI', () {
      expect(run(SubTest.o3Reconnect, [(red, 8)]).$1.pass, isFalse);
      expect(run(SubTest.o3Reconnect, [(red, 2), (blue, 6)]).$1.pass, isFalse);
      expect(run(SubTest.o3Reconnect, [(red, 2), (none, 2), (red, 4)]).$1.pass, isFalse);
    });
  });

  group('Ö5 tam görev', () {
    TestTrace mission({List<CommandSample>? commands, double chargeAt = 20, double tilt = 2, bool charge = true}) {
      final (l, _) = lights([(blue, 2), (charge ? red : blue, 2.5)], from: chargeAt - 2);
      return TestTrace(
        task: SubTest.o5Mission1,
        commands: commands ?? [cmd(2), cmd(3, code: 0)],
        telemetry: [
          for (var i = 0; i < 22; i++)
            TelemetrySample(t: s(i.toDouble()), tiltDeg: tilt, charging: false, batteryPct: 0),
        ],
        lights: l,
      );
    }

    test('eldiven → 5 s bekleme → şarj GEÇTİ', () {
      final t = mission();
      expect(evaluate(t, s(22.5)).pass, isTrue);
      expect(checkAutoEnd(t, s(22.5)), EndReason.chargeConfirmed);
    });
    test('beklemeden geçen, telefonla sürülen, şarj olmayan ve düşen görev KALDI', () {
      bool pass(TestTrace t) => evaluate(t, s(22.5)).pass;
      expect(pass(mission(commands: [cmd(2), cmd(8), cmd(14)])), isFalse); // 6 s arayla: bekleme ~1 s
      expect(pass(mission(commands: [cmd(2), cmd(15, source: 'phone')])), isFalse);
      expect(pass(mission(commands: [])), isFalse);
      expect(pass(mission(charge: false)), isFalse);
      expect(pass(mission(tilt: 60)), isFalse);
    });
    test('süre dolunca biter', () {
      expect(checkAutoEnd(mission(charge: false), s(181)), EndReason.timeout);
    });
  });
}
