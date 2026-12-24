import 'dart:collection';
import 'dart:math' as math;

import 'aruco_detector.dart';
import 'geometry.dart';
import 'vision_config.dart';

/// Kamera iç parametreleri (basit iğne deliği modeli, kare piksel).
///
/// Uygulama.md 6.2: `fx = s_px · Z / S`; görüntü merkezi optik merkez kabul edilir.
class CameraIntrinsics {
  const CameraIntrinsics({required this.fx, required this.cx, required this.cy});

  /// Görüntü boyutundan ve "fx / uzun kenar" oranından üretir. Oran saklandığı
  /// için kalibrasyon farklı çözünürlüklerde de geçerli kalır.
  factory CameraIntrinsics.fromRatio(double fxPerWidth, int width, int height) => CameraIntrinsics(
        fx: fxPerWidth * math.max(width, height),
        cx: width / 2,
        cy: height / 2,
      );

  final double fx;
  final double cx;
  final double cy;
}

/// Kalibrasyon: kullanıcı marker'ı kameraya bakacak şekilde bilinen mesafeye koyar.
/// `fx = s_px · Z / S`. Dönüş "fx / uzun kenar" oranıdır.
double calibrateFxPerWidth({
  required double meanSidePx,
  required double distanceM,
  required double markerSizeM,
  required int width,
  required int height,
}) =>
    meanSidePx * distanceM / markerSizeM / math.max(width, height);

/// Bir marker'ın kameraya göre pozu.
///
/// Marker çerçevesi OpenCV ile aynı: X sağa, Y marker'ın üst kenarına doğru,
/// Z marker yüzeyinden dışarı (kameraya doğru). Robotta marker üst yüzeye yere
/// paralel yapıştırılır; Z = yukarı, Y = marker'ın üst kenarının baktığı yöndür. Bu
/// yön robotun önü ya da (marker ters takılıysa) arkası olabilir; düzeltmeyi
/// `RobotTracker.markerReversed` yapar.
class MarkerPose {
  const MarkerPose(this.r, this.t);

  /// Dönme matrisi (satır düzeninde 3x3): marker → kamera.
  final List<double> r;

  /// Marker merkezinin kamera çerçevesindeki konumu (metre).
  final List<double> t;

  double get distance => math.sqrt(t[0] * t[0] + t[1] * t[1] + t[2] * t[2]);

  /// Marker yüzeyinin normali (kameraya doğru), kamera çerçevesinde.
  List<double> get normal => [r[2], r[5], r[8]];

  /// Dört köşeden poz (homografi ayrıştırma). Başarısızsa null.
  static MarkerPose? estimate(DetectedMarker m, CameraIntrinsics k, double sizeM) {
    final s = sizeM / 2;
    // Köşe sırası: sol üst, sağ üst, sağ alt, sol alt (OpenCV ile aynı nesne noktaları).
    final obj = [Pt(-s, s), Pt(s, s), Pt(s, -s), Pt(-s, -s)];
    final img = [for (final c in m.corners) Pt((c.x - k.cx) / k.fx, (c.y - k.cy) / k.fx)];
    final hm = Homography.fromPoints(obj, img);
    if (hm == null) return null;
    final h = hm.h;

    var h1 = [h[0], h[3], h[6]];
    var h2 = [h[1], h[4], h[7]];
    var h3 = [h[2], h[5], h[8]];
    final n1 = _norm(h1), n2 = _norm(h2);
    if (n1 < 1e-12 || n2 < 1e-12) return null;
    var lambda = 2 / (n1 + n2);
    if (h3[2] * lambda < 0) lambda = -lambda; // marker kameranın önünde
    h1 = [for (final v in h1) v * lambda];
    h2 = [for (final v in h2) v * lambda];
    h3 = [for (final v in h3) v * lambda];

    // Gram–Schmidt ile ortonormal yap.
    final r1 = _unit(h1);
    final dot = r1[0] * h2[0] + r1[1] * h2[1] + r1[2] * h2[2];
    final r2 = _unit([h2[0] - dot * r1[0], h2[1] - dot * r1[1], h2[2] - dot * r1[2]]);
    final r3 = [
      r1[1] * r2[2] - r1[2] * r2[1],
      r1[2] * r2[0] - r1[0] * r2[2],
      r1[0] * r2[1] - r1[1] * r2[0],
    ];
    return MarkerPose(
      [r1[0], r2[0], r3[0], r1[1], r2[1], r3[1], r1[2], r2[2], r3[2]],
      h3,
    );
  }

  static double _norm(List<double> v) => math.sqrt(v[0] * v[0] + v[1] * v[1] + v[2] * v[2]);
}

