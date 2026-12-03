/// Görüntü hattının tüm sabitleri ve eşikleri (uygulama.md 6.4).
///
/// Eşikler deneme sırasında buradan ayarlanır; başka yerde sabit tutulmaz.
abstract final class VisionConfig {
  /// Kullanılan marker'ların gerçek kenar boyu (siyah çerçeve dahil), metre.
  static const markerSizeM = 0.05;

  /// Marker ID'leri.
  static const robotId = 0;
  static const boxId = 1;
  static const chargerId = 2;

  static String markerName(int id) => switch (id) {
        robotId => 'Robot',
        boxId => 'İlaç kutusu',
        chargerId => 'Şarj istasyonu',
        _ => 'ID $id',
      };

  /// Kare işleme hızı üst sınırı (Hz). Meşgulken gelen kareler düşürülür.
  static const maxProcessHz = 15.0;

  /// Kalibrasyon yokken kullanılan kaba odak uzaklığı tahmini (fx / uzun kenar).
  static const defaultFxPerWidth = 0.80;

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
