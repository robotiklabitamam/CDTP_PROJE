# ÇDTP Robot — Mobil Değerlendirme Uygulaması

YTÜ EEF ÇDTP "İki Tekerlekli Ev İçi Hasta Destek Robotu" projesinin mobil uygulaması (Flutter, hedef: iPhone).
Tam spesifikasyon: [`uygulama.md`](uygulama.md).

## Durum: tasarım aşaması

| Sekme | Şu an |
|---|---|
| Kontrol | BLE bağlantı kartı, yön tuşları ve DUR. Butonlar henüz bir şey yapmıyor. |
| Test | Görev seçimi, kamera alanı, sayaç, ön kontrol listesi. Butonlar henüz bir şey yapmıyor. |
| Kayıtlar | "Test yapılmadı" boş durumu. |
| Debug (geçici) | Kamera + **gerçek ArUco tespiti** (DICT_4X4_50, 5 cm; ID 0 robot, 1 ilaç kutusu, 2 şarj istasyonu), **Kalibre Et** (cm girilir), robotun 1 Hz hareket kararı (ileri/geri/sağ/sol/dengede). Telemetri hâlâ sahte. |

Üst çubuktaki eğim/şarj değerleri `lib/demo/demo_telemetry.dart` içindeki **sahte** kaynaktan gelir ("SİM" rozeti).

## Komutlar

```bash
flutter analyze
flutter test
flutter test tool/screenshots_test.dart   # docs/screenshots/*.png tasarım görüntülerini üretir
```

## Klasörler

```
lib/
  demo/        tasarım aşaması için sahte telemetri (adım 5'te RobotLink ile değişecek)
  vision/      saf Dart ArUco tespiti, kalibrasyon, zemin düzlemi, 1 Hz hareket kararı
               (eşikler: vision/vision_config.dart)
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
