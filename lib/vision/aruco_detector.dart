import 'dart:math' as math;
import 'dart:typed_data';

import 'aruco_dictionary.dart';
import 'geometry.dart';

/// 8 bit gri görüntü (kameranın Y düzlemi). `stride` satır başına bayt sayısıdır.
class GrayImage {
  GrayImage(this.data, this.width, this.height, [int? stride]) : stride = stride ?? width;

  final Uint8List data;
  final int width;
  final int height;
  final int stride;

  int at(int x, int y) => data[y * stride + x];

  /// Çift doğrusal örnekleme (sınır dışı noktalar kenara kırpılır).
  double sample(double x, double y) {
    final fx = x.clamp(0.0, width - 1.001);
    final fy = y.clamp(0.0, height - 1.001);
    final x0 = fx.floor(), y0 = fy.floor();
    final ax = fx - x0, ay = fy - y0;
    final i = y0 * stride + x0;
    final top = data[i] * (1 - ax) + data[i + 1] * ax;
    final bottom = data[i + stride] * (1 - ax) + data[i + stride + 1] * ax;
    return top * (1 - ay) + bottom * ay;
  }
}

/// Tespit edilen bir marker. Köşeler OpenCV ile aynı sırada: marker'ın kendi
/// sol üst, sağ üst, sağ alt, sol alt köşesi (görüntüde saat yönünde).
class DetectedMarker {
  const DetectedMarker(this.id, this.corners);

  final int id;
  final List<Pt> corners;

  Pt get center => Pt(
        (corners[0].x + corners[1].x + corners[2].x + corners[3].x) / 4,
        (corners[0].y + corners[1].y + corners[2].y + corners[3].y) / 4,
      );

  /// Dört kenarın ortalama piksel uzunluğu.
  double get meanSidePx {
    var s = 0.0;
    for (var i = 0; i < 4; i++) {
      s += corners[i].distanceTo(corners[(i + 1) % 4]);
    }
    return s / 4;
  }

  /// Isolate'ler arası taşıma için düz liste: [id, x0, y0, ..., x3, y3].
  List<double> toList() => [id.toDouble(), for (final c in corners) ...[c.x, c.y]];

  static DetectedMarker fromList(List<double> l) => DetectedMarker(
        l[0].round(),
        [for (var i = 0; i < 4; i++) Pt(l[1 + 2 * i], l[2 + 2 * i])],
      );

  @override
  String toString() => 'Marker($id, $corners)';
}

/// Saf Dart ArUco (`DICT_4X4_50`) tespit edici.
///
/// Adımlar (OpenCV aruco ile aynı fikir):
///  1. Uyarlamalı eşikleme (integral görüntü ile yerel ortalama),
///  2. koyu bölgelerin dış konturunu çıkarma (bağlı bileşen + Moore izleme),
///  3. konturu dörtgene indirgeme (Douglas–Peucker) ve kenarlara doğru uydurup
///     köşeleri alt piksel hassasiyetinde bulma,
///  4. perspektif düzeltip 6x6 hücreyi örnekleme, çerçeveyi denetleme ve
///     iç 4x4 kodu sözlükte (4 dönüşle) arama.
class ArucoDetector {
  ArucoDetector({
    this.thresholdOffset = 7,
    this.minPerimeterRate = 0.03,
    this.maxPerimeterRate = 4.0,
    this.polygonAccuracyRate = 0.04,
    this.maxBorderErrors = 3,
  });

  /// Piksel yerel ortalamadan bu kadar koyuysa "siyah" sayılır.
  final int thresholdOffset;

  /// Kontur çevresinin görüntünün uzun kenarına oranı için alt/üst sınır.
  final double minPerimeterRate;
  final double maxPerimeterRate;

  /// Douglas–Peucker toleransı (çevreye oranla).
  final double polygonAccuracyRate;

  /// Siyah çerçevedeki 20 hücreden en fazla kaçı beyaz okunabilir.
  final int maxBorderErrors;

  static const _cells = ArucoDict4x4.markerBits + 2; // 6x6 (çerçeve dahil)

