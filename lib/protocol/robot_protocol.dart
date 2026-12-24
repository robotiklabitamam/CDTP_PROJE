/// BLE GATT protokolü v1 (uygulama.md bölüm 3).
///
/// Saf Dart: BLE kütüphanesine bağımlı değildir, birim testlidir.
/// Protokolde yapılan her değişiklik aynı commit'te `uygulama.md` 3. bölüme
/// ve `firmware/src/ble_link.*` dosyalarına da yansıtılmalıdır.
library;

import 'dart:typed_data';

/// GATT UUID'leri ve advertise adı.
abstract final class RobotUuids {
  static const advertisedName = 'CDTP-ROBOT';
  static const service = '4570ee76-5ea5-486a-ad35-cd09392491e3';
  static const telemetry = 'dabc6282-5172-4642-8892-62566ad0398d';
  static const command = '10ec17bd-3022-4505-b2fc-cd96074c5ab2';
  static const cmdEvent = 'e63e1144-590d-4fda-af13-7deeb964aeef';
}

const int protocolVersion = 1;

/// `COMMAND` karakteristiğine yazılan 1 baytlık komut kodları (3.2).
/// Eldiven de aynı kodları kullanır.
enum RobotCommand {
  stop(0x00, 'DUR'),
  forward(0x01, 'İLERİ'),
  backward(0x02, 'GERİ'),
  left(0x03, 'SOLA DÖN'),
  right(0x04, 'SAĞA DÖN'),

  /// Robotu kapatır: motorlar ve denge devre dışı, ESP32 ve BLE açık kalır.
  /// Hareket komutları tekrar açılana kadar reddedilir.
  powerOff(0x10, 'KAPAT'),

  /// Robotu açar: motorlar ve denge yeniden devreye girer.
  powerOn(0x11, 'AÇ'),

  /// ESP32'yi yeniden başlatır (karttaki EN/RESET tuşunun yerine).
  /// BLE bağlantısı düşer, uygulama otomatik yeniden bağlanır.
  restart(0x12, 'YENİDEN BAŞLAT');

  const RobotCommand(this.code, this.label);

  final int code;
  final String label;

  /// Robotu hareket ettiren bir komut mu (İLERİ/GERİ/SOLA/SAĞA).
  bool get isMotion => code >= 0x01 && code <= 0x04;

  /// Telefon komutunda robotun kendi ölçüp yapacağı hareket ("1 m", "90°").
  /// Bir komut = bir hareket; robot sonunda kendisi dengede durur (3.2).
  String? get phoneAmount => switch (this) {
        forward || backward => '1 m',
        left || right => '90°',
        _ => null,
      };

  /// Bu hareketin (rampa ve pay dahil) en geç biteceği süre. Protokolde
  /// "hareket bitti" olayı olmadığı için yön butonları bu süre kilitlenir.
  Duration get motionTime => switch (this) {
        forward || backward => const Duration(seconds: 7),
        left || right => const Duration(seconds: 5),
        _ => Duration.zero,
      };

  static RobotCommand? fromCode(int code) {
    for (final c in values) {
      if (c.code == code) return c;
    }
    return null;
  }

  List<int> encode() => [code];
}

/// `TELEMETRY` paketi: ESP32 → telefon, 1 Hz, 12 bayt (3.1).
class TelemetryPacket {
  const TelemetryPacket({
    required this.version,
    required this.seq,
    required this.batteryPct,
    required this.charging,
    required this.motorsEnabled,
    required this.fault,
    required this.tiltCdeg,
    required this.batteryMv,
    required this.robotMs,
  });

  static const int length = 12;

  final int version;
  final int seq;
  final int batteryPct;
  final bool charging;
  final bool motorsEnabled;
  final bool fault;
  final int tiltCdeg;
  final int batteryMv;
  final int robotMs;

  double get tiltDeg => tiltCdeg / 100;

