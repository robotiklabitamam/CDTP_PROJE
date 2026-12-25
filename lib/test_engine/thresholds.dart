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

  // ------------------------------------------------------- Ö1.1: Statik denge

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

  // ------------------------------------------- Ö1.2 / Ö1.3: ~1 m ileri / geri

  // Mesafe ve dönüş açısı bilerek ölçülmez ve karara girmez (raporda "ölçülmedi").
  // [ŞARTNAME] 5.2 mesafe için 0,8–1,2 m ister; bu, uygulama dışında doğrulanmalıdır.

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

  /// "Hareket etti" sayılması için en az yer değiştirme (m) ya da dönüş (°): denge
  /// titremesinden ayırmak içindir, miktar ölçütü değildir.
  static const guidanceMovedM = 0.10;
  static const guidanceMovedYawDeg = 20.0;

  /// Otomatik bitiş olmazsa test bu sürede zaman aşımıyla biter.
  static const guidanceTimeout = Duration(seconds: 120);

  // ---------------------------------- Ö1.2 / Ö1.3: uygulamanın otomatik sürüşü

  // Uygulama tek İLERİ/GERİ gönderir; 1 m'yi robot kendi enkoderiyle ölçüp durur.
  // DUR yalnız güvenlik için gönderilir.

  /// Test başladıktan bu kadar sonra (başlangıç konumu ölçülünce) komut gönderilir.
  static const autoDriveDelay = Duration(seconds: 2);

  /// Komuttan sonra bu sürede hareket başlamazsa DUR gönderilip test biter.
  static const autoDriveNoMotion = Duration(seconds: 4);

  /// Robot bu sürede hareketini bitirmemişse DUR gönderilir.
  static const autoDriveMaxTime = Duration(seconds: 12);

  /// Güvenlik DUR'undan sonra durduğu ölçülemezse (ör. marker kayıp) test biter.
  static const autoDriveGiveUp = Duration(seconds: 6);

  // ------------------------------------------------ Ö1.4: ±10° toparlanma

  /// Robot bu eğime (aynı işaretle) getirilmiş sayılır: "yaklaşık 10°" (°).
  static const tiltStartDeg = 7.0;

  /// |eğim| bunun altına inince dengede sayılır (6.4 statik denge, °).
  static const tiltRecoveredDeg = 5.0;

  /// Toparlanma, bu kadar ardışık telemetri paketinde |eğim| eşik altında kalınca kabul edilir.
  static const tiltRecoveredPackets = 2;

  /// [ŞARTNAME] Bırakıldıktan sonra en geç bu sürede toparlanmalı.
  static const tiltRecoveryMax = Duration(seconds: 10);

  static const tiltTestTimeout = Duration(seconds: 90);

  // ------------------------------------------------- Ö2: eldiven komutları

  /// Hareketin bittiği: robot bu süre boyunca hareketsiz.
  static const afterStopWindow = Duration(seconds: 1);

  /// Ölçülü hareket komuttan en geç bu kadar sonra bitmiş olmalı. El düzelince
  /// (DUR) robot hareketi kesmez, mesafeyi tamamlayıp kendisi durur; bu yüzden
  /// durma süresi DUR'dan değil komuttan sayılır (DUR daha geç gelirse DUR + 2 s).
  static const commandMotionMax = Duration(seconds: 10);

  static const commandTestTimeout = Duration(seconds: 60);

  // ------------------------------------------------------------ Ö3 ve Ö5

  /// Işık bu kadar süre aynı renkte görülünce o durum doğrulanır.
  static const lightConfirm = Duration(milliseconds: 500);

  /// Işığın seçilemediği bu kadar kısa aralık doğrulamayı bozmaz.
  static const lightMaxGap = Duration(milliseconds: 300);

  /// Şarj başladıktan sonra testin bitmesi için kırmızının sürmesi gereken süre.
  static const chargeHold = Duration(seconds: 2);

  static const chargeTestTimeout = Duration(seconds: 120);

  /// Ö5: hedefte bekleme.
  static const missionWait = Duration(seconds: 5);

  /// Eldiven komutundan sonra robotun hareketini bitirmiş sayıldığı süre.
  static const missionMoveTime = Duration(seconds: 5);

  static const missionTimeout = Duration(seconds: 180);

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
        'guidance_final_stop_s': _s(guidanceFinalStop),
        'stop_max_spread_m': stopMaxSpreadM,
        'stop_max_yaw_spread_deg': stopMaxYawSpreadDeg,
        'max_reaction_s': _s(maxReaction),
        'motion_start_distance_m': motionStartDistanceM,
        'motion_start_yaw_deg': motionStartYawDeg,
        'command_baseline_window_s': _s(commandBaselineWindow),
        'motion_start_confirm_frames': motionStartConfirmFrames,
        'guidance_moved_m': guidanceMovedM,
        'guidance_moved_yaw_deg': guidanceMovedYawDeg,
        'guidance_timeout_s': _s(guidanceTimeout),
        'auto_drive_delay_s': _s(autoDriveDelay),
        'auto_drive_no_motion_s': _s(autoDriveNoMotion),
        'auto_drive_max_time_s': _s(autoDriveMaxTime),
        'tilt_start_deg': tiltStartDeg,
        'tilt_recovered_deg': tiltRecoveredDeg,
        'tilt_recovered_packets': tiltRecoveredPackets,
        'tilt_recovery_max_s': _s(tiltRecoveryMax),
        'tilt_test_timeout_s': _s(tiltTestTimeout),
        'after_stop_window_s': _s(afterStopWindow),
        'command_motion_max_s': _s(commandMotionMax),
        'command_test_timeout_s': _s(commandTestTimeout),
      };

  static double _s(Duration d) => d.inMicroseconds / 1e6;
}
