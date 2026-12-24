import 'dart:async';

import 'package:cdtp_robot_app/audio/voice_announcer.dart';
import 'package:cdtp_robot_app/ble/fake_robot_link.dart';
import 'package:cdtp_robot_app/ble/robot_link.dart';
import 'package:cdtp_robot_app/protocol/robot_protocol.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Robottan gelmiş gibi ham olay vermek için.
class _Link extends FakeRobotLink {
  _Link({super.poweredOn});

  void receive(CmdEventPacket p) => onCmdEventBytes(p.encode());
}

class _Speech implements SpeechOutput {
  final said = <String>[];
  var stops = 0;

  /// 'throw': eşzamanlı hata, 'error': gelecekte hata, 'hang': hiç bitmez.
  String? fault;

  @override
  Future<void> speak(String text) {
    said.add(text);
    return switch (fault) {
      'throw' => throw StateError('ses yok'),
      'error' => Future.error(StateError('ses yok')),
      'hang' => Completer<void>().future,
      _ => Future.value(),
    };
  }

  @override
  Future<void> stop() async => stops++;
}

void main() {
  setUp(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
  });

  void run(void Function(FakeAsync a, _Link link, _Speech s, VoiceAnnouncer v) body, {bool poweredOn = true}) {
    fakeAsync((a) {
      final link = _Link(poweredOn: poweredOn);
      final s = _Speech();
      final v = VoiceAnnouncer(output: s)..attach(link);
      link.connect(const FoundDevice(id: FakeRobotLink.fakeId, name: 'sim', rssi: -40, isRobot: true));
      a.elapse(const Duration(milliseconds: 500));
      body(a, link, s, v);
      v.dispose();
      link.dispose();
      a.flushMicrotasks();
    });
  }

  void packet(_Link link, int seq, RobotCommand c, {CommandStatus status = CommandStatus.applied, int ms = 1}) =>
      link.receive(CmdEventPacket(
        cmdSeq: seq,
        cmdCode: c.code,
        source: CommandSource.phone,
        status: status,
        gloveLatencyMs: null,
        robotMs: ms,
      ));

  test('olay → metin; güç komutları söylenmez', () {
    expect({for (final c in RobotCommand.values) c: VoiceAnnouncer.textFor(c)}, {
      RobotCommand.stop: 'Duruyor',
      RobotCommand.forward: 'İleri gidiyor',
      RobotCommand.backward: 'Geri gidiyor',
      RobotCommand.left: 'Sola dönüyor',
      RobotCommand.right: 'Sağa dönüyor',
      RobotCommand.powerOff: null,
      RobotCommand.powerOn: null,
      RobotCommand.restart: null,
    });
  });

  test('düğmeye basınca değil, robot uygulayınca söyler; DUR hemen "Duruyor"', () {
    run((a, link, s, v) {
      link.send(RobotCommand.forward);
      a.elapse(const Duration(milliseconds: 100)); // yazıldı, robotun cevabı daha gelmedi
      expect(s.said, isEmpty);
      a.elapse(const Duration(milliseconds: 100));
      expect(s.said, ['İleri gidiyor']);
      link.send(RobotCommand.stop);
      a.elapse(const Duration(milliseconds: 200));
      expect(s.said, ['İleri gidiyor', 'Duruyor']);
    });
  });

  test('reddedilen (robot kapalı) ve geçersiz komut söylenmez', () {
    run((a, link, s, v) {
      link.send(RobotCommand.forward);
      a.elapse(const Duration(milliseconds: 300));
      expect(link.commandLog.first.status, CommandStatus.rejected);
      packet(link, 90, RobotCommand.left, status: CommandStatus.invalid);
      a.elapse(const Duration(milliseconds: 10));
      expect(s.said, isEmpty);
    }, poweredOn: false);
  });

  test('aynı olay iki kez gelirse bir kez okunur; yeni olay yine okunur', () {
    run((a, link, s, v) {
      packet(link, 91, RobotCommand.right);
      packet(link, 91, RobotCommand.right);
      packet(link, 92, RobotCommand.right, ms: 9000);
      a.elapse(const Duration(milliseconds: 10));
      expect(s.said, ['Sağa dönüyor', 'Sağa dönüyor']);
    });
  });

  test('eldiven: hareket söylenir; el düzelince robot hâlâ giderken "Duruyor" denmez', () {
    run((a, link, s, v) {
      link.simulateGloveCommand(RobotCommand.backward);
      a.elapse(const Duration(milliseconds: 600));
      link.simulateGloveCommand(RobotCommand.stop);
      a.elapse(const Duration(milliseconds: 10));
      expect(s.said, ['Geri gidiyor']);
      a.elapse(RobotCommand.backward.motionTime);
      link.simulateGloveCommand(RobotCommand.stop);
      a.elapse(const Duration(milliseconds: 10));
      expect(s.said, ['Geri gidiyor', 'Duruyor']);
    });
  });

  test('anahtar kapalıyken susar, süren cümle kesilir', () {
    run((a, link, s, v) {
      v.setEnabled(false);
      a.elapse(const Duration(milliseconds: 10));
      expect(s.stops, 1);
      link.send(RobotCommand.left);
      a.elapse(const Duration(milliseconds: 300));
      expect(s.said, isEmpty);
    });
  });

  test('ses hatası ya da takılan ses DUR\'u ve olayları etkilemez', () {
    for (final fault in ['throw', 'error', 'hang']) {
      run((a, link, s, v) {
        s.fault = fault;
        link.send(RobotCommand.forward);
        a.elapse(const Duration(milliseconds: 300));
        CommandLogEntry? stop;
        link.send(RobotCommand.stop).then((e) => stop = e);
        a.elapse(const Duration(milliseconds: 200));
        expect(stop!.error, isNull, reason: fault);
        expect(stop!.writeLatency, const Duration(milliseconds: 60)); // ses yokken de aynı
        expect(link.commandLog.first.status, CommandStatus.applied);
        expect(s.said, ['İleri gidiyor', 'Duruyor']);
      });
    }
  });

  test('bağlantı değişince eski robot dinlenmez', () {
    run((a, link, s, v) {
      final other = _Link();
      v.attach(other);
      packet(link, 95, RobotCommand.forward);
      a.elapse(const Duration(milliseconds: 10));
      expect(s.said, isEmpty);
      packet(other, 1, RobotCommand.left);
      a.elapse(const Duration(milliseconds: 10));
      expect(s.said, ['Sola dönüyor']);
      other.dispose();
    });
  });
}
