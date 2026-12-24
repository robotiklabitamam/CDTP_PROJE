# ÇDTP Robot — Mobil Değerlendirme Uygulaması

YTÜ EEF ÇDTP "İki Tekerlekli Ev İçi Hasta Destek Robotu" projesinin mobil uygulaması (Flutter, hedef: iPhone).
Tam spesifikasyon: [`uygulama.md`](uygulama.md).

## Durum

| Sekme | Şu an |
|---|---|
| Kontrol | BLE tarama/bağlantı, **Robotu Aç / Kapat**, yön tuşları (bir basış = bir hareket: 1 m ya da 90°, robot kendisi durur) ve DUR, **Sesli bildirim** (robotun uyguladığı hareketi telefon Türkçe söyler), komut olayları. Test sürerken yalnızca DUR ve Robotu Kapat gönderilebilir. |
| Test | Şartname 8. bölüm: **Ö1** ve **Ö2**'nin 4'er alt testi. Her alt test otomatik **GEÇTİ = 5 / KALDI = 0**; oturum puanı __/20. Ö3 ve Ö5 "yakında".
| Kayıtlar | **Değerlendirme kayıt formu** (8.1: Ö1…Ö5 × 4 alt test, __/100), oturumlar, video, kriter tablosu, komut/tepki süreleri ve **bütünlük doğrulaması** (✓ / ✗). Düzenleme ve silme yok. |
| Debug (geçici) | Kamera + ArUco tespiti (DICT_4X4_50, 1080p; elle girilen tek ID), ArUco ayarları, isteğe bağlı **Kalibre Et**, 1 Hz hareket kararı, ham telemetri. |

## Testler (lib/test_engine)

Şartnamenin 8. bölümündeki ölçütler; her ölçüt dört adet 5 puanlık ikili alt testtir (ara puan yok).
Değerlendiriciler saf Dart'tır (`evaluators.dart`), eşiklerin hepsi `thresholds.dart`'tadır ve rapora da yazılır.

**Oturum:** Bir ölçütün dört alt testi bir oturumdur. Oturumda her alt test bir kez koşulur; tekrar için "Yeni Oturum" açılır (eski kayıtlar silinmez, formda her ölçütün son oturumu, puanda alt testin ilk denemesi sayılır).

**Ön kontrol** (hepsi sağlanmadan "Testi Başlat" pasif): BLE bağlı ve telemetri taze, robot açık, girilen ID'li robot marker'ı görüntüde. Kutu marker'ı ve kalibrasyon şart değildir.
Bütün alt testlerde |eğim| > 45° (düşme) olursa alt test kalır. Kutu marker'ı (ID 1) isteğe bağlıdır: izleniyorsa kutu düşünce (5 cm kayma ya da robot görünürken 1 s+ görünmeme) alt test kalır; izlenmiyorsa kriter "ölçülmedi" yazılır, sonucu etkilemez ve kutu gözle doğrulanır.

| Alt test | GEÇTİ koşulu (hepsi) | Otomatik bitiş |
|---|---|---|
| **Ö1.1** 30 s statik denge | süre ≥ 30 s (±2 s), marker en fazla 1 s kaybolur, yer değiştirme < 10 cm, \|eğim\| < 15° | 30 s dolunca |
| **Ö1.2** ~1 m ileri + 3 s dur | yön ileri, robot kendisi durur ve ≥ 3 s durur | yol alıp 3 s durunca |
| **Ö1.3** ~1 m geri + 3 s dur | yön geri, robot kendisi durur ve ≥ 3 s durur | yol alıp 3 s durunca |

**Ö1 otomatik:** Ö1.2/Ö1.3'te robotu uygulama sürer: başlangıç konumu ölçülünce (2 s) **tek** İLERİ/GERİ gönderir, robot ~1 m'yi kendisi ölçüp durur. DUR yalnız güvenlik için gider: 4 s içinde hareket yoksa ya da 12 s'de bitmezse (bu durumda KALDI); test elle bitirilirse de önce DUR gider. Bu komutlar "elle komut" sayılmaz (`manual_command_used` false), rapora `auto_drive` olarak yazılır. "Ö1.1 → Ö1.3 otomatik sırayla" açıkken bir alt test bitince 5 s geri sayımla sıradaki başlar; Ö1.4 elle eğme gerektirdiği için sıra orada durur.
| **Ö1.4** ±10° toparlanma | robot ≥ +7° ve ≥ −7°'ye eğik tutulup bırakılır; **ikisinde de** bırakıldıktan sonra 10 s içinde \|eğim\| ≤ 5° (2 ardışık paket) | iki yön ölçülünce |
| **Ö2.1–2.4** İLERİ / GERİ / SOLA / SAĞA | komut **eldivenden** ve doğru komut; **2 s içinde fiziksel tepki**; hareket doğru yöne; **eldivenden DUR** gelir ve robot komuttan sonra en geç 10 s içinde (DUR daha geç gelirse DUR + 2 s) durur; denge korunur | DUR'dan sonra robot durunca |