  List<DetectedMarker> detect(GrayImage img) {
    final w = img.width, h = img.height;
    if (w < 16 || h < 16) return const [];
    final longSide = math.max(w, h);

    // Eşikleme penceresi: 720p için ~33 px. Tek ölçek yeterli; kenara yakın
    // pikseller her durumda siyah çıkar, dış kontur bu yüzden kapalı kalır.
    final win = (longSide * 0.025).round() | 1;
    final bin = _adaptiveThreshold(img, math.max(win, 7), thresholdOffset);

    final minPerim = math.max(minPerimeterRate * longSide, 28.0);
    final maxPerim = maxPerimeterRate * longSide;

    final labels = Int32List(w * h);
    final stack = Int32List(w * h);
    final result = <DetectedMarker>[];
    var nextLabel = 0;

    for (var y = 1; y < h - 1; y++) {
      for (var x = 1; x < w - 1; x++) {
        final start = y * w + x;
        if (bin[start] == 0 || labels[start] != 0) continue;
        final label = ++nextLabel;

        // Bağlı bileşeni (8 komşu) doldur, sınır kutusunu bul.
        var sp = 0;
        var minX = x, maxX = x, minY = y, maxY = y;
        var touchesEdge = false;
        stack[sp++] = start;
        labels[start] = label;
        while (sp > 0) {
          final p = stack[--sp];
          final px = p % w, py = p ~/ w;
          if (px < minX) minX = px;
          if (px > maxX) maxX = px;
          if (py < minY) minY = py;
          if (py > maxY) maxY = py;
          if (px == 0 || py == 0 || px == w - 1 || py == h - 1) {
            touchesEdge = true;
            continue; // görüntü kenarındaki pikselden taşma yapma
          }
          for (var dy = -1; dy <= 1; dy++) {
            final row = (py + dy) * w;
            for (var dx = -1; dx <= 1; dx++) {
              final q = row + px + dx;
              if (bin[q] != 0 && labels[q] == 0) {
                labels[q] = label;
                stack[sp++] = q;
              }
            }
          }
        }

        if (touchesEdge) continue;
        final bw = maxX - minX + 1, bh = maxY - minY + 1;
        final boxPerim = 2.0 * (bw + bh);
        if (boxPerim < minPerim * 0.7 || boxPerim > maxPerim) continue;
        if (math.min(bw, bh) < 8) continue;

        final contour = _traceOuter(labels, w, h, x, y, label);
        if (contour.length < minPerim * 0.7) continue;
        final m = _decodeCandidate(img, contour, minPerim);
        if (m != null) result.add(m);
      }
    }
    return _dedupe(result);
  }

  // ------------------------------------------------------------------ eşikleme

  static Uint8List _adaptiveThreshold(GrayImage img, int win, int offset) {
    final w = img.width, h = img.height;
    final iw = w + 1;
    final integral = Int32List(iw * (h + 1));
    for (var y = 0; y < h; y++) {
      var rowSum = 0;
      final src = y * img.stride;
      final dst = (y + 1) * iw;
      for (var x = 0; x < w; x++) {
        rowSum += img.data[src + x];
        integral[dst + x + 1] = integral[dst - iw + x + 1] + rowSum;
      }
    }
    final r = win ~/ 2;
    final out = Uint8List(w * h);
    for (var y = 0; y < h; y++) {
      final y0 = math.max(0, y - r), y1 = math.min(h, y + r + 1);
      final src = y * img.stride;
      for (var x = 0; x < w; x++) {
        final x0 = math.max(0, x - r), x1 = math.min(w, x + r + 1);
        final sum = integral[y1 * iw + x1] - integral[y0 * iw + x1] - integral[y1 * iw + x0] + integral[y0 * iw + x0];
        final area = (x1 - x0) * (y1 - y0);
        // p < ortalama - offset  <=>  p * area < sum - offset * area
        if (img.data[src + x] * area < sum - offset * area) out[y * w + x] = 1;
      }
    }
    return out;
  }

  // ------------------------------------------------------------------ kontur

