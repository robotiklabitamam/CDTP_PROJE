import 'dart:math' as math;

/// Görüntü ya da düzlem üzerinde bir nokta.
class Pt {
  const Pt(this.x, this.y);
  final double x;
  final double y;

  Pt operator +(Pt o) => Pt(x + o.x, y + o.y);
  Pt operator -(Pt o) => Pt(x - o.x, y - o.y);
  double distanceTo(Pt o) => math.sqrt((x - o.x) * (x - o.x) + (y - o.y) * (y - o.y));

  @override
  String toString() => '(${x.toStringAsFixed(2)}, ${y.toStringAsFixed(2)})';
}

/// 3x3 homografi (satır düzeninde, h[8] = 1).
class Homography {
  Homography(this.h);
  final List<double> h;

  Pt map(double x, double y) {
    final w = h[6] * x + h[7] * y + h[8];
    return Pt((h[0] * x + h[1] * y + h[2]) / w, (h[3] * x + h[4] * y + h[5]) / w);
  }

  /// `src[i] -> dst[i]` eşlemesini yapan homografi (4 nokta, DLT). Tekilse null.
  static Homography? fromPoints(List<Pt> src, List<Pt> dst) {
    assert(src.length == 4 && dst.length == 4);
    final a = List.generate(8, (_) => List<double>.filled(9, 0));
    for (var i = 0; i < 4; i++) {
      final x = src[i].x, y = src[i].y, u = dst[i].x, v = dst[i].y;
      a[2 * i]
        ..[0] = x
        ..[1] = y
        ..[2] = 1
        ..[6] = -u * x
        ..[7] = -u * y
        ..[8] = u;
      a[2 * i + 1]
        ..[3] = x
        ..[4] = y
        ..[5] = 1
        ..[6] = -v * x
        ..[7] = -v * y
        ..[8] = v;
    }
    final sol = solveLinear(a);
    if (sol == null) return null;
    return Homography([...sol, 1.0]);
  }
}

/// `n x (n+1)` genişletilmiş matrisli doğrusal sistemi kısmi pivotlu Gauss
/// eliminasyonuyla çözer. Tekilse null.
List<double>? solveLinear(List<List<double>> a) {
  final n = a.length;
  for (var col = 0; col < n; col++) {
    var pivot = col;
    for (var r = col + 1; r < n; r++) {
      if (a[r][col].abs() > a[pivot][col].abs()) pivot = r;
    }
    if (a[pivot][col].abs() < 1e-12) return null;
    final tmp = a[col];
    a[col] = a[pivot];
    a[pivot] = tmp;
    for (var r = 0; r < n; r++) {
      if (r == col) continue;
      final f = a[r][col] / a[col][col];
      if (f == 0) continue;
      for (var c = col; c <= n; c++) {
        a[r][c] -= f * a[col][c];
      }
    }
  }
  return [for (var i = 0; i < n; i++) a[i][n] / a[i][i]];
}

/// Açıyı (-pi, pi] aralığına getirir.
double wrapAngle(double a) {
  while (a > math.pi) {
    a -= 2 * math.pi;
  }
  while (a <= -math.pi) {
    a += 2 * math.pi;
  }
  return a;
}

/// Medyan (liste kopyalanır).
double median(Iterable<double> values) {
  final v = values.toList()..sort();
  if (v.isEmpty) return double.nan;
  final m = v.length ~/ 2;
  return v.length.isOdd ? v[m] : (v[m - 1] + v[m]) / 2;
}
