import 'package:shared_preferences/shared_preferences.dart';

/// Kaydedilmiş kamera kalibrasyonu (uygulama.md 6.2).
class CameraCalibration {
  const CameraCalibration({
    required this.fxPerWidth,
    required this.distanceCm,
    required this.sidePx,
    required this.imageWidth,
    required this.imageHeight,
    required this.at,
  });

  /// fx / görüntünün uzun kenarı (çözünürlükten bağımsız).
  final double fxPerWidth;

  /// Kalibrasyonda girilen mesafe ve ölçülen kenar.
  final double distanceCm;
  final double sidePx;
  final int imageWidth;
  final int imageHeight;
  final DateTime at;

  double get fxPx => fxPerWidth * (imageWidth > imageHeight ? imageWidth : imageHeight);
}

abstract final class CalibrationStore {
  static const _prefix = 'vision.calibration.';

  static Future<CameraCalibration?> load() async {
    try {
      final p = await SharedPreferences.getInstance();
      final fx = p.getDouble('${_prefix}fxPerWidth');
      if (fx == null) return null;
      return CameraCalibration(
        fxPerWidth: fx,
        distanceCm: p.getDouble('${_prefix}distanceCm') ?? 0,
        sidePx: p.getDouble('${_prefix}sidePx') ?? 0,
        imageWidth: p.getInt('${_prefix}imageWidth') ?? 0,
        imageHeight: p.getInt('${_prefix}imageHeight') ?? 0,
        at: DateTime.tryParse(p.getString('${_prefix}at') ?? '') ?? DateTime.fromMillisecondsSinceEpoch(0),
      );
    } catch (_) {
      return null; // eklenti yok (ör. test ortamı)
    }
  }

  static Future<void> clear() async {
    try {
      final p = await SharedPreferences.getInstance();
      for (final k in ['fxPerWidth', 'distanceCm', 'sidePx', 'imageWidth', 'imageHeight', 'at']) {
        await p.remove('$_prefix$k');
      }
    } catch (_) {}
  }

  static Future<void> save(CameraCalibration c) async {
    final p = await SharedPreferences.getInstance();
    await p.setDouble('${_prefix}fxPerWidth', c.fxPerWidth);
    await p.setDouble('${_prefix}distanceCm', c.distanceCm);
    await p.setDouble('${_prefix}sidePx', c.sidePx);
    await p.setInt('${_prefix}imageWidth', c.imageWidth);
    await p.setInt('${_prefix}imageHeight', c.imageHeight);
    await p.setString('${_prefix}at', c.at.toIso8601String());
  }
}