  // Saat yönünde (y aşağı) 8 komşu: D, GD, G, GB, B, KB, K, KD.
  static const _dx = [1, 1, 0, -1, -1, -1, 0, 1];
  static const _dy = [0, 1, 1, 1, 0, -1, -1, -1];

  static int _dirOf(int dx, int dy) {
    for (var i = 0; i < 8; i++) {
      if (_dx[i] == dx && _dy[i] == dy) return i;
    }
    return 4;
  }

  /// Moore komşuluk izlemesi. `(sx, sy)` bileşenin tarama sırasındaki ilk
  /// pikseli olduğundan solundaki piksel kesinlikle bileşen dışındadır.
  static List<Pt> _traceOuter(Int32List labels, int w, int h, int sx, int sy, int label) {
    bool inside(int x, int y) => x >= 0 && y >= 0 && x < w && y < h && labels[y * w + x] == label;

    final pts = <Pt>[Pt(sx.toDouble(), sy.toDouble())];
    var px = sx, py = sy;
    var back = 4; // p'den geri izleme pikseline yön (batı)
    int? firstX, firstY;
    final maxSteps = 4 * (w + h) * 4;

    for (var step = 0; step < maxSteps; step++) {
      var found = false;
      var nx = 0, ny = 0, nb = 0;
      for (var i = 1; i <= 8; i++) {
        final d = (back + i) % 8;
        final qx = px + _dx[d], qy = py + _dy[d];
        if (inside(qx, qy)) {
          final pd = (back + i - 1) % 8;
          final bx = px + _dx[pd], by = py + _dy[pd];
          nx = qx;
          ny = qy;
          nb = _dirOf(bx - qx, by - qy);
          found = true;
          break;
        }
      }
      if (!found) break; // tek piksel

      if (px == sx && py == sy) {
        if (firstX == null) {
          firstX = nx;
          firstY = ny;
        } else if (nx == firstX && ny == firstY) {
          break; // başa dönüldü
        }
      }
      px = nx;
      py = ny;
      back = nb;
      if (!(px == sx && py == sy)) pts.add(Pt(px.toDouble(), py.toDouble()));
    }
    return pts;
  }

  // ------------------------------------------------------------------ dörtgen

  DetectedMarker? _decodeCandidate(GrayImage img, List<Pt> contour, double minPerim) {
    final n = contour.length;

    // Birbirine en uzak iki noktayı (yaklaşık) bul, iki zincirde DP uygula.
    var a = 0, best = -1.0;
    for (var i = 0; i < n; i++) {
      final d = _d2(contour[i], contour[0]);
      if (d > best) {
        best = d;
        a = i;
      }
    }
    var b = a;
    best = -1;
    for (var i = 0; i < n; i++) {
      final d = _d2(contour[i], contour[a]);
      if (d > best) {
        best = d;
        b = i;
      }
    }
    if (a == b) return null;
    if (a > b) {
      final t = a;
      a = b;
      b = t;
    }

    final eps = polygonAccuracyRate * n;
    final idx = <int>[a];
    _dp(contour, a, b, eps, idx);
    idx.add(b);
    _dp(contour, b, a + n, eps, idx);
    if (idx.length != 4) return null;

    final quad = [for (final i in idx) contour[i % n]];
    if (!_isConvex(quad)) return null;
    for (var i = 0; i < 4; i++) {
      if (quad[i].distanceTo(quad[(i + 1) % 4]) < minPerim / 4 * 0.6) return null;
    }

    // Kenarlara doğru uydurup köşeleri yeniden hesapla.
    final refined = _refineCorners(contour, idx) ?? quad;

    // Görüntüde saat yönüne çevir (y aşağıyken pozitif alan = saat yönü).
    var corners = refined;
    if (_signedArea(corners) < 0) corners = [corners[0], corners[3], corners[2], corners[1]];

    return _readBits(img, corners);
  }

  static double _d2(Pt p, Pt q) => (p.x - q.x) * (p.x - q.x) + (p.y - q.y) * (p.y - q.y);

