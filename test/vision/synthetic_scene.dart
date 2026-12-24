import 'dart:math' as math;
import 'dart:typed_data';

import 'package:cdtp_robot_app/vision/aruco_detector.dart';
import 'package:cdtp_robot_app/vision/aruco_dictionary.dart';
import 'package:cdtp_robot_app/vision/geometry.dart';
import 'package:cdtp_robot_app/vision/vision_config.dart';

/// Testler için basit sahne: tripoddaki kamera ve yere paralel bir marker.
/// Varsayılan: 1080p telefon kamerası (f ≈ 1500 px), 0,8 m yükseklikte, 50°
/// aşağı bakıyor; 1 cm marker'lar bu düzende ~0,8 m'ye kadar okunur.
///
/// Dünya çerçevesi: X sağa, Y kameradan uzağa (ileri), Z yukarı. Kamera
/// (0, 0, [cameraHeight]) noktasında, +Y yönüne [tiltDeg] kadar aşağı bakar.
class SyntheticScene {
  SyntheticScene({
    this.width = 1920,
    this.height = 1080,
    this.f = 1500,
    this.cameraHeight = 0.8,
    this.tiltDeg = 50,
    this.markerSize = VisionConfig.markerSizeM,
    this.floor = 120,
  }) : _cx = width / 2;

  final int width;
  final int height;
  final double f;
  final double cameraHeight;
  final double tiltDeg;
  final double markerSize;
  final int floor;
  final double _cx;

  double get _sa => math.sin(tiltDeg * math.pi / 180);
  double get _ca => math.cos(tiltDeg * math.pi / 180);

  /// Dünya noktasını piksele izdüşürür.
  Pt project(double x, double y, double z) {
    final px = x, py = y, pz = z - cameraHeight;
    // Kamera eksenleri dünyada: x=(1,0,0), y=(0,-sa,-ca), z=(0,ca,-sa).
    final cx = px;
    final cy = -_sa * py - _ca * pz;
    final cz = _ca * py - _sa * pz;
    return Pt(_cx + f * cx / cz, height / 2 + f * cy / cz);
  }

  /// Marker'ın (yükseklik [z], merkez (x, y), yönelim [headingDeg], + = sola)
  /// dört köşesinin gerçek piksel konumu (sol üst, sağ üst, sağ alt, sol alt).
  List<Pt> markerCorners(double x, double y, double z, double headingDeg) {
    final s = markerSize / 2;
    return [
      for (final (lx, ly) in [(-s, s), (s, s), (s, -s), (-s, -s)]) _toWorld(lx, ly, x, y, z, headingDeg),
    ];
  }

  Pt _toWorld(double lx, double ly, double x, double y, double z, double headingDeg) {
    final th = headingDeg * math.pi / 180;
    final c = math.cos(th), sn = math.sin(th);
    return project(x + lx * c - ly * sn, y + lx * sn + ly * c, z);
  }

  /// Marker'ı, görüntünün yalnız [columns] sütunluk (tam yükseklikte) bir
  /// şeridinde render edip tespit eder ve köşeleri tam görüntü koordinatına
  /// taşır. Uzun kenar korunduğu için tespit eşikleri tam kareyle aynıdır,
  /// işlem ise çok daha hızlıdır. [blur]: Gauss bulanıklığı (px).
  /// Marker kadraja tam sığmıyorsa boş liste.
  List<DetectedMarker> detectStrip(
    ArucoDetector detector, {
    required int id,
    required double x,
    required double y,
    double z = 0,
    double headingDeg = 0,
    double blur = 1.0,
    double noise = 4,
    required math.Random rng,
    int columns = 240,
  }) {
    final c = markerCorners(x, y, z, headingDeg);
    if (c.any((p) => p.x < 3 || p.y < 3 || p.x > width - 4 || p.y > height - 4)) return const [];
    final cx = (c[0].x + c[2].x) / 2;
    final x0 = (cx - columns / 2).round().clamp(0, width - columns);
    final strip = SyntheticScene._strip(this, columns, x0);
    var img = strip.render(id: id, x: x, y: y, z: z, headingDeg: headingDeg);
    img = _blur(img, blur, c.map((p) => p.y).reduce(math.min).floor() - 40, c.map((p) => p.y).reduce(math.max).ceil() + 40);
    for (var i = 0; i < img.data.length; i++) {
      img.data[i] = (img.data[i] + (rng.nextDouble() - 0.5) * 2 * noise).round().clamp(0, 255);
    }
    return [
      for (final m in detector.detect(img)) DetectedMarker(m.id, [for (final p in m.corners) Pt(p.x + x0, p.y)]),
    ];
  }