Notlar: Tepki süresi, `CMD_EVENT`'in telefona ulaştığı andan robotun 4 cm / 10° oynadığı ana kadardır. Ö1.4 eğimi 1 Hz telemetriden ölçülür (±1 s çözünürlük). **Mesafe ve dönüş açısı ölçülmez** ve karara girmez; raporda `pass: null` ve `not_measured` ile "ölçülmedi" yazılır. Şartname 5.2 uygulamanın mesafeyi (0,8–1,2 m) ölçmesini ister: bu madde uygulama dışında (ör. şerit metre) doğrulanmalıdır. El düzelince gelen DUR robotun ölçülü hareketini kesmediği için durma süresi komuttan sayılır.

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
  audio/       sesli bildirim (iOS konuşma sentezi, ios/Runner/AppDelegate.swift)
  protocol/    GATT paketleri
  vision/      saf Dart ArUco tespiti, kalibrasyon, zemin düzlemi, 1 Hz hareket kararı,
               CameraSession (Debug/Test ortak kamera, video kaydı) (eşikler: vision/vision_config.dart)
  test_engine/ görevler, değerlendiriciler, otomatik bitiş, TestRunner (eşikler: thresholds.dart)
  records/     kayıt yazma, hash zinciri, doğrulama
  ui/          theme.dart (YTÜ renkleri), home_shell.dart, pages/, widgets/
assets/images/ ytu_logo.webp
```

## Görüntü hattı (lib/vision)

1. Kamera kareleri (1080p, YUV420'nin Y düzlemi) ayrı bir isolate'te en fazla 15 Hz işlenir; meşgulken gelen kare düşürülür.
2. `aruco_detector.dart`: uyarlamalı eşik → kontur → dörtgen → 6x6 hücre okuma → `DICT_4X4_50` (native kütüphane yok; OpenCV ile karşılaştırıldı).
3. Kalibrasyon gerekmez (iPhone varsayılan odak uzaklığı). İsteğe bağlı **Kalibre Et**: marker kameraya dik, girilen mesafede tutulur → `fx = kenar_px · Z / marker kenarı` (telefonda saklanır).
4. Zemin düzlemi son ~90 kareden kestirilir: köşe ışınları doğru düzleme indirilince her karede marker boyunda kare çıkmalıdır; kamera yüksekliği (varsayılan 80 cm) gevşek ön bilgidir. Test sırasında düzlem bütün yolla iyileştirilir ve bütün pozlar yeniden hesaplanır. Robotun zemindeki x, y ve yön açısı bu düzlemden ölçülür.
5. Her saniye, ~1 s önceki ve son 0,4 s'lik pencerelerin **medyan** pozları karşılaştırılır (denge titremesi bastırılır): dönüş ≥ 15°/s → dönüyor (sol/sağ), hız ≥ 5 cm/s → hareket ediyor (ileri/geri), aksi hâlde dengede.

Robot marker'ı üst yüzeye **yere paralel** yapıştırılır. Robotun önü marker'ın alt kenarındaysa (şu anki robot) "Marker ters takılı" açık kalır. Önizlemede çizgi robotun önünü göstermelidir (kırmızı nokta = marker'ın sol üst köşesi).

Robot hareketin sonunda da kadrajda kalmalıdır (durma buradan anlaşılır). 80 cm'den dik bakışta görüş ≈ 105 × 59 cm: 1 m ancak sığar. Rahat izleme için aynı ID'yi ≥ 3 cm basıp (kenarı uygulamaya girin) kamerayı 1 m'ye çıkarın ya da gidiş yönüne ~25° eğin (bkz. `uygulama.md` 6.2).