  /// Douglas–Peucker: (i, j) arasındaki (j hariç) ara köşeleri `out`'a ekler.
  /// İndeksler `n`'yi aşabilir (kapalı kontur için modülo alınır).
  static void _dp(List<Pt> c, int i, int j, double eps, List<int> out) {
    final n = c.length;
    if (j - i < 2) return;
    final p = c[i % n], q = c[j % n];
    final dx = q.x - p.x, dy = q.y - p.y;
    final len = math.sqrt(dx * dx + dy * dy);
    var maxD = -1.0;
    var maxK = -1;
    for (var k = i + 1; k < j; k++) {
      final r = c[k % n];
      final d = len < 1e-9 ? r.distanceTo(p) : ((r.x - p.x) * dy - (r.y - p.y) * dx).abs() / len;
      if (d > maxD) {
        maxD = d;
        maxK = k;
      }
    }
    if (maxD > eps) {
      _dp(c, i, maxK, eps, out);
      out.add(maxK);
      _dp(c, maxK, j, eps, out);
    }
  }

  static double _signedArea(List<Pt> q) {
    var s = 0.0;
    for (var i = 0; i < q.length; i++) {
      final p = q[i], r = q[(i + 1) % q.length];
      s += p.x * r.y - r.x * p.y;
    }
    return s / 2;
  }

  static bool _isConvex(List<Pt> q) {
    var sign = 0;
    for (var i = 0; i < 4; i++) {
      final a = q[i], b = q[(i + 1) % 4], c = q[(i + 2) % 4];
      final cross = (b.x - a.x) * (c.y - b.y) - (b.y - a.y) * (c.x - b.x);
      if (cross.abs() < 1e-9) return false;
      final s = cross > 0 ? 1 : -1;
      if (sign == 0) {
        sign = s;
      } else if (s != sign) {
        return false;
      }
    }
    return true;
  }

  /// Her kenardaki kontur noktalarına (köşelere yakın kısımlar hariç) doğru
  /// uydurur ve komşu doğruların kesişimini köşe kabul eder.
  static List<Pt>? _refineCorners(List<Pt> contour, List<int> idx) {
    final n = contour.length;
    final lines = <(double, double, double)>[]; // ax + by = c (a,b birim normal)
    for (var s = 0; s < 4; s++) {
      final i0 = idx[s];
      var i1 = idx[(s + 1) % 4];
      if (i1 <= i0) i1 += n;
      final span = i1 - i0;
      final skip = (span * 0.12).ceil();
      var sx = 0.0, sy = 0.0, cnt = 0;
      for (var k = i0 + skip; k <= i1 - skip; k++) {
        final p = contour[k % n];
        sx += p.x;
        sy += p.y;
        cnt++;
      }
      if (cnt < 2) return null;
      final mx = sx / cnt, my = sy / cnt;
      var sxx = 0.0, sxy = 0.0, syy = 0.0;
      for (var k = i0 + skip; k <= i1 - skip; k++) {
        final p = contour[k % n];
        final dx = p.x - mx, dy = p.y - my;
        sxx += dx * dx;
        sxy += dx * dy;
        syy += dy * dy;
      }
      // Kovaryansın en büyük özvektörü = doğru yönü.
      final theta = 0.5 * math.atan2(2 * sxy, sxx - syy);
      final ux = math.cos(theta), uy = math.sin(theta);
      final a = -uy, b = ux;
      lines.add((a, b, a * mx + b * my));
    }
    final out = <Pt>[];
    for (var s = 0; s < 4; s++) {
      // Köşe s, (s-1) ve s kenarlarının kesişimi.
      final (a1, b1, c1) = lines[(s + 3) % 4];
      final (a2, b2, c2) = lines[s];
      final det = a1 * b2 - a2 * b1;
      if (det.abs() < 1e-9) return null;
      final p = Pt((c1 * b2 - c2 * b1) / det, (a1 * c2 - a2 * c1) / det);
      // Kesişim DP köşesinden çok uzaksa güvenme.
      if (p.distanceTo(contour[idx[s] % n]) > 4) return null;
      out.add(p);
    }
    // Kontur pikselleri koyu bölgenin içinde durur; kenar çizgisi ~0,5 px dışarıda.
    final cx = (out[0].x + out[1].x + out[2].x + out[3].x) / 4;
    final cy = (out[0].y + out[1].y + out[2].y + out[3].y) / 4;
    return [
      for (final p in out)
        () {
          final dx = p.x - cx, dy = p.y - cy;
          final l = math.sqrt(dx * dx + dy * dy);
          return l < 1e-9 ? p : Pt(p.x + dx / l * 0.5, p.y + dy / l * 0.5);
        }(),
    ];
  }