/// Robotun zemin düzlemindeki 2B pozu.
///
/// Eksenler: `x` görüntüde sağa, `y` kameradan uzağa (zemin üzerinde), metre.
/// `yaw`: ileri yönün +y'ye göre açısı, + = sola (yukarıdan bakınca
/// saat yönünün tersi), radyan.
class GroundPose {
  const GroundPose(this.x, this.y, this.yaw);
  final double x;
  final double y;
  final double yaw;
}

/// Marker üst yüzeylerinin oluşturduğu düzlem (kamera çerçevesinde): `n · P = d`.
class GroundPlane {
  GroundPlane(List<double> normal, this.d) : n = _unit(normal) {
    // Düzlem tabanı: e1 = kameranın x ekseninin düzleme izdüşümü, e2 = n × e1.
    final dot = n[0];
    e1 = _unit([1 - dot * n[0], -dot * n[1], -dot * n[2]]);
    e2 = [
      n[1] * e1[2] - n[2] * e1[1],
      n[2] * e1[0] - n[0] * e1[2],
      n[0] * e1[1] - n[1] * e1[0],
    ];
  }

  final List<double> n;
  final double d;
  late final List<double> e1;
  late final List<double> e2;

  /// Pikseli kamera ışınıyla düzleme indirir; düzlem koordinatı (e1, e2).
  Pt? toPlane(Pt pixel, CameraIntrinsics k) {
    final rx = (pixel.x - k.cx) / k.fx, ry = (pixel.y - k.cy) / k.fx;
    final den = n[0] * rx + n[1] * ry + n[2];
    if (den.abs() < 1e-9) return null;
    final l = d / den;
    if (l <= 0) return null;
    final px = l * rx, py = l * ry, pz = l;
    return Pt(px * e1[0] + py * e1[1] + pz * e1[2], px * e2[0] + py * e2[1] + pz * e2[2]);
  }

  /// Marker köşelerinden zemin pozu: konum = köşelerin ortalaması,
  /// ileri yön = alt kenar ortasından üst kenar ortasına (marker'ın kendi yönü).
  GroundPose? poseOf(DetectedMarker m, CameraIntrinsics k) {
    final p = <Pt>[];
    for (final c in m.corners) {
      final q = toPlane(c, k);
      if (q == null) return null;
      p.add(q);
    }
    final cx = (p[0].x + p[1].x + p[2].x + p[3].x) / 4;
    final cy = (p[0].y + p[1].y + p[2].y + p[3].y) / 4;
    // Üst kenar (0-1) ortası − alt kenar (3-2) ortası; ayrıca sağ − sol kenar
    // vektörünü 90° çevirip ekle (iki ölçümün ortalaması).
    final fx1 = (p[0].x + p[1].x - p[3].x - p[2].x) / 2;
    final fy1 = (p[0].y + p[1].y - p[3].y - p[2].y) / 2;
    final rx = (p[1].x + p[2].x - p[0].x - p[3].x) / 2;
    final ry = (p[1].y + p[2].y - p[0].y - p[3].y) / 2;
    // Sağ vektörü (rx, ry) sola 90° çevrilince ileri: (−ry, rx).
    final fx = fx1 - ry, fy = fy1 + rx;
    return GroundPose(cx, cy, math.atan2(-fx, fy));
  }
}

/// Zemin düzlemini karelerden kestirir.
///
/// Tek karede küçük (1 cm) marker'ın eğimi ±30°'den fazla saçılabilir (küçük düzlemsel
/// hedefin bilinen belirsizliği). Kamera sabit ve zemin düz olduğundan düzlem
/// sabittir; bu yüzden bütün kareler birlikte kullanılır: doğru düzlemde, köşe
/// ışınları düzleme indirildiğinde her karede kenarı [markerSize] olan bir kare
/// çıkmalıdır. Düzlem (normalin 2 açısı + uzaklık) bu kısıtla, sönümlü
/// Gauss–Newton ile çözülür.
///
/// Kalibrasyonsuz çalışma: mesafe ölçeği marker'ın bilinen boyundan gelir;
/// odak uzaklığındaki hata robotun yol boyunca büyüyüp küçülen görüntüsüyle
/// büyük ölçüde telafi edilir. [heightM] (kameranın düzleme uzaklığı) yalnız
/// gevşek bir ön bilgidir.
///
/// Test sırasında ([accumulate]) görüntünün her bölgesinden kareler saklanır:
/// robotun gidip geldiği yolun tamamı düzlemi bağlar. Durağan marker'ın eğim
/// belirsizliği (aynalı çözüm) robot hareket edince böyle çözülür.
class PlaneEstimator {
  PlaneEstimator({
    this.window = 90,
    this.minSamples = 8,
    this.markerSize = VisionConfig.markerSizeM,
    this.heightM = VisionConfig.defaultCameraHeightM,
    this.refitEvery = 5,
  });

