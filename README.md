# ÇDTP Robot — Mobil Değerlendirme Uygulaması

YTÜ EEF ÇDTP "İki Tekerlekli Ev İçi Hasta Destek Robotu" projesinin mobil uygulaması (Flutter, hedef: iPhone).
Tam spesifikasyon: [`uygulama.md`](uygulama.md).

## Durum

| Sekme | Şu an |
|---|---|
| Kontrol | BLE tarama/bağlantı, yön tuşları ve DUR, komut olayları. Test sürerken yalnızca DUR gönderilebilir. |
| Test | Şartname 8. bölüm: **Ö1** ve **Ö2**'nin 4'er alt testi. Her alt test otomatik **GEÇTİ = 5 / KALDI = 0**; oturum puanı __/20. Ö3 ve Ö5 "yakında".
| Kayıtlar | **Değerlendirme kayıt formu** (8.1: Ö1…Ö5 × 4 alt test, __/100), oturumlar, video, kriter tablosu, komut/tepki süreleri ve **bütünlük doğrulaması** (✓ / ✗). Düzenleme ve silme yok. |
| Debug (geçici) | Kamera + ArUco tespiti (DICT_4X4_50, 1 cm, 1080p; ID 0 robot, 1 ilaç kutusu, 2 şarj istasyonu), **Kalibre Et**, 1 Hz hareket kararı, ham telemetri. |

## Testler (lib/test_engine)

Şartnamenin 8. bölümündeki ölçütler; her ölçüt dört adet 5 puanlık ikili alt testtir (ara puan yok).
Değerlendiriciler saf Dart'tır (`evaluators.dart`), eşiklerin hepsi `thresholds.dart`'tadır ve rapora da yazılır.

**Oturum:** Bir ölçütün dört alt testi bir oturumdur. Oturumda her alt test bir kez koşulur; tekrar için "Yeni Oturum" açılır (eski kayıtlar silinmez, formda her ölçütün son oturumu, puanda alt testin ilk denemesi sayılır).

**Ön kontrol** (hepsi sağlanmadan "Testi Başlat" pasif): BLE bağlı ve telemetri taze, robot (ID 0) ve kutu (ID 1) marker'ı görüntüde, kalibrasyon yapılmış, zemin düzlemi kestirilmiş.
Bütün alt testlerde: kutu düşerse (5 cm kayma ya da robot görünürken 1 s+ görünmeme) ve |eğim| > 45° (düşme) olursa alt test kalır.

| Alt test | GEÇTİ koşulu (hepsi) | Otomatik bitiş |
|---|---|---|
| **Ö1.1** 30 s statik denge | süre ≥ 30 s (±2 s), marker en fazla 1 s kaybolur, yer değiştirme < 10 cm, \|eğim\| < 15° | 30 s dolunca |
| **Ö1.2** ~1 m ileri + 3 s dur | yön ileri, net mesafe 0,8–1,2 m, sonda ≥ 3 s durma | yol alıp 3 s durunca |
| **Ö1.3** ~1 m geri + 3 s dur | yön geri, net mesafe 0,8–1,2 m, sonda ≥ 3 s durma | yol alıp 3 s durunca |

**Ö1 otomatik:** Ö1.2/Ö1.3'te robotu uygulama sürer: başlangıç konumu ölçülünce (2 s) İLERİ/GERİ gönderir, kamerada 0,95 m gidilince DUR gönderir (frenleme payı). 4 s içinde hareket yoksa ya da robot görünmez olursa DUR gönderilir; test elle bitirilirse de önce DUR gider. Bu komutlar "elle komut" sayılmaz (`manual_command_used` false), rapora `auto_drive` olarak yazılır. "Ö1.1 → Ö1.3 otomatik sırayla" açıkken bir alt test bitince 5 s geri sayımla sıradaki başlar; Ö1.4 elle eğme gerektirdiği için sıra orada durur.
| **Ö1.4** ±10° toparlanma | robot ≥ +7° ve ≥ −7°'ye eğik tutulup bırakılır; **ikisinde de** bırakıldıktan sonra 10 s içinde \|eğim\| ≤ 5° (2 ardışık paket) | iki yön ölçülünce |
| **Ö2.1–2.4** İLERİ / GERİ / SOLA / SAĞA | komut **eldivenden** ve doğru komut; **2 s içinde fiziksel tepki**; ileri/geri 0,4–0,6 m, dönüş 72–108° doğru yöne; ardından **eldivenden DUR** ve DUR'dan 2 s sonra robot hareketsiz; denge korunur | DUR'dan sonra robot durunca |

Notlar: Tepki süresi, `CMD_EVENT`'in telefona ulaştığı andan robotun 4 cm / 10° oynadığı ana kadardır. Ö1.4 eğimi 1 Hz telemetriden ölçülür (±1 s çözünürlük). "Yaklaşık 0,5 m / 90°" toleransı şartnamede yazmadığı için Ö1'deki 1 m ± %20 ile aynı oran seçildi (`thresholds.dart`).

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
4. Zemin düzlemi son ~90 kareden kestirilir: köşe ışınları doğru düzleme indirilince her karede 1 cm'lik kare çıkmalıdır. Robotun zemindeki x, y ve yön açısı bu düzlemden ölçülür.
5. Her saniye, ~1 s önceki ve son 0,4 s'lik pencerelerin **medyan** pozları karşılaştırılır (denge titremesi bastırılır): dönüş ≥ 15°/s → dönüyor (sol/sağ), hız ≥ 5 cm/s → hareket ediyor (ileri/geri), aksi hâlde dengede.

Robot marker'ı üst yüzeye **yere paralel**, marker'ın üst kenarı robotun **önüne** bakacak şekilde yapıştırılır (önizlemede kırmızı nokta = marker'ın sol üst köşesi, çizgi = ileri yönü).
