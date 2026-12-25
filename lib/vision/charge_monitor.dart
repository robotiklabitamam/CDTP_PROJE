import 'dart:async';

import 'package:camera/camera.dart';
import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';

import 'charge_light.dart';

/// İstasyon ışığından şarjı algılar ve **demo** pil yüzdesini yürütür.
///
/// Algılama gerçektir (kamera). Yüzde ölçüm değildir: açılışta %100'dür,
/// 30 dakikada boşalacak, şarjda 10 dakikada dolacak hızda değişir. Ekranda
/// "demo" etiketiyle gösterilir ve test kayıtlarına yazılmaz; kayıtlara
/// robotun telemetrisi girer.
class ChargeMonitor extends ChangeNotifier {
  ChargeMonitor({this.onChargingChanged}) {
    _lastTick = _clock.elapsed;
    _timer = Timer.periodic(const Duration(seconds: 1), (_) => _tick());
  }

  static const drainTime = Duration(minutes: 30);
  static const fillTime = Duration(minutes: 10);

  /// Renk bu kadar süre görülünce durum değişir.
  static const confirm = Duration(milliseconds: 500);

  /// Işığın bu kadar kısa süre seçilememesi sayımı bozmaz.
  static const maxGap = Duration(milliseconds: 300);

  static const _minInterval = Duration(milliseconds: 80);

  final void Function(bool charging)? onChargingChanged;

  final Stopwatch _clock = clock.stopwatch()..start();
  late final Timer _timer;
  late Duration _lastTick;
  Duration _lastFrame = -_minInterval;

  double _demoPct = 100;
  int get demoPct => _demoPct.round();

  bool _charging = false;
  bool get charging => _charging;

  Duration? _chargingSince;

  /// Şarjın algılandığı andan beri geçen süre.
  Duration get chargingFor {
    final s = _chargingSince;
    return s == null ? Duration.zero : _clock.elapsed - s;
  }

  ChargeLight _light = ChargeLight.none;
  Duration _lightSince = Duration.zero;
  Duration _lightLast = Duration.zero;

  /// Şu an görülen ışık; kamera ışığı görmüyorsa [ChargeLight.none].
  ChargeLight get light => _clock.elapsed - _lightLast > maxGap ? ChargeLight.none : _light;

  void onCameraImage(CameraImage image) {
    final t = _clock.elapsed;
    if (t - _lastFrame < _minInterval) return;
    _lastFrame = t;
    final patch = ChromaPatch.fromImage(image);
    if (patch != null) onLight(classifyChargeLight(patch));
  }

  /// Bir karede görülen ışık.
  void onLight(ChargeLight seen) {
    if (seen == ChargeLight.none) return;
    final t = _clock.elapsed;
    if (seen != _light || t - _lightLast > maxGap) {
      _light = seen;
      _lightSince = t;
      notifyListeners();
    }
    _lightLast = t;
    final now = seen == ChargeLight.red;
    if (now == _charging || t - _lightSince < confirm) return;
    _tick();
    _charging = now;
    _chargingSince = now ? t : null;
    notifyListeners();
    onChargingChanged?.call(now);
  }

  void _tick() {
    final t = _clock.elapsed;
    final dt = t - _lastTick;
    _lastTick = t;
    final full = _charging ? fillTime : -drainTime;
    _demoPct = (_demoPct + 100 * dt.inMicroseconds / full.inMicroseconds).clamp(0, 100);
    notifyListeners();
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }
}