  final int window;
  final int minSamples;
  final int refitEvery;
  double markerSize;
  double heightM;

  /// Kenar uzunluğunun göreli ölçüm hatası ve yükseklik ön bilgisinin gevşekliği.
  static const _sideSigma = 0.03;
  static const _heightSigma = 0.20;

  /// [accumulate] açıkken görüntü bölgesi (normalize ışın adımı) başına saklanan kare.
  static const _cellStep = 0.07;
  static const _perCell = 12;

  final _recent = ListQueue<_PlaneSample>();
  final _cells = <(int, int), ListQueue<_PlaneSample>>{};
  bool _accumulate = false;
  GroundPlane? _plane;
  int _sinceFit = 0;

  /// Düzlem her yeniden kestirildiğinde artar (eski pozlar yeniden hesaplanmalı).
  int version = 0;

  /// true yapılınca eski kareler atılır ve bundan sonrakilerin hepsi temsil edilir.
  bool get accumulate => _accumulate;
  set accumulate(bool v) {
    if (v) clear();
    _accumulate = v;
    _cells.clear();
  }

  void clear() {
    _recent.clear();
    _cells.clear();
    _plane = null;
    _sinceFit = 0;
  }

  int get sampleCount => _recent.length;

  GroundPlane? get plane => _plane;

  void add(MarkerPose pose, DetectedMarker m, CameraIntrinsics k) {
    final s = _PlaneSample(pose, [
      for (final c in m.corners) ...[(c.x - k.cx) / k.fx, (c.y - k.cy) / k.fx],
    ]);
    _recent.add(s);
    if (_recent.length > window) _recent.removeFirst();
    if (_accumulate) {
      final (x, y) = s.center;
      final cell = _cells[((x / _cellStep).floor(), (y / _cellStep).floor())] ??= ListQueue();
      cell.add(s);
      if (cell.length > _perCell) cell.removeFirst();
    }
    if (_recent.length < minSamples) return;
    if (_plane != null && ++_sinceFit < refitEvery) return;
    refit();
  }

  /// Düzlemi eldeki bütün karelerle yeniden çözer.
  void refit() {
    if (_recent.length < minSamples) return;
    _sinceFit = 0;
    final samples = _accumulate ? [for (final c in _cells.values) ...c] : _recent.toList();
    final current = _plane;
    var best = _solve(current ?? _initial(samples), samples);
    // Aynalı çözüm: küçük marker'da bakış ışınına göre ters eğik düzlem de aynı
    // kısalmayı verir. Belirgin daha iyi oturuyorsa ona geçilir.
    final mirrored = _solve(_mirror(best.$1, samples), samples);
    if (mirrored.$2 < best.$2 * 0.97) best = mirrored;
    _plane = best.$1;
    version++;
  }

  GroundPlane _initial(List<_PlaneSample> samples) {
    var nx = 0.0, ny = 0.0, nz = 0.0;
    for (final q in samples) {
      final n = q.pose.normal;
      nx += n[0];
      ny += n[1];
      nz += n[2];
    }
    final n = _unit([nx, ny, nz]);
    return GroundPlane(n, median([
      for (final q in samples) n[0] * q.pose.t[0] + n[1] * q.pose.t[1] + n[2] * q.pose.t[2],
    ]));
  }

  static GroundPlane _mirror(GroundPlane p, List<_PlaneSample> samples) {
    final v = _unit([
      median(samples.map((s) => s.center.$1)),
      median(samples.map((s) => s.center.$2)),
      1,
    ]);
    final dot = p.n[0] * v[0] + p.n[1] * v[1] + p.n[2] * v[2];
    return GroundPlane([for (var i = 0; i < 3; i++) 2 * dot * v[i] - p.n[i]], p.d);
  }

