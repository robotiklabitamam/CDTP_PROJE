/// Bir testin ham ölçüm dizisi ve değerlendirme sonucu (uygulama.md 7. bölüm).
///
/// Saf Dart: kameraya, BLE'ye ya da Flutter'a bağımlı değildir. Bütün zamanlar
/// "Testi Başlat" anına (`t0`) göre, telefonun monotonik saatinden.
library;

import '../vision/charge_light.dart';

/// Şartname 8. bölümdeki ölçütler. Her ölçüt dört adet 5 puanlık alt testten oluşur.
/// Ö3.1 ve Ö3.2 (otonom yönelme ve yerleşme) uygulamada ölçülmez, listede yoktur.
enum TestGroup {
  o1('O1', 'Ö1', 'Denge ve temel hareket'),
  o2('O2', 'Ö2', 'Giyilebilir eldivenle komut'),
  o3('O3', 'Ö3', 'Otomatik şarj istasyonu'),
  o5('O5', 'Ö5', 'Bütünleşik görev');

  const TestGroup(this.id, this.code, this.title);

  final String id;
  final String code;
  final String title;

  List<SubTest> get subtests => [for (final s in SubTest.values) if (s.group == this) s];

  static TestGroup? fromId(String? id) {
    for (final g in values) {
      if (g.id == id) return g;
    }
    return null;
  }
}

/// Alt test: geçti = 5, kaldı = 0 (ara puan yok).
enum SubTest {
  o1Balance(TestGroup.o1, 1, 'o1_static_balance', '30 s statik denge',
      'Robot 30 s dengede kalır: yerinden ayrılmaz, |eğim| < 15°.'),
  o1Forward(TestGroup.o1, 2, 'o1_forward', 'İleri git ve dur',
      'Robot ileri gider ve en az 3 s durur.'),
  o1Backward(TestGroup.o1, 3, 'o1_backward', 'Geri git ve dur',
      'Robot geri gider ve en az 3 s durur.'),
  o1TiltRecovery(TestGroup.o1, 4, 'o1_tilt_recovery', '±10° eğimden toparlanma',
      'Robot önce ~+10°, sonra ~−10° eğilip bırakılır; her ikisinde de 10 s içinde dengeyi bulur.'),
  o2Forward(TestGroup.o2, 1, 'o2_forward', 'İLERİ komutu',
      'Eldivenden İLERİ → 2 s içinde tepki, ileri gider, DUR ile durur, denge korunur.'),
  o2Backward(TestGroup.o2, 2, 'o2_backward', 'GERİ komutu',
      'Eldivenden GERİ → 2 s içinde tepki, geri gider, DUR ile durur, denge korunur.'),
  o2Left(TestGroup.o2, 3, 'o2_left', 'SOLA DÖN komutu',
      'Eldivenden SOLA DÖN → 2 s içinde tepki, sola döner, DUR ile durur, denge korunur.'),
  o2Right(TestGroup.o2, 4, 'o2_right', 'SAĞA DÖN komutu',
      'Eldivenden SAĞA DÖN → 2 s içinde tepki, sağa döner, DUR ile durur, denge korunur.'),
  o3ChargeStart(TestGroup.o3, 3, 'o3_charge_start', 'Şarj kendiliğinden başlar',
      'Robot istasyona yerleşince istasyonun ışığı maviden kırmızıya döner.'),
  o3Reconnect(TestGroup.o3, 4, 'o3_reconnect', 'Çekilince söner, gelince yanar',
      'Robot çekilince şarj ışığı söner, yeniden yerleşince tekrar yanar.'),
  o5Mission1(TestGroup.o5, 1, 'o5_mission_1', 'Tam görev 1', _mission),
  o5Mission2(TestGroup.o5, 2, 'o5_mission_2', 'Tam görev 2', _mission),
  o5Mission3(TestGroup.o5, 3, 'o5_mission_3', 'Tam görev 3', _mission),
  o5Mission4(TestGroup.o5, 4, 'o5_mission_4', 'Tam görev 4', _mission);

  static const _mission = 'Eldivenle hedefe gider, kutuyla 5 s bekler, istasyonda şarj başlar.';

  const SubTest(this.group, this.no, this.id, this.title, this.criteria);

  final TestGroup group;

  /// Alt test numarası 1–4 (değerlendirme formundaki sütun).
  final int no;
  final String id;
  final String title;
  final String criteria;

  /// "Ö1.2" gibi kısa ad.
  String get code => '${group.code}.$no';

  bool get isCharge => group == TestGroup.o3;
  bool get isMission => group == TestGroup.o5;

  /// Uygulama robotu kendisi sürer (Ö1.2, Ö1.3).
  bool get autoDrive => this == o1Forward || this == o1Backward;

