import 'dart:math' as math;
import 'dart:typed_data';

import 'package:camera/camera.dart';

/// Şarj istasyonundaki kartın ışığı: boşta mavi, şarj ederken kırmızı
/// (bazen yanında soluk mavi de yanar).
enum ChargeLight { none, blue, red }

/// Kare ortasındaki (nişangâh) bölgenin yarı çözünürlükte, tam aralıklı YCbCr hâli.
/// `cb` ve `cr` sıfır merkezlidir.
class ChromaPatch {
  ChromaPatch(this.width, this.height)
      : y = Int16List(width * height),
        cb = Int16List(width * height),
        cr = Int16List(width * height);

  final int width;
  final int height;
  final Int16List y, cb, cr;

  /// Bakılan karenin kısa kenara oranı (ekrandaki nişangâhtan biraz geniş).
  static const roi = 0.4;

  /// Eşikler kısa kenarı bu kadar örnek olan görüntüde ayarlandı.
  static const _samples = 540;

  /// iOS `420v`: Y 16–235, Cb/Cr 16–240.
  static const _iosVideoRange = 875704438;

  static ChromaPatch? fromImage(CameraImage image) {
    if (image.format.group != ImageFormatGroup.yuv420 || image.planes.length < 2) return null;
    final p = image.planes;
    final nv12 = p.length == 2;
    return fromPlanes(
      width: image.width,
      height: image.height,
      yBytes: p[0].bytes,
      yStride: p[0].bytesPerRow,
      cbBytes: p[1].bytes,
      crBytes: nv12 ? p[1].bytes : p[2].bytes,
      crOffset: nv12 ? 1 : 0,
      cStride: p[1].bytesPerRow,
      cStep: nv12 ? 2 : (p[1].bytesPerPixel ?? 1),
      videoRange: image.format.raw == _iosVideoRange,
    );
  }

  static ChromaPatch? fromPlanes({
    required int width,
    required int height,
    required Uint8List yBytes,
    required int yStride,
    required Uint8List cbBytes,
    required Uint8List crBytes,
    required int crOffset,
    required int cStride,
    required int cStep,
    required bool videoRange,
  }) {
    final cw = width ~/ 2, ch = height ~/ 2;
    final short = math.min(cw, ch);
    final step = math.max(1, (short / _samples).round());
    final n = (short * roi / step).floor();
    if (n < 16) return null;
    final x0 = (cw - n * step) ~/ 2, y0 = (ch - n * step) ~/ 2;
    final out = ChromaPatch(n, n);
    final yGain = videoRange ? 255 / 219 : 1.0, yOff = videoRange ? 16 : 0;
    final cGain = videoRange ? 255 / 224 : 1.0;
    var i = 0;
    for (var r = 0; r < n; r++) {
      final cy = y0 + r * step;
      for (var c = 0; c < n; c++, i++) {
        final cx = x0 + c * step;
        final a = cy * 2 * yStride + cx * 2;
        final sum = yBytes[a] + yBytes[a + 1] + yBytes[a + yStride] + yBytes[a + yStride + 1];
        final k = cy * cStride + cx * cStep;
        out.y[i] = ((sum / 4 - yOff) * yGain).round().clamp(0, 255);
        out.cb[i] = ((cbBytes[k] - 128) * cGain).round();
        out.cr[i] = ((crBytes[k + crOffset] - 128) * cGain).round();
      }
    }
    return out;
  }
}

/// Işığın rengini bulur. Eşikler istasyonun gerçek videolarıyla ayarlandı.
///
/// Kırmızı kablo ve acil stop butonu da kırmızıdır; bu yüzden tek başına
/// kırmızı aranmaz, küçük ve patlamış bir çekirdeğin hemen çevresindeki
/// kırmızı hale aranır.
ChargeLight classifyChargeLight(ChromaPatch p) {
  const reach = 4, minHalo = 12, minBlue = 50, minBlob = 3, maxBlob = 600;
  final w = p.width, h = p.height, n = w * h;
  final core = Uint8List(n), blue = Uint8List(n), halo = Uint8List(n);
  var blueCount = 0;
  for (var i = 0; i < n; i++) {
    final y = p.y[i], cb = p.cb[i], cr = p.cr[i];
    if (y >= 190 && cr <= -14 && cb >= 3) {
      blue[i] = 1;
      blueCount++;
    }
    if (blue[i] == 1 || (y >= 235 && cr.abs() <= 16)) core[i] = 1;
    if (y >= 80 && (cr >= 40 || (cr >= 18 && cb >= -9))) halo[i] = 1;
  }

  final seen = Uint8List(n);
  final mark = Int32List(n); // hangi parça için sayıldı
  var id = 0;
  var red = false;
  for (var s = 0; s < n && !red; s++) {
    if (core[s] == 0 || seen[s] == 1) continue;
    final blob = <int>[s];
    seen[s] = 1;
    for (var q = 0; q < blob.length; q++) {
      final x = blob[q] % w, y = blob[q] ~/ w;
      for (var yy = math.max(0, y - 1); yy <= math.min(h - 1, y + 1); yy++) {
        for (var xx = math.max(0, x - 1); xx <= math.min(w - 1, x + 1); xx++) {
          final k = yy * w + xx;
          if (core[k] == 1 && seen[k] == 0) {
            seen[k] = 1;
            blob.add(k);
          }
        }
      }
    }
    if (blob.length < minBlob || blob.length > maxBlob) continue;
    id++;
    var haloCount = 0, blobBlue = 0;
    for (final b in blob) {
      blobBlue += blue[b];
      final x = b % w, y = b ~/ w;
      for (var yy = math.max(0, y - reach); yy <= math.min(h - 1, y + reach); yy++) {
        for (var xx = math.max(0, x - reach); xx <= math.min(w - 1, x + reach); xx++) {
          final k = yy * w + xx;
          if (mark[k] == id) continue;
          mark[k] = id;
          haloCount += halo[k];
        }
      }
    }
    red = haloCount >= minHalo && haloCount > blobBlue;
  }
  if (red) return ChargeLight.red;
  return blueCount >= minBlue ? ChargeLight.blue : ChargeLight.none;
}