  /// Kalan vektörü: her kare için 4 kenar ve 2 köşegenin göreli hatası + yükseklik ön bilgisi.
  List<double> _residuals(List<double> n, double d, List<_PlaneSample> samples) {
    final out = <double>[];
    final p = List<double>.filled(12, 0);
    double err(int i, int j, double expected) {
      final dx = p[3 * i] - p[3 * j], dy = p[3 * i + 1] - p[3 * j + 1], dz = p[3 * i + 2] - p[3 * j + 2];
      final r = (math.sqrt(dx * dx + dy * dy + dz * dz) / expected - 1) / _sideSigma;
      // Büyük hatalı (yanlış köşeli) kareler sonucu sürüklemesin (Huber benzeri).
      return r.abs() <= 3 ? r : r.sign * math.sqrt(3 * (2 * r.abs() - 3));
    }

    final diag = markerSize * math.sqrt2;
    for (final s in samples) {
      for (var i = 0; i < 4; i++) {
        final rx = s.rays[2 * i], ry = s.rays[2 * i + 1];
        final l = d / (n[0] * rx + n[1] * ry + n[2]);
        p[3 * i] = l * rx;
        p[3 * i + 1] = l * ry;
        p[3 * i + 2] = l;
      }
      out
        ..add(err(0, 1, markerSize))
        ..add(err(1, 2, markerSize))
        ..add(err(2, 3, markerSize))
        ..add(err(3, 0, markerSize))
        ..add(err(0, 2, diag))
        ..add(err(1, 3, diag));
    }
    out.add(math.log(math.max(d.abs(), 1e-6) / heightM) / _heightSigma);
    return out;
  }

  static double _cost(List<double> r) => r.fold(0.0, (a, v) => a + v * v);

  (GroundPlane, double) _solve(GroundPlane start, List<_PlaneSample> samples) {
    var n = start.n;
    var d = start.d;
    var r0 = _residuals(n, d, samples);
    var cost = _cost(r0);
    var damping = 1e-3;
    for (var iter = 0; iter < 12; iter++) {
      // n'ye dik iki birim vektör (u, v) üzerinden küçük açılarla parametrele.
      final u = _unit(n[0].abs() < 0.9 ? _cross(n, [1, 0, 0]) : _cross(n, [0, 1, 0]));
      final v = _cross(n, u);
      List<double> nAt(double a, double b) =>
          _unit([for (var i = 0; i < 3; i++) n[i] + a * u[i] + b * v[i]]);

      const h = 1e-5; // uzaklık adımı göreli: d · (1 + h)
      final cols = [
        _residuals(nAt(h, 0), d, samples),
        _residuals(nAt(0, h), d, samples),
        _residuals(n, d * (1 + h), samples),
      ];
      // Normal denklemler (JᵀJ + λ·diag) δ = −Jᵀr.
      final jtj = List.generate(3, (_) => List<double>.filled(4, 0));
      for (var i = 0; i < r0.length; i++) {
        final j = [for (var c = 0; c < 3; c++) (cols[c][i] - r0[i]) / h];
        for (var a = 0; a < 3; a++) {
          for (var b = 0; b < 3; b++) {
            jtj[a][b] += j[a] * j[b];
          }
          jtj[a][3] -= j[a] * r0[i];
        }
      }
      for (var a = 0; a < 3; a++) {
        jtj[a][a] = jtj[a][a] * (1 + damping) + 1e-9;
      }
      final delta = solveLinear(jtj);
      if (delta == null) break;
      // Aşırı adımı sınırla (başlangıç kötü olabilir).
      final da = delta[0].clamp(-0.3, 0.3), db = delta[1].clamp(-0.3, 0.3), dd = delta[2].clamp(-0.5, 0.5);
      final n2 = nAt(da, db);
      final d2 = d * (1 + dd);
      final r2 = _residuals(n2, d2, samples);
      final c2 = _cost(r2);
      if (c2.isFinite && c2 <= cost) {
        final done = cost - c2 < 1e-6 * cost;
        n = n2;
        d = d2;
        r0 = r2;
        cost = c2;
        damping *= 0.3;
        if (done) break;
      } else {
        damping *= 10;
        if (damping > 1e6) break;
      }
    }
    return (GroundPlane(n, d), cost);
  }
}

class _PlaneSample {
  _PlaneSample(this.pose, this.rays);

  final MarkerPose pose;

  /// 4 köşenin normalize ışını: x0, y0, …, x3, y3.
  final List<double> rays;

  (double, double) get center =>
      ((rays[0] + rays[2] + rays[4] + rays[6]) / 4, (rays[1] + rays[3] + rays[5] + rays[7]) / 4);
}

List<double> _cross(List<double> a, List<double> b) => [
      a[1] * b[2] - a[2] * b[1],
      a[2] * b[0] - a[0] * b[2],
      a[0] * b[1] - a[1] * b[0],
    ];

List<double> _unit(List<double> v) {
  final l = math.sqrt(v[0] * v[0] + v[1] * v[1] + v[2] * v[2]);
  return [v[0] / l, v[1] / l, v[2] / l];
}
