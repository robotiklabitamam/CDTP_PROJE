# ÇDTP Robot — Mobil Değerlendirme Uygulaması

YTÜ EEF ÇDTP "İki Tekerlekli Ev İçi Hasta Destek Robotu" projesinin mobil uygulaması (Flutter, hedef: iPhone).
Tam spesifikasyon: [`uygulama.md`](uygulama.md).

## Durum

| Sekme | Şu an |
|---|---|
| Kontrol | BLE tarama/bağlantı, yön tuşları ve DUR, komut olayları. Test sürerken yalnızca DUR gönderilebilir. |
| Test | **A · Statik Denge** ve **B · Robot Yönlendirmesi** çalışıyor: ön kontrol, video kaydı, canlı sayaç, otomatik bitiş, **otomatik GEÇTİ/KALDI**. C ve E "yakında". |
| Kayıtlar | Testlerin listesi, video, kriter tablosu, komut/tepki süreleri ve **bütünlük doğrulaması** (✓ / ✗). Düzenleme ve silme yok. |
| Debug (geçici) | Kamera + ArUco tespiti (DICT_4X4_50, 5 cm; ID 0 robot, 1 ilaç kutusu, 2 şarj istasyonu), **Kalibre Et**, 1 Hz hareket kararı, ham telemetri. |

## Testler (lib/test_engine)

Değerlendiriciler saf Dart'tır (`evaluators.dart`), eşiklerin hepsi `thresholds.dart`'tadır ve rapora da yazılır.

**Ön kontrol** (hepsi sağlanmadan "Testi Başlat" pasif): BLE bağlı ve telemetri taze, robot (ID 0) ve kutu (ID 1) marker'ı görüntüde, kalibrasyon yapılmış, zemin düzlemi kestirilmiş.

**A · Statik Denge** — 30 s dolunca kendiliğinden biter. GEÇTİ için hepsi:
süre ≥ 30 s (±2 s) · robot marker'ı en fazla 1 s kaybolur · başlangıçtan yer değiştirme < 10 cm · |eğim| < 15° · kutu robot üzerinde.
Düşme (|eğim| > 45°), 1 s'den uzun marker kaybı ya da kutu düşmesi testi hemen bitirir.

**B · Robot Yönlendirmesi** — komut eldivenden gelir; robotun **komut aldıktan sonra** gidip gitmediği ölçülür. GEÇTİ için hepsi:
en az bir hareket komutu (`CMD_EVENT`) geldi · robot komuttan önce yerinde durdu · **her komuttan sonra 2 s içinde harekete geçti** (komut olayının telefona ulaştığı andan robotun 4 cm / 10° oynadığı ana kadar) · net hareket seçilen yönde (ileri/geri) · net mesafe 0,8–1,2 m · sonda ≥ 3 s durdu · kutu robot üzerinde · düşme yok.
Robot yol alıp 3 s durunca test kendiliğinden biter (120 s zaman aşımı).

## Kayıtlar ve değiştirilemezlik (lib/records)

Her test `Documents/records/<test_id>/` altına `report.json`, `events.jsonl`, `video.mp4` olarak yazılır; var olan kayıt üzerine yazılmaz.
`record_hash = SHA-256(kanonik report.json)`, her rapor önceki kaydın hash'ini taşır ve zincir `records/index.jsonl`'e yalnızca eklenerek yazılır.
Kayıtlar sayfası rapor hash'ini, olay/video dosyalarının hash'lerini ve zincir bağlantısını doğrular; sonuç elle "GEÇTİ" yapılırsa (hash yeniden hesaplansa bile) kayıt **✗ kayıt değiştirilmiş** görünür.

## Komutlar

```bash
flutter analyze
flutter test
flutter test tool/screenshots_test.dart   # docs/screenshots/*.png tasarım görüntülerini üretir
```

## Klasörler

```
lib/
  ble/         RobotLink (BLE + simülasyon), 2 s watchdog
  protocol/    GATT paketleri
  vision/      saf Dart ArUco tespiti, kalibrasyon, zemin düzlemi, 1 Hz hareket kararı,
               CameraSession (Debug/Test ortak kamera, video kaydı) (eşikler: vision/vision_config.dart)
  test_engine/ görevler, değerlendiriciler, otomatik bitiş, TestRunner (eşikler: thresholds.dart)
  records/     kayıt yazma, hash zinciri, doğrulama
  ui/          theme.dart (YTÜ renkleri), home_shell.dart, pages/, widgets/
assets/images/ ytu_logo.webp
```

## Görüntü hattı (lib/vision)

1. Kamera kareleri (720p, YUV420'nin Y düzlemi) ayrı bir isolate'te en fazla 15 Hz işlenir; meşgulken gelen kare düşürülür.
2. `aruco_detector.dart`: uyarlamalı eşik → kontur → dörtgen → 6x6 hücre okuma → `DICT_4X4_50` (native kütüphane yok; OpenCV ile karşılaştırıldı).
3. **Kalibre Et**: ID 0 marker kameraya dik, girilen mesafede tutulur → `fx = kenar_px · Z / 0,05 m` (telefonda saklanır).
4. Zemin düzlemi son ~90 kareden kestirilir: köşe ışınları doğru düzleme indirilince her karede 5 cm'lik kare çıkmalıdır. Robotun zemindeki x, y ve yön açısı bu düzlemden ölçülür.
5. Her saniye, ~1 s önceki ve son 0,4 s'lik pencerelerin **medyan** pozları karşılaştırılır (denge titremesi bastırılır): dönüş ≥ 15°/s → dönüyor (sol/sağ), hız ≥ 5 cm/s → hareket ediyor (ileri/geri), aksi hâlde dengede.

Robot marker'ı üst yüzeye **yere paralel**, marker'ın üst kenarı robotun **önüne** bakacak şekilde yapıştırılır (önizlemede kırmızı nokta = marker'ın sol üst köşesi, çizgi = ileri yönü).
