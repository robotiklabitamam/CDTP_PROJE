/// Test motorunun tüm eşikleri ve sabitleri (uygulama.md 7. bölüm, 10. bölüm
/// "Eşikler"). Başka yerde sabit tutulmaz; hepsi [toJson] ile rapora da yazılır.
abstract final class Thresholds {
  // ------------------------------------------------------------------ Ortak

  /// [ŞARTNAME] Süre toleransı (5.2).
  static const durationTolerance = Duration(seconds: 2);

  /// Robot marker'ı bu süreden uzun görünmezse test düşmüş/kaybolmuş sayılır.
  static const maxMarkerLoss = Duration(seconds: 1);

  /// Kutu: test başındaki göreli konumdan bu kadar uzaklaşırsa "kutu düştü" (m).
  static const boxMaxShiftM = 0.05;

  /// Kutu marker'ı, robot görünürken bu süreden uzun görünmezse "kutu düştü".
  static const boxMaxLoss = Duration(seconds: 1);

  /// Kutu göreli konumu bu pencerenin medyanıyla karşılaştırılır (titreşim bastırma).
  static const boxMedianWindow = Duration(milliseconds: 500);

  /// Kutunun başlangıç göreli konumu: test başından itibaren bu süredeki kareler.
  static const boxBaselineWindow = Duration(seconds: 1);

  /// Düşme: |eğim| bunu aşarsa test hemen KALDI ile biter (°).
  static const fallTiltDeg = 45.0;

  // ------------------------------------------------------------- A: Statik Denge

  /// Hedef denge süresi.
  static const balanceDuration = Duration(seconds: 30);

  /// Başlangıç konumundan en büyük yer değiştirme (m).
  static const balanceMaxDisplacementM = 0.10;

  /// En büyük |eğim| (°).
  static const balanceMaxTiltDeg = 15.0;

  /// Başlangıç konumu: test başından itibaren bu süredeki pozların medyanı.
  static const balanceBaselineWindow = Duration(milliseconds: 500);

  /// Yer değiştirme bu pencerenin medyanıyla ölçülür (denge titremesi bastırılır).
  static const balanceMedianWindow = Duration(milliseconds: 400);

  // ------------------------------------------------------ B: Robot Yönlendirmesi

  /// [ŞARTNAME] Net mesafe aralığı (m).
  static const guidanceMinDistanceM = 0.80;
  static const guidanceMaxDistanceM = 1.20;

  /// Sonunda en az bu kadar durma.
  static const guidanceFinalStop = Duration(seconds: 3);

  /// Durma: bu pencerede robot medyan konumdan bu kadar uzaklaşmamalı (m).
  static const stopMaxSpreadM = 0.04;

  /// Durma: bu pencerede yön açısı bu kadar değişmemeli (°).
  static const stopMaxYawSpreadDeg = 8.0;

  /// [ŞARTNAME] Komut → fiziksel tepki en çok (7).
  static const maxReaction = Duration(seconds: 2);

  /// Hareket başlangıcı: komut anındaki konumdan bu kadar uzaklaşma (m) …
  static const motionStartDistanceM = 0.04;

  /// … ya da bu kadar dönme (°).
  static const motionStartYawDeg = 10.0;

  /// Komut anındaki konum: komuttan önceki bu süredeki pozların medyanı.
  static const commandBaselineWindow = Duration(milliseconds: 500);

  /// Hareket başlangıcı tek kareden değil, bu kadar ardışık kareden onaylanır.
  static const motionStartConfirmFrames = 2;

  /// Otomatik bitiş için robotun en az bu kadar yol almış olması gerekir (m).
  static const guidanceMovedM = 0.20;

  /// Otomatik bitiş olmazsa test bu sürede zaman aşımıyla biter.
  static const guidanceTimeout = Duration(seconds: 120);

  /// Rapora yazılan tüm eşikler.
  static Map<String, Object> toJson() => {
        'duration_tolerance_s': _s(durationTolerance),
        'max_marker_loss_s': _s(maxMarkerLoss),
        'box_max_shift_m': boxMaxShiftM,
        'box_max_loss_s': _s(boxMaxLoss),
        'box_median_window_s': _s(boxMedianWindow),
        'box_baseline_window_s': _s(boxBaselineWindow),
        'fall_tilt_deg': fallTiltDeg,
        'balance_duration_s': _s(balanceDuration),
        'balance_max_displacement_m': balanceMaxDisplacementM,
        'balance_max_tilt_deg': balanceMaxTiltDeg,
        'balance_baseline_window_s': _s(balanceBaselineWindow),
        'balance_median_window_s': _s(balanceMedianWindow),
        'guidance_min_distance_m': guidanceMinDistanceM,
        'guidance_max_distance_m': guidanceMaxDistanceM,
        'guidance_final_stop_s': _s(guidanceFinalStop),
        'stop_max_spread_m': stopMaxSpreadM,
        'stop_max_yaw_spread_deg': stopMaxYawSpreadDeg,
        'max_reaction_s': _s(maxReaction),
        'motion_start_distance_m': motionStartDistanceM,
        'motion_start_yaw_deg': motionStartYawDeg,
        'command_baseline_window_s': _s(commandBaselineWindow),
        'motion_start_confirm_frames': motionStartConfirmFrames,
        'guidance_moved_m': guidanceMovedM,
        'guidance_timeout_s': _s(guidanceTimeout),
      };

  static double _s(Duration d) => d.inMicroseconds / 1e6;
}
