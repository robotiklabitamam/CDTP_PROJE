/// Bir testin ham ölçüm dizisi ve değerlendirme sonucu (uygulama.md 7. bölüm).
///
/// Saf Dart: kameraya, BLE'ye ya da Flutter'a bağımlı değildir. Bütün zamanlar
/// "Testi Başlat" anına (`t0`) göre, telefonun monotonik saatinden.
library;

enum TestTask {
  staticBalance('A', 'static_balance', 'Statik Denge',
      '30 s boyunca yer değiştirme < 10 cm, |eğim| < 15°, kutu robot üzerinde.'),
  guidance('B', 'guidance', 'Robot Yönlendirmesi',
      'Komuttan sonra 2 s içinde harekete geçer, seçilen yönde 0,8–1,2 m gider, sonunda ≥ 3 s durur.'),
  charging('C', 'charging', 'Şarj Etme', 'Robot durduktan sonra en geç 5 s içinde şarj başlamalı.',
      implemented: false),
  integrated('E', 'integrated', 'Bütünleşik Görev',
      'Denge → komutlarla hareket → hedefte bekleme → istasyona yönelme → şarj.',
      implemented: false);

  const TestTask(this.module, this.id, this.title, this.criteria, {this.implemented = true});

  final String module;

  /// Rapordaki kimlik.
  final String id;
  final String title;
  final String criteria;

  /// Değerlendiricisi yazıldı mı (C ve E sonraki adımda).
  final bool implemented;

  static TestTask? fromId(String id) {
    for (final t in values) {
      if (t.id == id) return t;
    }
    return null;
  }
}

enum ExpectedDirection {
  forward('forward', 'İleri'),
  backward('backward', 'Geri');

  const ExpectedDirection(this.id, this.label);
  final String id;
  final String label;
}

/// Testin neden bittiği.
enum EndReason {
  manual('manual', 'Testi Bitir ile elle bitirildi'),
  durationReached('duration_reached', 'Süre doldu'),
  robotStopped('robot_stopped', 'Robot hareketten sonra durdu'),
  fall('fall', 'Düşme tespit edildi (|eğim| > 45°)'),
  markerLost('marker_lost', 'Robot marker\'ı 1 s\'den uzun görünmedi'),
  boxDropped('box_dropped', 'Kutu düştü'),
  timeout('timeout', 'Zaman aşımı'),
  aborted('aborted', 'Test yarıda kesildi');

  const EndReason(this.id, this.label);
  final String id;
  final String label;
}

/// İşlenen bir kamera karesinin özeti.
class PoseSample {
  const PoseSample({
    required this.t,
    required this.robotVisible,
    this.x,
    this.y,
    this.yaw,
    this.boxVisible = false,
    this.boxRelX,
    this.boxRelY,
  });

  final Duration t;
  final bool robotVisible;

  /// Robotun zemin pozu (m, m, rad). Zemin düzlemi hazır değilse null.
  final double? x;
  final double? y;
  final double? yaw;

  final bool boxVisible;

  /// Kutu marker'ının robota göre konumu, robotun kendi çerçevesinde
  /// (x = sağ, y = ileri), m. İki marker da görünmüyorsa null.
  final double? boxRelX;
  final double? boxRelY;

  bool get hasPose => x != null && y != null && yaw != null;
  bool get hasBox => boxRelX != null && boxRelY != null;

  Map<String, Object?> toJson() => {
        'type': 'pose',
        't': secondsOf(t),
        'robot': robotVisible,
        if (hasPose) ...{'x': _r(x!), 'y': _r(y!), 'yaw': _r(yaw!)},
        'box': boxVisible,
        if (hasBox) ...{'box_dx': _r(boxRelX!), 'box_dy': _r(boxRelY!)},
      };
}

/// 1 Hz telemetri paketi.
class TelemetrySample {
  const TelemetrySample({required this.t, required this.tiltDeg, required this.charging, required this.batteryPct});

  final Duration t;
  final double tiltDeg;
  final bool charging;
  final int batteryPct;

  Map<String, Object?> toJson() => {
        'type': 'telemetry',
        't': secondsOf(t),
        'tilt_deg': tiltDeg,
        'charging': charging,
        'battery_pct': batteryPct,
      };
}

/// Robotun `CMD_EVENT` ile bildirdiği komut (kaynak: telefon ya da eldiven).
class CommandSample {
  const CommandSample({
    required this.t,
    required this.code,
    required this.label,
    required this.source,
    required this.applied,
    this.gloveLatencyMs,
  });

  /// `CMD_EVENT`'in telefona ulaştığı an.
  final Duration t;
  final int code;
  final String label;

  /// `phone` / `glove` / `unknown`.
  final String source;

  /// Robot komutu uyguladı mı (status = 0).
  final bool applied;
  final int? gloveLatencyMs;

  /// DUR dışındaki geçerli komutlar (0x01–0x04).
  bool get isMotion => code >= 0x01 && code <= 0x04;

  Map<String, Object?> toJson() => {
        'type': 'command',
        't': secondsOf(t),
        'code': code,
        'label': label,
        'source': source,
        'applied': applied,
        'glove_latency_ms': gloveLatencyMs,
      };
}

/// Bir testin tüm ölçümleri.
class TestTrace {
  TestTrace({
    required this.task,
    this.expectedDirection,
    List<PoseSample>? poses,
    List<TelemetrySample>? telemetry,
    List<CommandSample>? commands,
  })  : poses = poses ?? [],
        telemetry = telemetry ?? [],
        commands = commands ?? [];

  final TestTask task;

  /// Yalnızca B için.
  final ExpectedDirection? expectedDirection;

  final List<PoseSample> poses;
  final List<TelemetrySample> telemetry;
  final List<CommandSample> commands;
}

/// Bir başarı kriterinin ölçülen değeri ve eşiği.
class Criterion {
  const Criterion({
    required this.id,
    required this.label,
    required this.measured,
    required this.threshold,
    required this.pass,
    this.value,
  });

  final String id;
  final String label;

  /// Ekranda gösterilen ölçüm ("7,2 cm") ve eşik ("< 10 cm").
  final String measured;
  final String threshold;
  final bool pass;

  /// Sayısal ölçüm (varsa).
  final num? value;

  Map<String, Object?> toJson() => {
        'id': id,
        'label': label,
        'measured': measured,
        'threshold': threshold,
        'pass': pass,
        'value': value,
      };

  static Criterion fromJson(Map<String, dynamic> j) => Criterion(
        id: j['id'] as String,
        label: j['label'] as String,
        measured: j['measured'] as String,
        threshold: j['threshold'] as String,
        pass: j['pass'] as bool,
        value: j['value'] as num?,
      );
}

/// Değerlendiricinin çıktısı.
class Evaluation {
  const Evaluation({required this.pass, required this.criteria, this.measurements = const {}});

  /// Bütün kriterler sağlandıysa true.
  final bool pass;
  final List<Criterion> criteria;

  /// Rapora yazılan ek ölçümler (komut başına tepki süreleri vb.).
  final Map<String, Object?> measurements;
}

double secondsOf(Duration d) => d.inMicroseconds / 1e6;

double _r(double v) => (v * 10000).roundToDouble() / 10000;