  /// İnsan müdahalesi gerekmeden arka arkaya koşulabilir (Ö1.1–Ö1.3).
  bool get autoSequence => this == o1Balance || autoDrive;

  /// Ö2'de beklenen komut kodu (protokol 3.2).
  int? get commandCode => switch (this) {
        o2Forward => 0x01,
        o2Backward => 0x02,
        o2Left => 0x03,
        o2Right => 0x04,
        _ => null,
      };

  static SubTest? fromId(String? id) {
    for (final t in values) {
      if (t.id == id) return t;
    }
    return null;
  }
}

/// Alt testin puanı (şartname 7: yalnız 5 ya da 0).
const pointsPerSubtest = 5;

/// Testin neden bittiği.
enum EndReason {
  manual('manual', 'Testi Bitir ile elle bitirildi'),
  durationReached('duration_reached', 'Süre doldu'),
  robotStopped('robot_stopped', 'Robot hareketten sonra durdu'),
  recovered('recovered', 'İki yönde de toparlanma ölçüldü'),
  chargeConfirmed('charge_confirmed', 'Şarj ışığı doğrulandı'),
  fall('fall', 'Düşme tespit edildi (|eğim| > 45°)'),
  markerLost('marker_lost', 'Robot marker\'ı 1 s\'den uzun görünmedi'),
  boxDropped('box_dropped', 'Kutu düştü'),
  timeout('timeout', 'Zaman aşımı'),
  autoDriveFailed('auto_drive_failed', 'Otomatik sürüş başarısız (komut gitmedi, reddedildi ya da robot hareket etmedi)'),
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

  /// Aynı kare, yeniden hesaplanmış zemin pozuyla.
  PoseSample withPose(double x, double y, double yaw) => PoseSample(
        t: t,
        robotVisible: robotVisible,
        x: x,
        y: y,
        yaw: yaw,
        boxVisible: boxVisible,
        boxRelX: boxRelX,
        boxRelY: boxRelY,
      );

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

/// Kameranın gördüğü istasyon ışığı (yalnız kırmızı/mavi seçilen kareler).
class LightSample {
  const LightSample({required this.t, required this.light});

  final Duration t;
  final ChargeLight light;

  Map<String, Object?> toJson() => {'type': 'charge_light', 't': secondsOf(t), 'light': light.name};
}

/// Bir testin tüm ölçümleri.
class TestTrace {
  TestTrace({
    required this.task,
    List<PoseSample>? poses,
    List<TelemetrySample>? telemetry,
    List<CommandSample>? commands,
    List<LightSample>? lights,
  })  : poses = poses ?? [],
        telemetry = telemetry ?? [],
        commands = commands ?? [],
        lights = lights ?? [];

  final SubTest task;

  final List<PoseSample> poses;
  final List<TelemetrySample> telemetry;
  final List<CommandSample> commands;
  final List<LightSample> lights;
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
  }) : notMeasured = false;

  /// Uygulamanın ölçemediği kriter: ne geçti ne kaldı, sonucu etkilemez.
  const Criterion.notMeasured({
    required this.id,
    required this.label,
    required this.measured,
    required this.threshold,
  }) : pass = false,
       value = null,
       notMeasured = true;

  final String id;
  final String label;

  /// Ekranda gösterilen ölçüm ("7,2 cm") ve eşik ("< 10 cm").
  final String measured;
  final String threshold;
  final bool pass;
  final bool notMeasured;

  /// Sonucu KALDI yapan kriter mi.
  bool get failed => !pass && !notMeasured;

  /// Sayısal ölçüm (varsa).
  final num? value;

  Map<String, Object?> toJson() => {
        'id': id,
        'label': label,
        'measured': measured,
        'threshold': threshold,
        'pass': notMeasured ? null : pass, // null = ölçülmedi
        'value': value,
      };

  static Criterion fromJson(Map<String, dynamic> j) => j['pass'] == null
      ? Criterion.notMeasured(
          id: j['id'] as String,
          label: j['label'] as String,
          measured: j['measured'] as String,
          threshold: j['threshold'] as String,
        )
      : Criterion(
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

  /// Ölçülen bütün kriterler sağlandıysa true (bkz. [Criterion.notMeasured]).
  final bool pass;
  final List<Criterion> criteria;

  /// Uygulamanın ölçemediği kriterler (gözle doğrulanmalı).
  List<Criterion> get notMeasured => [for (final c in criteria) if (c.notMeasured) c];

  /// Rapora yazılan ek ölçümler (komut başına tepki süreleri vb.).
  final Map<String, Object?> measurements;
}

double secondsOf(Duration d) => d.inMicroseconds / 1e6;

double _r(double v) => (v * 10000).roundToDouble() / 10000;
