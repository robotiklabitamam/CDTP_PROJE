import 'package:cdtp_robot_app/audio/voice_announcer.dart';
import 'package:cdtp_robot_app/ble/fake_robot_link.dart';
import 'package:cdtp_robot_app/ble/robot_link.dart';
import 'package:cdtp_robot_app/main.dart';
import 'package:cdtp_robot_app/test_engine/test_trace.dart';
import 'package:cdtp_robot_app/protocol/robot_protocol.dart';
import 'package:cdtp_robot_app/ui/pages/control_page.dart';
import 'package:cdtp_robot_app/ui/widgets/result_view.dart';
import 'package:cdtp_robot_app/ui/widgets/status_bar.dart';
import 'package:cdtp_robot_app/vision/charge_monitor.dart';
import 'package:cdtp_robot_app/vision/vision_settings.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Link extends FakeRobotLink {
  void battery({required int pct, required int mv}) => onTelemetryBytes(
    TelemetryPacket(
      version: 1, seq: mv & 0xff, batteryPct: pct, charging: false, motorsEnabled: false, fault: false,
      tiltCdeg: 0, batteryMv: mv, robotMs: 0,
    ).encode(),
  );
}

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

  testWidgets('robot verisi yokken yüzde yerine çizgi, Ö3 içinde şarj kartı', (tester) async {
    await pumpApp(tester);
    expect(find.text('—%'), findsOneWidget);
    await tester.tap(find.widgetWithText(NavigationDestination, 'Test'));
    await tester.pump();
    await tester.tap(find.text('Ö3 · Otomatik şarj istasyonu'));
    await tester.pump();
    expect(find.textContaining('0/2 alt test'), findsOneWidget);
    await tester.tap(find.text('Ö1 · Denge ve temel hareket'));
    await tester.pump();
    expect(find.text('Şarj istasyonu', skipOffstage: false), findsNothing);
    await tester.tap(find.text('Ö3 · Otomatik şarj istasyonu'));
    await tester.pump();
    await tester.scrollUntilVisible(find.text('Şarj olmuyor'), 200, scrollable: find.byType(Scrollable).first);
    expect(find.textContaining('Işık görünmüyor'), findsOneWidget);
  });

  testWidgets('üst çubuk robotun pil yüzdesini gösterir, 0 mV ölçüm yok demektir', (tester) async {
    final link = _Link();
    final charge = ChargeMonitor();
    await tester.pumpWidget(MaterialApp(home: Scaffold(appBar: StatusBar(telemetry: link, charge: charge))));
    link.battery(pct: 64, mv: 11300);
    await tester.pump();
    expect(find.text('64%'), findsOneWidget);
    link.battery(pct: 0, mv: 0);
    await tester.pump();
    expect(find.text('—%'), findsOneWidget);
    charge.dispose();
    link.dispose();
    await tester.pumpWidget(const SizedBox());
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
      await tester.ensureVisible(find.text(label));
      await tester.pump();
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

    await tester.scrollUntilVisible(find.text('Testi Başlat'), 200, scrollable: find.byType(Scrollable).first);
    await tester.tap(find.text('Testi Başlat'));
    await tester.tap(find.text('Testi Bitir'));
    await tester.pump();
  });

  testWidgets('Test: Ö1 dört alt test, ön kontrol eksikken Testi Başlat pasif', (tester) async {
    await pumpApp(tester);
    await tester.tap(find.widgetWithText(NavigationDestination, 'Test'));
    await tester.pump();
    expect(find.textContaining('yakında'), findsNothing);
    for (final t in ['30 s statik denge', 'İleri git ve dur', 'Geri git ve dur', '±10° eğimden toparlanma']) {
      expect(find.text(t), findsOneWidget);
    }
    expect(find.textContaining('0/4 alt test · puan 0/20'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('BLE bağlı ve son 2 s içinde telemetri geldi'), 200, scrollable: find.byType(Scrollable).first);
    expect(find.text('Kamera açık ve robot marker\'ı (ID 0) görüntüde'), findsOneWidget);
    // Kutu marker'ı ve kalibrasyon şart değil.
    expect(find.textContaining('İlaç kutusu marker'), findsNothing);
    expect(find.text('Kalibrasyon yapıldı'), findsNothing);
    expect(find.byIcon(Icons.cancel_rounded), findsWidgets);
    await tester.scrollUntilVisible(find.text('Testi Başlat'), 200, scrollable: find.byType(Scrollable).first);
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

    final button = find.ancestor(of: find.text('Kalibre Et'), matching: find.bySubtype<ButtonStyleButton>()).first;
    tester.widget<ButtonStyleButton>(button).onPressed!();
    await tester.pumpAndSettle();
    expect(find.text('ID 0 görünmüyor'), findsOneWidget);

    await tester.enterText(find.descendant(of: find.byType(AlertDialog), matching: find.byType(TextField)), '50');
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

    // Bağlıyken Aç/Kapat ve DUR kaydırmadan görünür.
    await tester.tap(find.text('Robotu Aç'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(seconds: 1));
    for (final t in ['Robotu Kapat', 'İLERİ', 'SOL', 'DUR', 'SAĞ', 'GERİ']) {
      expect(tester.getRect(find.text(t)).bottom, lessThan(764), reason: t); // alt çubuğun üstünde
    }

    // Peş peşe dokunma tek komuttur.
    await tester.tap(find.text('İLERİ'));
    await tester.tap(find.text('İLERİ'));
    await tester.pump(const Duration(milliseconds: 200));
    await tester.tap(find.text('SOL'));
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.textContaining('İLERİ hareketini yapıyor'), findsOneWidget);
    // DUR basılı tutulurken bile (parmak kalkmadan) gider.
    final press = await tester.startGesture(tester.getCenter(find.text('DUR')));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.textContaining('İLERİ hareketini yapıyor'), findsNothing); // kilit kalktı
    await press.up(); // parmak kalkınca ikinci DUR gitmez
    await tester.pump(const Duration(milliseconds: 300));
    final pos = tester.state<ScrollableState>(find.byType(Scrollable).first).position;
    for (var i = 0; i < 4; i++) {
      pos.jumpTo(pos.maxScrollExtent);
      await tester.pump();
    }
    expect(find.text('Bağlantıyı Kes'), findsOneWidget);
    final rows = find.byIcon(Icons.check_circle_rounded);
    expect(rows, findsNWidgets(3)); // AÇ + İLERİ + DUR, ikişer değil birer kez
    expect(find.text('Telefon'), findsNWidgets(3));
    expect(find.text('60 ms'), findsNWidgets(3));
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
    expect(find.text('Kapalı'), findsOneWidget); // robot kapalı başlar
    await tester.tap(find.text('Robotu Aç'));
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Açık'), findsOneWidget);
    await tester.tap(find.text('Robotu Kapat'));
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump(const Duration(seconds: 1)); // sonraki telemetri
    expect(find.text('Kapalı'), findsOneWidget);
    expect(find.text('Robotu Aç'), findsOneWidget);

    await tester.tap(find.text('Yeniden Başlat'));
    await tester.pumpAndSettle();
    expect(find.text('ESP32 yeniden başlatılsın mı?'), findsOneWidget);
    expect(find.textContaining('Motorlar durur'), findsOneWidget);
    await tester.tap(find.text('Vazgeç'));
    await tester.pumpAndSettle();
  });

  testWidgets('Kontrol: robot yatıkken Robotu Aç reddedilir ve neden gösterilir', (tester) async {
    tester.view.physicalSize = const Size(1170, 2532);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final link = FakeRobotLink()..forcedTiltDeg = -52;
    final voice = VoiceAnnouncer();
    addTearDown(voice.dispose);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: ControlPage(link: link, voice: voice, simulationAvailable: false, onSimulationChanged: (_) {})),
    ));
    link.connect(const FoundDevice(id: FakeRobotLink.fakeId, name: 'sim', rssi: -40, isRobot: true));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump();
    // Kapalıyken yön tuşları kilitli, arayüz AÇ'a yönlendirir.
    expect(find.text('Kapalı'), findsOneWidget);
    expect(find.text('Robot kapalı'), findsOneWidget);
    await tester.tap(find.text('GERİ'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(link.commandLog, isEmpty);

    await tester.tap(find.text('Robotu Aç'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();
    expect(find.textContaining('Robot açılmadı: çok eğik (−52.0°)'), findsOneWidget);

    link.forcedTiltDeg = 2;
    await tester.tap(find.text('Robotu Aç'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Açık'), findsOneWidget);
    expect(find.textContaining('Robot açılmadı'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    link.dispose();
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('Kontrol: "Sesli bildirim" varsayılan açık, kapatınca kalıcı saklanır', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await pumpApp(tester);
    final sw = find.byKey(const Key('voice-switch'));
    await tester.scrollUntilVisible(sw, 200, scrollable: find.byType(Scrollable).first);
    expect(tester.widget<SwitchListTile>(sw).value, isTrue);
    await tester.ensureVisible(sw);
    await tester.pump();
    await tester.tap(sw);
    await tester.pump();
    expect(tester.widget<SwitchListTile>(sw).value, isFalse);
    final reloaded = VoiceAnnouncer();
    await reloaded.load();
    expect(reloaded.enabled, isFalse);
    reloaded.dispose();
  });

  testWidgets('Test: marker ID elle girilir, geçersizi reddedilir, kalıcı saklanır', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await pumpApp(tester);
    await tester.tap(find.widgetWithText(NavigationDestination, 'Test'));
    await tester.pump();
    final id = find.byKey(const Key('aruco-id'));
    await tester.scrollUntilVisible(id, 200, scrollable: find.byType(Scrollable).first);
    await tester.enterText(id, '50');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    expect(find.textContaining('ID 0–49 arasında olmalı'), findsOneWidget);
    expect((await VisionSettingsStore.load()).robotId, 0);

    await tester.enterText(id, '7');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    expect(find.textContaining('ID 0–49'), findsNothing);
    expect((await VisionSettingsStore.load()).robotId, 7);
    await tester.scrollUntilVisible(find.textContaining('robot marker\'ı (ID 7)'), -200, scrollable: find.byType(Scrollable).first);
    await tester.tap(find.widgetWithText(NavigationDestination, 'Kontrol'));
    await tester.pump();
  });

  // Uyarılar, hedef mesafe/açı, kabul aralığı ya da ölçülen mesafe/açı: "0,8–1,2 m", "75–105°", "0,98 m", "12 cm"…
  final rangeText = RegExp(r'\b1 m\b|0,5 m|90°|tutun|devril|0[.,]8.{0,3}1[.,]2|0[.,]4.{0,3}0[.,]6|75.{0,3}105|72.{0,3}108');
  Iterable<String> texts(WidgetTester tester) => tester
      .widgetList<RichText>(find.byType(RichText, skipOffstage: false))
      .map((w) => w.text.toPlainText());

  testWidgets('arayüzde uyarı, mesafe ve açı aralığı yazmaz (bütün sekmeler ve alt testler)', (tester) async {
    await pumpApp(tester);
    tester.view.physicalSize = const Size(1170, 12000); // hepsi tek seferde kurulsun
    await tester.pump();
    void check(String where) {
      for (final t in texts(tester)) {
        expect(rangeText.hasMatch(t), isFalse, reason: '$where: $t');
      }
    }

    for (final tab in ['Kontrol', 'Kayıtlar', 'Debug', 'Test']) {
      await tester.tap(find.widgetWithText(NavigationDestination, tab));
      await tester.pump(const Duration(milliseconds: 300));
      check(tab);
    }
    for (final g in TestGroup.values) {
      await tester.tap(find.text('${g.code} · ${g.title}'));
      await tester.pump();
      for (final t in g.subtests) {
        await tester.tap(find.text(t.title).first);
        await tester.pump();
        expect(texts(tester).any((x) => x.contains(t.criteria)), isTrue, reason: t.code);
        check(t.code);
      }
    }
    await tester.tap(find.widgetWithText(NavigationDestination, 'Kontrol'));
    await tester.pump();
  });

  testWidgets('sonuç tablosu: aralık, mesafe ve açı yok; "ölçülmedi" var (eski kayıtlar dahil)', (tester) async {
    const criteria = [
      Criterion(id: 'direction', label: 'Hareket yönü', measured: 'İleri (98 cm)', threshold: 'İleri', pass: true),
      Criterion(id: 'distance', label: 'Net mesafe', measured: '0,98 m', threshold: '0,8–1,2 m', pass: true),
      Criterion(id: 'amount', label: 'Dönüş açısı', measured: '60° sola', threshold: '72–108° sola', pass: false),
      Criterion(id: 'displacement', label: 'Yer değiştirme', measured: '3,1 cm', threshold: '< 10 cm', pass: true),
      Criterion(id: 'final_stop', label: 'Sonda durma', measured: 'oynama 1,2 cm', threshold: '≤ 4 cm', pass: true),
      Criterion(id: 'reaction', label: 'Tepki', measured: '0,62 s', threshold: '< 2 s', pass: true),
      Criterion.notMeasured(id: 'distance', label: 'Mesafe', measured: 'ölçülmedi', threshold: 'hedef ~1 m'),
    ];
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: CriteriaTable(criteria: criteria))));
    final all = texts(tester).toList();
    for (final t in all) {
      expect(RegExp(r'\d\s*(cm|m\b|°)').hasMatch(t), isFalse, reason: t);
    }
    expect(all, contains('İleri'));
    expect(all, contains('sağlanmadı'));
    expect(all, contains('0,62 s  ·  eşik < 2 s'));
    expect(all, contains('ölçülmedi · sonuca katılmadı'));
  });
}