  SyntheticScene._strip(SyntheticScene s, this.width, int x0)
    : height = s.height,
      f = s.f,
      cameraHeight = s.cameraHeight,
      tiltDeg = s.tiltDeg,
      markerSize = s.markerSize,
      floor = s.floor,
      _cx = s._cx - x0;

  static GrayImage _blur(GrayImage g, double sigma, int y0, int y1) {
    if (sigma <= 0) return g;
    final r = (3 * sigma).ceil();
    final k = [for (var i = -r; i <= r; i++) math.exp(-i * i / (2 * sigma * sigma))];
    final sum = k.reduce((a, b) => a + b);
    final w = g.width, h = g.height;
    final lo = math.max(0, y0 - r), hi = math.min(h, y1 + r);
    final tmp = Float64List(w * h);
    for (var y = lo; y < hi; y++) {
      for (var x = 0; x < w; x++) {
        var a = 0.0;
        for (var i = -r; i <= r; i++) {
          a += k[i + r] * g.data[y * w + (x + i).clamp(0, w - 1)];
        }
        tmp[y * w + x] = a / sum;
      }
    }
    for (var y = math.max(0, y0); y < math.min(h, y1); y++) {
      for (var x = 0; x < w; x++) {
        var a = 0.0;
        for (var i = -r; i <= r; i++) {
          a += k[i + r] * tmp[(y + i).clamp(lo, hi - 1) * w + x];
        }
        g.data[y * w + x] = (a / sum).round();
      }
    }
    return g;
  }

  /// Marker'ı render eder (2x2 alt örnekleme, isteğe bağlı gürültü).
  GrayImage render({
    required int id,
    required double x,
    required double y,
    double z = 0.3,
    double headingDeg = 0,
    double noise = 0,
    math.Random? rng,
  }) {
    final data = Uint8List(width * height)..fillRange(0, width * height, floor);
    final code = ArucoDict4x4.codes[id];
    final th = headingDeg * math.pi / 180;
    final c = math.cos(th), sn = math.sin(th);
    final cell = markerSize / 6;
    final outer = markerSize / 2 + cell; // beyaz kenar boşluğu dahil

    // Sınır kutusu.
    final box = [
      for (final (lx, ly) in [(-outer, outer), (outer, outer), (outer, -outer), (-outer, -outer)])
        _toWorld(lx, ly, x, y, z, headingDeg),
    ];
    final x0 = math.max(0, box.map((p) => p.x).reduce(math.min).floor() - 2);
    final x1 = math.min(width - 1, box.map((p) => p.x).reduce(math.max).ceil() + 2);
    final y0 = math.max(0, box.map((p) => p.y).reduce(math.min).floor() - 2);
    final y1 = math.min(height - 1, box.map((p) => p.y).reduce(math.max).ceil() + 2);

    for (var v = y0; v <= y1; v++) {
      for (var u = x0; u <= x1; u++) {
        var acc = 0.0;
        for (final (su, sv) in const [(0.25, 0.25), (0.75, 0.25), (0.25, 0.75), (0.75, 0.75)]) {
          final dx = (u + su - 0.5 - _cx) / f, dy = (v + sv - 0.5 - height / 2) / f;
          // Işın yönü (dünyada) = dx*xw + dy*yw + zw
          final rx = dx, ry = -_sa * dy + _ca, rz = -_ca * dy - _sa;
          if (rz >= 0) {
            acc += floor;
            continue;
          }
          final s = (z - cameraHeight) / rz;
          final ox = s * rx - x, oy = s * ry - y;
          final lx = ox * c + oy * sn, ly = -ox * sn + oy * c;
          acc += _shade(lx, ly, code, cell, outer);
        }
        data[v * width + u] = (acc / 4).round();
      }
    }
    if (noise > 0) {
      final r = rng ?? math.Random(0);
      for (var i = 0; i < data.length; i++) {
        data[i] = (data[i] + (r.nextDouble() - 0.5) * 2 * noise).round().clamp(0, 255);
      }
    }
    return GrayImage(data, width, height);
  }

  double _shade(double lx, double ly, int code, double cell, double outer) {
    if (lx.abs() > outer || ly.abs() > outer) return floor.toDouble();
    final half = markerSize / 2;
    if (lx.abs() > half || ly.abs() > half) return 235; // beyaz kenar
    final col = ((lx + half) / cell).floor().clamp(0, 5);
    final row = ((half - ly) / cell).floor().clamp(0, 5);
    if (row == 0 || col == 0 || row == 5 || col == 5) return 25;
    final bit = (code >> (15 - ((row - 1) * 4 + (col - 1)))) & 1;
    return bit == 1 ? 235 : 25;
  }
}
