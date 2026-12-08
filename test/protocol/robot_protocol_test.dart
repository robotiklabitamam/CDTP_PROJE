import 'package:cdtp_robot_app/protocol/robot_protocol.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('TELEMETRY', () {
    test('negatif eğim, bayraklar ve little-endian alanlar', () {
      // version=1 seq=7 batt=78 flags=charging|fault tilt=-325 mv=7804 ms=0x01020304
      final bytes = [1, 7, 78, 0x05, 0xBB, 0xFE, 0x7C, 0x1E, 0x04, 0x03, 0x02, 0x01];
      final p = TelemetryPacket.parse(bytes);
      expect(p.seq, 7);
      expect(p.batteryPct, 78);
      expect(p.charging, isTrue);
      expect(p.motorsEnabled, isFalse);
      expect(p.fault, isTrue);
      expect(p.tiltCdeg, -325);
      expect(p.tiltDeg, closeTo(-3.25, 1e-9));
      expect(p.batteryMv, 7804);
      expect(p.robotMs, 0x01020304);
      expect(p.encode(), bytes);
    });

    test('uç değerler: en büyük u32, en küçük i16', () {
      final p = TelemetryPacket(
        version: 1,
        seq: 255,
        batteryPct: 100,
        charging: false,
        motorsEnabled: true,
        fault: false,
        tiltCdeg: -32768,
        batteryMv: 65535,
        robotMs: 0xFFFFFFFF,
      );
      final q = TelemetryPacket.parse(p.encode());
      expect(q.tiltCdeg, -32768);
      expect(q.robotMs, 0xFFFFFFFF);
      expect(q.batteryMv, 65535);
      expect(q.motorsEnabled, isTrue);
    });

    test('kısa paket ve yanlış sürüm reddedilir, fazla bayt yok sayılır', () {
      expect(() => TelemetryPacket.parse([1, 2, 3]), throwsFormatException);
      expect(() => TelemetryPacket.parse(List.filled(12, 0)..[0] = 2), throwsFormatException);
      final long = [1, ...List.filled(11, 0), 99, 99];
      expect(TelemetryPacket.parse(long).seq, 0);
    });

    test('batarya yüzdesi 100 ile sınırlanır', () {
      expect(TelemetryPacket.parse([1, 0, 250, ...List.filled(9, 0)]).batteryPct, 100);
    });
  });

  group('seq taşması', () {
    test('255 → 0 kayıpsız, atlamalar sayılır', () {
      expect(lostPacketsBetween(255, 0), 0);
      expect(lostPacketsBetween(10, 11), 0);
      expect(lostPacketsBetween(10, 13), 2);
      expect(lostPacketsBetween(254, 1), 2);
      expect(lostPacketsBetween(5, 5), 0);
    });
  });

  group('COMMAND', () {
    test('kod tablosu', () {
      expect(RobotCommand.stop.encode(), [0x00]);
      expect(RobotCommand.forward.encode(), [0x01]);
      expect(RobotCommand.backward.encode(), [0x02]);
      expect(RobotCommand.left.encode(), [0x03]);
      expect(RobotCommand.right.encode(), [0x04]);
      expect(RobotCommand.powerOff.encode(), [0x10]);
      expect(RobotCommand.powerOn.encode(), [0x11]);
      expect(RobotCommand.restart.encode(), [0x12]);
      expect(RobotCommand.fromCode(0x05), isNull);
      expect(RobotCommand.fromCode(0x13), isNull);
      expect(RobotCommand.values.where((c) => c.isMotion), [
        RobotCommand.forward,
        RobotCommand.backward,
        RobotCommand.left,
        RobotCommand.right,
      ]);
      expect(RobotCommand.fromCode(0xFF), isNull);
    });
  });

  group('CMD_EVENT', () {
    test('eldiven komutu, gecikme ve robot_ms', () {
      final bytes = [9, 0x03, 1, 0, 0xC8, 0x00, 0x10, 0x27, 0x00, 0x00];
      final e = CmdEventPacket.parse(bytes);
      expect(e.cmdSeq, 9);
      expect(e.command, RobotCommand.left);
      expect(e.source, CommandSource.glove);
      expect(e.status, CommandStatus.applied);
      expect(e.gloveLatencyMs, 200);
      expect(e.robotMs, 10000);
      expect(e.encode(), bytes);
    });

    test('0xFFFF gecikme bilinmiyor demek; bilinmeyen komut invalid', () {
      final e = CmdEventPacket.parse([0, 0x2A, 0, 1, 0xFF, 0xFF, 0, 0, 0, 0]);
      expect(e.gloveLatencyMs, isNull);
      expect(e.command, isNull);
      expect(e.cmdCode, 0x2A);
      expect(e.status, CommandStatus.invalid);
    });

    test('kısa paket reddedilir', () {
      expect(() => CmdEventPacket.parse([0, 1, 0]), throwsFormatException);
    });
  });
}
