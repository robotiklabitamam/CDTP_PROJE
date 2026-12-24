/// Görüntü hattının tüm sabitleri ve eşikleri (uygulama.md 6.4).
///
/// Eşikler deneme sırasında buradan ayarlanır; başka yerde sabit tutulmaz.
abstract final class VisionConfig {
  /// Marker'ın varsayılan gerçek kenar boyu (siyah çerçeve dahil), metre.
  /// Uygulamadan değiştirilebilir (bkz. `VisionSettings`).
  static const markerSizeM = 0.01;

  /// İzlenen robot marker'ının varsayılan ID'si; uygulamadan elle girilir.
  static const defaultRobotId = 0;

  /// İlaç kutusu marker'ı: yalnız kullanıcı isterse izlenir.
  static const boxId = 1;

  /// Kameranın marker düzleminden varsayılan yüksekliği (m). Kesin olması gerekmez.
  static const defaultCameraHeightM = 0.80;

  /// Marker'ın güvenilir okunduğu en küçük görüntü kenarı (px): ~1 px bulanıklıkta
  /// sentetik görüntülerde %100 tespit sınırı (test/vision/uncalibrated_test.dart).
  static const minReadableSidePx = 15.0;

  /// Kare işleme hızı üst sınırı (Hz). Meşgulken gelen kareler düşürülür.
  static const maxProcessHz = 15.0;

  /// Kalibrasyon yokken kullanılan odak uzaklığı (fx / uzun kenar). iPhone ana
  /// kameraları 24–28 mm eşdeğerdir, 16:9 videoda ≈ 0,69–0,81 eder; ortası alındı.
  /// Mesafe ölçeği marker boyundan geldiği için bu aralıktaki hata sonucu ~%1 oynatır.
  static const defaultFxPerWidth = 0.76;

  // ---------------------------------------------------------------- Hareket kararı

  /// Karar periyodu: robot ve eldiven 1 Hz komut aldığı için karar da 1 Hz'de verilir.
  static const decisionPeriod = Duration(seconds: 1);

  /// "Önce" penceresi: karar anından ~1 s önceki kareler (merkez ± yarı genişlik).
  static const pastWindowCenter = Duration(milliseconds: 1000);
  static const pastWindowHalf = Duration(milliseconds: 200);

  /// "Şimdi" penceresi: son kareler. Pencerelerde medyan alınır, denge titremesi bastırılır.
  static const nowWindow = Duration(milliseconds: 400);

  /// Bir pencerede karar için gereken en az kare.
  static const minSamplesPerWindow = 2;

  /// Bu doğrusal hızın üstü "hareket ediyor" (m/s).
  static const linearSpeedThreshold = 0.05;

  /// Bu açısal hızın üstü "dönüyor" (°/s).
  static const angularSpeedThreshold = 15.0;

  /// Dönerken marker merkezden kaçık olabileceği için bu hıza kadar öteleme
  /// hâlâ "dönüyor" sayılır (m/s).
  static const maxLinearSpeedWhileTurning = 0.10;
}
