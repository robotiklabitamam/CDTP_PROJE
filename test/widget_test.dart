import 'package:cdtp_robot_app/main.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  Future<void> pumpApp(WidgetTester tester) async {
    // iPhone 14/15 boyutu (390 x 844 pt).
    tester.view.physicalSize = const Size(1170, 2532);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const CdtpApp());
    await tester.pump();
  }

  testWidgets('dört sekme gezilebiliyor ve her sayfada logo var', (tester) async {
    await pumpApp(tester);

    for (final tab in ['Kontrol', 'Test', 'Kayıtlar', 'Debug']) {
      await tester.tap(find.widgetWithText(NavigationDestination, tab));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.bySemanticsLabel('Yıldız Teknik Üniversitesi logosu'), findsWidgets);
    }
  });

  testWidgets('Kayıtlar sayfasında kayıt yoksa "Test yapılmadı" yazıyor', (tester) async {
    await pumpApp(tester);
    await tester.tap(find.widgetWithText(NavigationDestination, 'Kayıtlar'));
    await tester.pump();
    expect(find.text('Test yapılmadı'), findsOneWidget);
  });

  testWidgets('Kontrol ve Test butonları basılınca hata vermiyor', (tester) async {
    await pumpApp(tester);
    for (final label in ['Cihaz Ara', 'Bağlan', 'İLERİ', 'DUR']) {
      await tester.tap(find.text(label));
      await tester.pump();
    }

    await tester.tap(find.widgetWithText(NavigationDestination, 'Test'));
    await tester.pump();
    await tester.tap(find.text('Ö2 · Giyilebilir eldivenle komut'));
    await tester.pump();
    expect(find.text('SOLA DÖN komutu'), findsOneWidget);
    await tester.tap(find.text('SOLA DÖN komutu'));
    await tester.pump();
    expect(find.textContaining('Ö2.3 · Eldivenden SOLA DÖN'), findsOneWidget);

    await tester.scrollUntilVisible(find.text('Testi Başlat'), 200);
    await tester.tap(find.text('Testi Başlat'));
    await tester.tap(find.text('Testi Bitir'));
    await tester.pump();
  });

  testWidgets('Test: Ö1 dört alt test, ön kontrol eksikken Testi Başlat pasif', (tester) async {
    await pumpApp(tester);
    await tester.tap(find.widgetWithText(NavigationDestination, 'Test'));
    await tester.pump();
    expect(find.text('Ö3 · Otomatik şarj istasyonu (yakında)'), findsOneWidget);
    for (final t in ['30 s statik denge', '~1 m ileri + 3 s dur', '~1 m geri + 3 s dur', '±10° eğimden toparlanma']) {
      expect(find.text(t), findsOneWidget);
    }
    expect(find.textContaining('0/4 alt test · puan 0/20'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Kalibrasyon yapıldı'), 200);
    expect(find.text('BLE bağlı ve son 2 s içinde telemetri geldi'), findsOneWidget);
    expect(find.byIcon(Icons.cancel_rounded), findsWidgets);
    await tester.scrollUntilVisible(find.text('Testi Başlat'), 200);
    final start = find.ancestor(of: find.text('Testi Başlat'), matching: find.bySubtype<ButtonStyleButton>());
    expect(tester.widget<ButtonStyleButton>(start).onPressed, isNull);
    final stop = find.ancestor(of: find.text('Testi Bitir'), matching: find.bySubtype<ButtonStyleButton>());
    expect(tester.widget<ButtonStyleButton>(stop).onPressed, isNull);
    await tester.tap(find.widgetWithText(NavigationDestination, 'Kontrol'));
    await tester.pump();
  });

  testWidgets('Debug sekmesi kamera olmayan ortamda mesaj gösteriyor', (tester) async {
    await pumpApp(tester);
    await tester.tap(find.widgetWithText(NavigationDestination, 'Debug'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    // Platform kanalının (kamera eklentisi yok) cevabı gerçek zamanlı gelir.
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 200)));
    await tester.pump();
    expect(find.textContaining('Bu platformda kamera desteklenmiyor'), findsOneWidget);
    // Sekmeden çıkınca kamera ve zamanlayıcı kapanmalı.
    await tester.tap(find.widgetWithText(NavigationDestination, 'Kontrol'));
    await tester.pump();
  });

  testWidgets('Kalibre Et: marker görünmüyorsa uyarı veriyor', (tester) async {
    await pumpApp(tester);
    await tester.tap(find.widgetWithText(NavigationDestination, 'Debug'));
    await tester.pump();
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 200)));
    await tester.pump();

    final button = find.ancestor(of: find.text('Kalibre Et'), matching: find.bySubtype<ButtonStyleButton>());
    tester.widget<ButtonStyleButton>(button).onPressed!();
    await tester.pumpAndSettle();
    expect(find.text('ID 0 görünmüyor'), findsOneWidget);

    await tester.enterText(find.byType(TextField), '50');
    await tester.tap(find.text('Uygula'));
    await tester.pump();
    expect(find.textContaining('yeterince görülmedi'), findsOneWidget);

    await tester.tap(find.text('Vazgeç'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(NavigationDestination, 'Kontrol'));
    await tester.pump();
  });

  testWidgets('Kontrol: simülasyonda Cihaz Ara → Bağlan → İLERİ → olay listesi', (tester) async {
    await pumpApp(tester);
    expect(find.text('Bağlı değil'), findsWidgets);

    await tester.tap(find.text('Cihaz Ara'));
    await tester.pump(const Duration(seconds: 2));
    expect(find.text('CDTP-ROBOT (simülasyon)'), findsOneWidget);

    await tester.tap(find.text('Bağlan'));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('Bağlı'), findsWidgets);
    expect(find.text('Bağlantıyı Kes'), findsOneWidget);

    await tester.tap(find.text('İLERİ'));
    await tester.pump(const Duration(milliseconds: 200));
    await tester.scrollUntilVisible(find.text('Telefon'), 200);
    expect(find.text('İLERİ'), findsNWidgets(2)); // buton + olay satırı
    expect(find.text('60 ms'), findsOneWidget);
    expect(find.byIcon(Icons.check_circle_rounded), findsOneWidget);
  });

  testWidgets('Kontrol: Robotu Kapat → durum Kapalı, Robotu Aç görünür', (
    tester,
  ) async {
    await pumpApp(tester);
    await tester.tap(find.text('Cihaz Ara'));
    await tester.pump(const Duration(seconds: 2));
    await tester.tap(find.text('Bağlan'));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 100));

    await tester.scrollUntilVisible(find.byKey(const Key('power-toggle')), 200);
    await tester.ensureVisible(find.byKey(const Key('power-toggle')));
    await tester.pump();
    expect(find.text('Açık'), findsOneWidget);
    await tester.tap(find.text('Robotu Kapat'));
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump(const Duration(seconds: 1)); // sonraki telemetri
    expect(find.text('Kapalı'), findsOneWidget);
    expect(find.text('Robotu Aç'), findsOneWidget);

    await tester.tap(find.text('Yeniden Başlat'));
    await tester.pumpAndSettle();
    expect(find.text('ESP32 yeniden başlatılsın mı?'), findsOneWidget);
    await tester.tap(find.text('Vazgeç'));
    await tester.pumpAndSettle();
  });
}