  // ------------------------------------------------------------------ bitler

  DetectedMarker? _readBits(GrayImage img, List<Pt> corners) {
    const g = _cells * 1.0;
    final hmg = Homography.fromPoints(
      [const Pt(0, 0), const Pt(g, 0), const Pt(g, g), const Pt(0, g)],
      corners,
    );
    if (hmg == null) return null;

    // Her hücrenin ortasındaki 3x3 noktanın ortalaması.
    final means = List<double>.filled(_cells * _cells, 0);
    for (var r = 0; r < _cells; r++) {
      for (var c = 0; c < _cells; c++) {
        var s = 0.0;
        for (var i = -1; i <= 1; i++) {
          for (var j = -1; j <= 1; j++) {
            final p = hmg.map(c + 0.5 + j * 0.22, r + 0.5 + i * 0.22);
            s += img.sample(p.x, p.y);
          }
        }
        means[r * _cells + c] = s / 9;
      }
    }

    final t = _otsu(means);
    if (t == null) return null;

    var borderErrors = 0;
    for (var r = 0; r < _cells; r++) {
      for (var c = 0; c < _cells; c++) {
        final isBorder = r == 0 || c == 0 || r == _cells - 1 || c == _cells - 1;
        if (isBorder && means[r * _cells + c] > t) borderErrors++;
      }
    }
    if (borderErrors > maxBorderErrors) return null;

    var code = 0;
    for (var r = 1; r < _cells - 1; r++) {
      for (var c = 1; c < _cells - 1; c++) {
        code = (code << 1) | (means[r * _cells + c] > t ? 1 : 0);
      }
    }
    final match = ArucoDict4x4.identify(code);
    if (match == null) return null;
    final (id, rot) = match;
    // Gözlenen matris rot kez saat yönünde döndürülünce sözlükteki hâline gelir;
    // bu yüzden marker'ın sol üst köşesi gözlenen köşe (−rot) konumundadır.
    return DetectedMarker(id, [for (var j = 0; j < 4; j++) corners[(j - rot + 4) % 4]]);
  }

  /// Hücre ortalamalarını iki sınıfa ayıran Otsu eşiği; kontrast yoksa null.
  static double? _otsu(List<double> v) {
    final s = [...v]..sort();
    if (s.last - s.first < 25) return null;
    final total = s.fold(0.0, (a, b) => a + b);
    var bestVar = -1.0, bestT = 0.0, sumLow = 0.0;
    for (var i = 0; i < s.length - 1; i++) {
      sumLow += s[i];
      final nl = i + 1, nh = s.length - nl;
      final ml = sumLow / nl, mh = (total - sumLow) / nh;
      final between = nl * nh * (ml - mh) * (ml - mh);
      if (between > bestVar) {
        bestVar = between;
        bestT = (s[i] + s[i + 1]) / 2;
      }
    }
    return bestT;
  }

  /// Aynı marker iki kez bulunduysa (iç içe konturlar) birini tut.
  static List<DetectedMarker> _dedupe(List<DetectedMarker> list) {
    final out = <DetectedMarker>[];
    for (final m in list) {
      final dup = out.indexWhere((o) => o.id == m.id && o.center.distanceTo(m.center) < m.meanSidePx * 0.3);
      if (dup < 0) {
        out.add(m);
      } else if (m.meanSidePx > out[dup].meanSidePx) {
        out[dup] = m;
      }
    }
    return out;
  }
}
