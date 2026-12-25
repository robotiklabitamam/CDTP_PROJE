import 'dart:io';
import 'dart:typed_data';

import 'package:cdtp_robot_app/vision/charge_light.dart';
import 'package:cdtp_robot_app/vision/charge_monitor.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';

typedef Ycc = (int, int, int);

/// 1080x1920 `420v` (iOS) karesi; renkler tam aralıkta verilir.
ChromaPatch scene(Ycc? Function(int x, int y) at) {
  const w = 1080, h = 1920, cw = w ~/ 2, ch = h ~/ 2;
  const wood = (150, -16, 24);
  final y = Uint8List(w * h), c = Uint8List(w * ch);
  for (var r = 0; r < ch; r++) {
    for (var q = 0; q < cw; q++) {
      final (yy, cb, cr) = at(q - cw ~/ 2, r - ch ~/ 2) ?? wood;
      final v = 16 + (yy * 219 / 255).round();
      for (final k in [0, 1, w, w + 1]) {
        y[r * 2 * w + q * 2 + k] = v;
      }
      c[r * w + q * 2] = 128 + (cb * 224 / 255).round();
      c[r * w + q * 2 + 1] = 128 + (cr * 224 / 255).round();
    }
  }
  return ChromaPatch.fromPlanes(
    width: w, height: h, yBytes: y, yStride: w,
    cbBytes: c, crBytes: c, crOffset: 1, cStride: w, cStep: 2, videoRange: true,
  )!;
}

Ycc? led(int x, int y, Ycc core, Ycc halo) {
  final d = x * x + y * y;
  return d <= 9 ? core : (d <= 49 ? halo : null);
}

void main() {
  group('istasyon ışığı', () {
    test('mavi', () {
      expect(classifyChargeLight(scene((x, y) => led(x, y, (242, 8, -22), (200, 30, -30)))), ChargeLight.blue);
    });
    test('kırmızı', () {
      expect(classifyChargeLight(scene((x, y) => led(x, y, (252, -8, 4), (140, -16, 58)))), ChargeLight.red);
    });
    test('ışık yoksa, kırmızı kablo ya da kare dışındaki ışık sayılmaz', () {
      expect(classifyChargeLight(scene((_, _) => null)), ChargeLight.none);
      expect(classifyChargeLight(scene((x, y) => x.abs() < 8 ? (120, -20, 80) : null)), ChargeLight.none);
      expect(classifyChargeLight(scene((x, y) => led(x - 200, y, (252, -8, 4), (140, -16, 58)))), ChargeLight.none);
    });

    // Gerçek video kareleri depoda tutulmaz: CHARGE_FRAMES=<klasör> ile koşulur.
    // Dosya adı <beklenen>_<ad>.yuv; içerik 1080x1920 NV12, tam aralık.
    final dir = Platform.environment['CHARGE_FRAMES'];
    test('gerçek kareler', skip: dir == null ? 'CHARGE_FRAMES verilmedi' : false, () {
      final files = Directory(dir!).listSync().whereType<File>().toList();
      final count = <String, int>{};
      for (final f in files) {
        final b = f.readAsBytesSync();
        const n = 1080 * 1920;
        final c = Uint8List.sublistView(b, n);
        final got = classifyChargeLight(ChromaPatch.fromPlanes(
          width: 1080, height: 1920, yBytes: b, yStride: 1080,
          cbBytes: c, crBytes: c, crOffset: 1, cStride: 1080, cStep: 2, videoRange: false,
        )!).name;
        final key = '${f.uri.pathSegments.last.split('_').first} -> $got';
        count[key] = (count[key] ?? 0) + 1;
      }
      // ignore: avoid_print
      print(count);
      expect(count.keys.where((k) => k == 'blue -> red' || k == 'red -> blue'), isEmpty);
    });
  });

  group('şarj durumu', () {
    void run(void Function(FakeAsync a, ChargeMonitor m, List<bool> events) body) => fakeAsync((a) {
          final events = <bool>[];
          final m = ChargeMonitor(onChargingChanged: events.add);
          body(a, m, events);
          m.dispose();
        });

    void show(FakeAsync a, ChargeMonitor m, ChargeLight l, int ms) {
      for (var t = 0; t < ms; t += 100) {
        m.onLight(l);
        a.elapse(const Duration(milliseconds: 100));
      }
    }

    test('kırmızı 0,5 s sürünce şarj başlar, mavi 0,5 s sürünce biter', () {
      run((a, m, events) {
        show(a, m, ChargeLight.blue, 1000);
        show(a, m, ChargeLight.red, 500);
        expect(m.charging, isFalse);
        show(a, m, ChargeLight.red, 100);
        expect(m.charging, isTrue);
        show(a, m, ChargeLight.blue, 400);
        expect(m.charging, isTrue);
        show(a, m, ChargeLight.blue, 200);
        expect(m.charging, isFalse);
        expect(events, [true, false]);
      });
    });

    test('tek karelik kırmızı ve araya giren mavi şarj saymaz', () {
      run((a, m, events) {
        for (var i = 0; i < 10; i++) {
          show(a, m, ChargeLight.red, 300);
          show(a, m, ChargeLight.blue, 100);
        }
        show(a, m, ChargeLight.red, 100);
        show(a, m, ChargeLight.none, 1000);
        show(a, m, ChargeLight.red, 100);
        expect(events, isEmpty);
      });
    });

    test('kamera başka yere bakınca şarj durumu korunur', () {
      run((a, m, _) {
        show(a, m, ChargeLight.red, 700);
        show(a, m, ChargeLight.none, 5000);
        expect(m.light, ChargeLight.none);
        expect(m.charging, isTrue);
      });
    });

    test('demo yüzde 30 dakikada biter, 10 dakikada dolar', () {
      run((a, m, _) {
        expect(m.demoPct, 100);
        a.elapse(const Duration(minutes: 15));
        expect(m.demoPct, 50);
        a.elapse(const Duration(minutes: 20));
        expect(m.demoPct, 0);
        show(a, m, ChargeLight.red, 600);
        a.elapse(const Duration(minutes: 5));
        expect(m.demoPct, closeTo(50, 1));
        a.elapse(const Duration(minutes: 6));
        expect(m.demoPct, 100);
      });
    });
  });
}
