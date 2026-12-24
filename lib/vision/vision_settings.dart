import 'package:shared_preferences/shared_preferences.dart';

import 'aruco_dictionary.dart';
import 'vision_config.dart';

/// Kullanıcının uygulamadan değiştirebildiği ArUco ayarları (uygulama.md 6.1–6.2).
/// Telefonda saklanır ve her test raporuna yazılır.
class VisionSettings {
  const VisionSettings({
    this.robotId = VisionConfig.defaultRobotId,
    this.markerSizeCm = VisionConfig.markerSizeM * 100,
    this.cameraHeightCm = VisionConfig.defaultCameraHeightM * 100,
    this.markerReversed = true,
    this.trackBox = false,
  });

  /// İzlenecek tek marker'ın ID'si (elle girilir).
  final int robotId;

  /// Marker'ın gerçek kenar boyu (siyah çerçeve dahil).
  final double markerSizeCm;

  /// Kameranın marker düzleminden yaklaşık yüksekliği. Kesin olması gerekmez:
  /// zemin düzlemi kestiriminde gevşek bir ön bilgidir.
  final double cameraHeightCm;

  /// Marker'ın üst kenarı robotun **arkasına** mı bakıyor (yöne 180° eklenir).
  final bool markerReversed;

  /// İsteğe bağlı: ilaç kutusunun üstündeki ikinci marker (ID 1) da izlensin.
  final bool trackBox;

  double get markerSizeM => markerSizeCm / 100;
  double get cameraHeightM => cameraHeightCm / 100;

  /// Kutu marker'ı izleniyorsa ID'si. Robotun ID'siyle çakışıyorsa izlenmez.
  int? get boxId => trackBox && robotId != VisionConfig.boxId ? VisionConfig.boxId : null;

  static int get maxId => ArucoDict4x4.codes.length - 1;
  static const minMarkerCm = 0.5, maxMarkerCm = 30.0;
  static const minHeightCm = 20.0, maxHeightCm = 300.0;

  /// Kullanıcının yazdığı ID'yi doğrular: (değer, null) ya da (null, hata).
  static (int?, String?) parseId(String text) {
    final v = int.tryParse(text.trim());
    if (v == null) return (null, 'Tam sayı girin.');
    if (v < 0 || v > maxId) return (null, 'ID 0–$maxId arasında olmalı (DICT_4X4_50).');
    return (v, null);
  }

  static (double?, String?) parseCm(String text, double min, double max) {
    final v = double.tryParse(text.trim().replaceAll(',', '.'));
    if (v == null || !v.isFinite) return (null, 'Sayı girin.');
    if (v < min || v > max) return (null, '${_n(min)}–${_n(max)} cm arasında olmalı.');
    return (v, null);
  }

  static String _n(double v) => v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toString().replaceAll('.', ',');

  VisionSettings copyWith({
    int? robotId,
    double? markerSizeCm,
    double? cameraHeightCm,
    bool? markerReversed,
    bool? trackBox,
  }) => VisionSettings(
    robotId: robotId ?? this.robotId,
    markerSizeCm: markerSizeCm ?? this.markerSizeCm,
    cameraHeightCm: cameraHeightCm ?? this.cameraHeightCm,
    markerReversed: markerReversed ?? this.markerReversed,
    trackBox: trackBox ?? this.trackBox,
  );

  Map<String, Object?> toJson() => {
    'robot_id': robotId,
    'marker_size_cm': markerSizeCm,
    'camera_height_cm': cameraHeightCm,
    'marker_reversed': markerReversed,
    'track_box': trackBox,
  };
}

abstract final class VisionSettingsStore {
  static const _prefix = 'vision.settings.';

  /// Kayıt yoksa ya da bozuksa ilgili alan için varsayılan döner.
  static Future<VisionSettings> load() async {
    const d = VisionSettings();
    try {
      final p = await SharedPreferences.getInstance();
      double cm(String key, double fallback, double min, double max) {
        final v = p.getDouble('$_prefix$key');
        return v != null && v >= min && v <= max ? v : fallback;
      }

      final id = p.getInt('${_prefix}robotId');
      return VisionSettings(
        robotId: id != null && id >= 0 && id <= VisionSettings.maxId ? id : d.robotId,
        markerSizeCm: cm('markerSizeCm', d.markerSizeCm, VisionSettings.minMarkerCm, VisionSettings.maxMarkerCm),
        cameraHeightCm: cm('cameraHeightCm', d.cameraHeightCm, VisionSettings.minHeightCm, VisionSettings.maxHeightCm),
        markerReversed: p.getBool('${_prefix}markerReversed') ?? d.markerReversed,
        trackBox: p.getBool('${_prefix}trackBox') ?? d.trackBox,
      );
    } catch (_) {
      return d; // eklenti yok (ör. test ortamı)
    }
  }

  static Future<void> save(VisionSettings s) async {
    final p = await SharedPreferences.getInstance();
    await p.setInt('${_prefix}robotId', s.robotId);
    await p.setDouble('${_prefix}markerSizeCm', s.markerSizeCm);
    await p.setDouble('${_prefix}cameraHeightCm', s.cameraHeightCm);
    await p.setBool('${_prefix}markerReversed', s.markerReversed);
    await p.setBool('${_prefix}trackBox', s.trackBox);
  }
}
