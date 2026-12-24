import 'package:cdtp_robot_app/ble/fake_robot_link.dart';
import 'package:cdtp_robot_app/ble/robot_link.dart';
import 'package:cdtp_robot_app/protocol/robot_protocol.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  FakeRobotLink scanAndConnect(FakeAsync async, {bool poweredOn = true}) {
    final link = FakeRobotLink(poweredOn: poweredOn);
    link.startScan();
    async.elapse(const Duration(seconds: 2));
    expect(link.scanning, isFalse);
    expect(link.foundDevices, hasLength(1));
    link.connect(link.foundDevices.first);
    async.elapse(const Duration(milliseconds: 500));
    return link;
  }

  test('tarama → bağlanma → telemetri → bağlı', () {
    fakeAsync((async) {
      final link = FakeRobotLink();
      expect(link.status, LinkStatus.idle);
      expect(link.isStale, isTrue);
      link.startScan();
      expect(link.status, LinkStatus.searching);
      async.elapse(const Duration(seconds: 2));
      link.connect(link.foundDevices.first);
      async.elapse(const Duration(milliseconds: 500));
      expect(link.status, LinkStatus.connected);
      expect(link.isStale, isFalse);
      final seq = link.seq;
      async.elapse(const Duration(seconds: 3));
      expect(link.seq, seq + 3);
      expect(link.lostPackets, 0);
      link.dispose();
    });
  });

  test('komut gönderilir, gecikme ölçülür ve CMD_EVENT ile eşleşir', () {
    fakeAsync((async) {
      final link = scanAndConnect(async);
      CommandLogEntry? sent;
      link.send(RobotCommand.forward).then((e) => sent = e);
      async.elapse(const Duration(milliseconds: 70));
      expect(sent, isNotNull);
      expect(sent!.error, isNull);
      expect(sent!.writeLatency, const Duration(milliseconds: 60));
      expect(link.commandLog.first.status, isNull);
      async.elapse(const Duration(milliseconds: 100));
      expect(link.commandLog, hasLength(1));
      expect(link.commandLog.first.status, CommandStatus.applied);
      link.dispose();
    });
  });

  test('bağlı değilken komut hata kaydı üretir', () {
    fakeAsync((async) {
      final link = FakeRobotLink();
      CommandLogEntry? e;
      link.send(RobotCommand.stop).then((x) => e = x);
      async.flushMicrotasks();
      expect(e!.error, isNotNull);
      link.dispose();
    });
  });

  test('test kipinde yalnızca DUR gider ve manual_command_used işaretlenir', () {
    fakeAsync((async) {
      final link = scanAndConnect(async)..testMode = true;
      CommandLogEntry? fwd;
      link.send(RobotCommand.forward).then((e) => fwd = e);
      async.elapse(const Duration(milliseconds: 100));
      expect(fwd!.error, contains('DUR'));
      expect(link.manualCommandUsed, isFalse);
      link.send(RobotCommand.stop);
      async.elapse(const Duration(milliseconds: 200));
      expect(link.manualCommandUsed, isTrue);
      link.dispose();
    });
  });

  test('robotu kapat: telemetri kapalı gösterir, hareket reddedilir; aç: yeniden kabul edilir', () {
    fakeAsync((async) {
      final link = scanAndConnect(async);
      expect(link.motorsEnabled, isTrue);
      link.send(RobotCommand.powerOff);
      async.elapse(const Duration(milliseconds: 1200));
      expect(link.commandLog.first.status, CommandStatus.applied);
      expect(link.motorsEnabled, isFalse);
      link.send(RobotCommand.forward);
      async.elapse(const Duration(milliseconds: 200));
      expect(link.commandLog.first.status, CommandStatus.rejected);
      expect(link.activeMotion, isNull); // reddedilen hareket düğmeleri kilitlemez
      link.send(RobotCommand.powerOn);
      async.elapse(const Duration(milliseconds: 1200));
      expect(link.motorsEnabled, isTrue);
      link.send(RobotCommand.forward);
      async.elapse(const Duration(milliseconds: 200));
      expect(link.commandLog.first.status, CommandStatus.applied);
      link.dispose();
    });
  });

  test('bir basış tek komut: hızlı dokunma ve süren harekette ikinci komut gönderilmez', () {
    fakeAsync((async) {
      final link = scanAndConnect(async);
      final results = <CommandLogEntry>[];
      for (var i = 0; i < 5; i++) {
        link.send(RobotCommand.forward).then(results.add); // yazma onayı gelmeden peş peşe
      }
      async.elapse(const Duration(milliseconds: 300));
      expect(results.where((e) => !e.ignored), hasLength(1));
      expect(link.commandLog, hasLength(1));
      for (var i = 0; i < 10; i++) {
        link.send(i.isEven ? RobotCommand.forward : RobotCommand.left); // robot yoldayken
        async.elapse(const Duration(milliseconds: 300));
      }
      expect(link.motions.map((m) => m.amount), [1.0]); // robot tek 1 m yaptı

      async.elapse(RobotCommand.forward.motionTime);
      expect(link.activeMotion, isNull);
      link.send(RobotCommand.right);
      async.elapse(const Duration(milliseconds: 300));
      expect(link.motions.map((m) => m.amount), [1.0, -90.0]);
      link.dispose();
    });
  });

  test('DUR hareket sürerken hemen gider ve kilidi açar', () {
    fakeAsync((async) {
      final link = scanAndConnect(async);
      link.send(RobotCommand.backward);
      async.elapse(const Duration(milliseconds: 500));
      expect(link.activeMotion, RobotCommand.backward);
      for (var i = 0; i < 2; i++) {
        link.send(RobotCommand.stop);
        async.elapse(const Duration(milliseconds: 200));
        expect(link.commandLog.first.command, RobotCommand.stop);
        expect(link.commandLog.first.status, CommandStatus.applied);
      }
      expect(link.commandLog, hasLength(3)); // DUR her basışta gider
      expect(link.activeMotion, isNull);
      link.dispose();
    });
  });

  test('eldiven bağlıyken: hareket reddedilir, DUR ve KAPAT çalışır; eldiven 0,5 m gider', () {
    fakeAsync((async) {
      final link = scanAndConnect(async)..gloveActive = true;
      CommandStatus? status(RobotCommand c) {
        CommandStatus? s;
        link.sendAndConfirm(c).then((r) => s = r.$2);
        async.elapse(const Duration(milliseconds: 300));
        return s;
      }

      expect(status(RobotCommand.forward), CommandStatus.rejected);
      expect(status(RobotCommand.stop), CommandStatus.applied);
      link.simulateGloveCommand(RobotCommand.forward);
      expect(link.motions.map((m) => m.amount), [0.5]);
      expect(status(RobotCommand.powerOff), CommandStatus.applied);
      link.dispose();
    });
  });

  test('robot kapalı başlar: hareket reddedilir, AÇ\'tan sonra kabul edilir', () {
    fakeAsync((async) {
      final link = scanAndConnect(async, poweredOn: false);
      expect(link.motorsEnabled, isFalse);
      link.send(RobotCommand.forward);
      async.elapse(const Duration(milliseconds: 300));
      expect(link.motions, isEmpty);
      link.send(RobotCommand.powerOn);
      async.elapse(const Duration(milliseconds: 1200));
      expect(link.motorsEnabled, isTrue);
      link.send(RobotCommand.forward);
      async.elapse(const Duration(milliseconds: 300));
      expect(link.motions, hasLength(1));
      link.dispose();
    });
  });

  test('robot yatıkken AÇ reddedilir', () {
    fakeAsync((async) {
      final link = scanAndConnect(async)..forcedTiltDeg = 34;
      link.send(RobotCommand.powerOff);
      async.elapse(const Duration(milliseconds: 1200));
      CommandStatus? s;
      link.sendAndConfirm(RobotCommand.powerOn).then((r) => s = r.$2);
      async.elapse(const Duration(milliseconds: 1200));
      expect(s, CommandStatus.rejected);
      expect(link.motorsEnabled, isFalse);
      link.dispose();
    });
  });

  test('test kipinde KAPAT gider, AÇ ve YENİDEN BAŞLAT gitmez', () {
    fakeAsync((async) {
      final link = scanAndConnect(async)..testMode = true;
      CommandLogEntry? on, restart, off;
      link.send(RobotCommand.powerOn).then((e) => on = e);
      link.send(RobotCommand.restart).then((e) => restart = e);
      link.send(RobotCommand.powerOff).then((e) => off = e);
      async.elapse(const Duration(milliseconds: 200));
      expect(on!.error, isNotNull);
      expect(restart!.error, isNotNull);
      expect(off!.error, isNull);
      link.dispose();
    });
  });

  test('yeniden başlat: bağlantı düşer, kendiliğinden geri gelir', () {
    fakeAsync((async) {
      final link = scanAndConnect(async);
      link.send(RobotCommand.restart);
      async.elapse(const Duration(milliseconds: 200));
      expect(link.status, LinkStatus.disconnected);
      async.elapse(const Duration(seconds: 3));
      expect(link.status, LinkStatus.connected);
      expect(link.motorsEnabled, isFalse); // robot kapalı başlar, AÇ ister
      link.dispose();
    });
  });

  test('[ŞARTNAME] 2 s telemetri gelmezse kopuk sayılır, kopma kaydedilir ve yeniden bağlanır', () {
    fakeAsync((async) {
      final link = scanAndConnect(async);
      expect(link.status, LinkStatus.connected);
      link.simulateSilence();
      async.elapse(const Duration(milliseconds: 1900));
      expect(link.status, LinkStatus.connected);
      async.elapse(const Duration(milliseconds: 1200));
      expect(link.status, LinkStatus.disconnected);
      expect(link.outages, hasLength(1));
      expect(link.outages.single.length, isNull);
      // Otomatik yeniden bağlanma (1 s sonra) telemetriyi yeniden başlatır.
      async.elapse(const Duration(seconds: 2));
      expect(link.status, LinkStatus.connected);
      expect(link.outages.single.length, isNotNull);
      link.dispose();
    });
  });

  test('kullanıcı bağlantıyı kesince yeniden bağlanmaz', () {
    fakeAsync((async) {
      final link = scanAndConnect(async);
      link.disconnect();
      async.elapse(const Duration(seconds: 5));
      expect(link.status, LinkStatus.idle);
      expect(link.device, isNull);
      expect(link.outages, isEmpty);
      link.dispose();
    });
  });

  test('eldivenden gelen komut olayı günlüğe eklenir', () {
    fakeAsync((async) {
      final link = scanAndConnect(async);
      link.simulateGloveCommand(RobotCommand.right);
      final e = link.commandLog.first;
      expect(e.source, CommandSource.glove);
      expect(e.command, RobotCommand.right);
      expect(e.gloveLatencyMs, 140);
      link.dispose();
    });
  });
}
