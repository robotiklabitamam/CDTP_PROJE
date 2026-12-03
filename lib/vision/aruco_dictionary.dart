/// OpenCV `DICT_4X4_50` sözlüğü.
///
/// Her kod, marker'ın iç 4x4 bit matrisidir: satır satır, sol üstten başlayarak,
/// en anlamlı bit ilk hücre. Beyaz hücre = 1. Değerler OpenCV 4.6
/// `aruco.drawMarker` çıktısından üretildi.
abstract final class ArucoDict4x4 {
  static const markerBits = 4;
  static const maxCorrectionBits = 1;

  static const codes = <int>[
    0xB532, 0x0F9A, 0x332D, 0x9946, 0x549E, 0x79CD, 0x9E2E, 0xC4F2, 0xFEDA, 0xCF56, //
    0xF991, 0x11A7, 0x0EB7, 0x2A0F, 0x24B1, 0x263E, 0x4665, 0x6600, 0x6C5E, 0x76AF, //
    0x868B, 0xB02B, 0xCCD5, 0xDD82, 0xFE47, 0x9471, 0xACE4, 0xA554, 0x2123, 0x346F, //
    0x4415, 0x57B2, 0x9ECF, 0xF0CB, 0x08AE, 0x0929, 0x1875, 0x04FF, 0x0DF6, 0x1C5A, //
    0x1718, 0x2A28, 0x328C, 0x38B2, 0x24E8, 0x2EEB, 0x2D3F, 0x4B64, 0x502E, 0x5013, //
  ];

  /// 4x4 kodu saat yönünde 90° döndürür.
  static int rotateCw(int code) {
    var out = 0;
    for (var r = 0; r < 4; r++) {
      for (var c = 0; c < 4; c++) {
        // döndürülmüş[r][c] = orijinal[3 - c][r]
        final bit = (code >> (15 - ((3 - c) * 4 + r))) & 1;
        out = (out << 1) | bit;
      }
    }
    return out;
  }

  static int _popcount(int v) {
    var n = 0;
    while (v != 0) {
      v &= v - 1;
      n++;
    }
    return n;
  }

  /// Gözlenen kodu sözlükte arar.
  ///
  /// Dönüş: `(id, rotation)`; `rotation`, gözlenen matrisi sözlükteki hâline
  /// getirmek için kaç kez saat yönünde 90° döndürmek gerektiği. Bulunamazsa null.
  static (int, int)? identify(int observed) {
    var best = maxCorrectionBits + 1;
    (int, int)? result;
    var rotated = observed;
    for (var k = 0; k < 4; k++) {
      for (var id = 0; id < codes.length; id++) {
        final d = _popcount(rotated ^ codes[id]);
        if (d < best) {
          best = d;
          result = (id, k);
          if (d == 0) return result;
        }
      }
      rotated = rotateCw(rotated);
    }
    return result;
  }
}
