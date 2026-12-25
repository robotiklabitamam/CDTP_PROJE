import 'dart:async';

import 'package:camera/camera.dart';
import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';

import 'charge_light.dart';

/// İstasyondaki kartın ışığından (kamera) şarjı algılar ve süresini sayar.
class ChargeMonitor extends ChangeNotifier {
  ChargeMonitor({this.onChargingChanged}) {
    // Süre ve "ışık görünmüyor" yazısı kare gelmese de güncellensin.
    _timer = Timer.periodic(const Duration(seconds: 1), (_) => notifyListeners());
  }

  /// Renk bu kadar süre görülünce durum değişir.
  static const confirm = Duration(milliseconds: 500);

  /// Işığın bu kadar kısa süre seçilememesi sayımı bozmaz.
  static const maxGap = Duration(milliseconds: 300);

  static const _minInterval = Duration(milliseconds: 80);

  final void Function(bool charging)? onChargingChanged;

  final _samples = StreamController<(Duration, ChargeLight)>.broadcast(sync: true);

  /// Işığın seçildiği her kare (zaman: [now]); test kaydı bunu dinler.
  Stream<(Duration, ChargeLight)> get samples => _samples.stream;

  Duration get now => _clock.elapsed;

  final Stopwatch _clock = clock.stopwatch()..start();
  late final Timer _timer;
  Duration _lastFrame = -_minInterval;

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
    _samples.add((t, seen));
    if (seen != _light || t - _lightLast > maxGap) {
      _light = seen;
      _lightSince = t;
      notifyListeners();
    }
    _lightLast = t;
    final now = seen == ChargeLight.red;
    if (now == _charging || t - _lightSince < confirm) return;
    _charging = now;
    _chargingSince = now ? t : null;
    notifyListeners();
    onChargingChanged?.call(now);
  }

  @override
  void dispose() {
    _timer.cancel();
    _samples.close();
    super.dispose();
  }
}