  /// Paket kısaysa ya da sürüm uyuşmuyorsa [FormatException] atar.
  /// Fazla baytlar (ileriki sürümlerde eklenecek alanlar) yok sayılır.
  factory TelemetryPacket.parse(List<int> bytes) {
    if (bytes.length < length) {
      throw FormatException('TELEMETRY ${bytes.length} bayt, en az $length olmalı');
    }
    final d = ByteData.sublistView(Uint8List.fromList(bytes));
    final version = d.getUint8(0);
    if (version != protocolVersion) {
      throw FormatException('TELEMETRY sürümü $version, beklenen $protocolVersion');
    }
    final flags = d.getUint8(3);
    return TelemetryPacket(
      version: version,
      seq: d.getUint8(1),
      batteryPct: d.getUint8(2).clamp(0, 100),
      charging: flags & 0x01 != 0,
      motorsEnabled: flags & 0x02 != 0,
      fault: flags & 0x04 != 0,
      tiltCdeg: d.getInt16(4, Endian.little),
      batteryMv: d.getUint16(6, Endian.little),
      robotMs: d.getUint32(8, Endian.little),
    );
  }

  List<int> encode() {
    final d = ByteData(length)
      ..setUint8(0, version)
      ..setUint8(1, seq & 0xFF)
      ..setUint8(2, batteryPct)
      ..setUint8(3, (charging ? 1 : 0) | (motorsEnabled ? 2 : 0) | (fault ? 4 : 0))
      ..setInt16(4, tiltCdeg, Endian.little)
      ..setUint16(6, batteryMv, Endian.little)
      ..setUint32(8, robotMs, Endian.little);
    return d.buffer.asUint8List();
  }
}

enum CommandSource {
  phone(0, 'Telefon'),
  glove(1, 'Eldiven'),
  unknown(-1, 'Bilinmiyor');

  const CommandSource(this.code, this.label);
  final int code;
  final String label;

  static CommandSource fromCode(int code) =>
      values.firstWhere((s) => s.code == code, orElse: () => unknown);
}

enum CommandStatus {
  applied(0, 'Uygulandı'),
  invalid(1, 'Geçersiz'),
  rejected(2, 'Reddedildi'),
  unknown(-1, 'Bilinmiyor');

  const CommandStatus(this.code, this.label);
  final int code;
  final String label;

  static CommandStatus fromCode(int code) =>
      values.firstWhere((s) => s.code == code, orElse: () => unknown);
}

/// `CMD_EVENT` paketi: ESP32 → telefon, olay anında, 10 bayt (3.3).
class CmdEventPacket {
  const CmdEventPacket({
    required this.cmdSeq,
    required this.cmdCode,
    required this.source,
    required this.status,
    required this.gloveLatencyMs,
    required this.robotMs,
  });

  static const int length = 10;
  static const int latencyUnknown = 0xFFFF;

  final int cmdSeq;

  /// Ham komut kodu. Tablo dışı olabilir (status = invalid); bkz. [command].
  final int cmdCode;
  final CommandSource source;
  final CommandStatus status;

  /// Bilinmiyorsa null (telde 0xFFFF).
  final int? gloveLatencyMs;
  final int robotMs;

  RobotCommand? get command => RobotCommand.fromCode(cmdCode);

  factory CmdEventPacket.parse(List<int> bytes) {
    if (bytes.length < length) {
      throw FormatException('CMD_EVENT ${bytes.length} bayt, en az $length olmalı');
    }
    final d = ByteData.sublistView(Uint8List.fromList(bytes));
    final lat = d.getUint16(4, Endian.little);
    return CmdEventPacket(
      cmdSeq: d.getUint8(0),
      cmdCode: d.getUint8(1),
      source: CommandSource.fromCode(d.getUint8(2)),
      status: CommandStatus.fromCode(d.getUint8(3)),
      gloveLatencyMs: lat == latencyUnknown ? null : lat,
      robotMs: d.getUint32(6, Endian.little),
    );
  }

  List<int> encode() {
    final d = ByteData(length)
      ..setUint8(0, cmdSeq & 0xFF)
      ..setUint8(1, cmdCode)
      ..setUint8(2, source.code < 0 ? 0xFF : source.code)
      ..setUint8(3, status.code < 0 ? 0xFF : status.code)
      ..setUint16(4, gloveLatencyMs ?? latencyUnknown, Endian.little)
      ..setUint32(6, robotMs, Endian.little);
    return d.buffer.asUint8List();
  }
}

/// Kayıp telemetri paketi sayısı: `seq` 255'ten sonra 0'a döner.
int lostPacketsBetween(int previousSeq, int seq) {
  final step = (seq - previousSeq) & 0xFF;
  return step == 0 ? 0 : step - 1; // aynı seq: tekrar gelen paket, kayıp yok
}
