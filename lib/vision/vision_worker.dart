import 'dart:async';
import 'dart:isolate';
import 'dart:typed_data';

import 'aruco_detector.dart';

/// Bir karenin tespit sonucu.
class FrameResult {
  const FrameResult(this.markers, this.width, this.height, this.processMs);
  final List<DetectedMarker> markers;
  final int width;
  final int height;
  final double processMs;
}

/// ArUco tespitini ayrı bir isolate'te çalıştırır (UI takılmasın diye).
/// Aynı anda yalnızca bir kare işlenir; çağıran meşgulken gelen kareleri düşürür.
class VisionWorker {
  VisionWorker._(this._isolate, this._send, this._rx, this._responses);

  final Isolate _isolate;
  final SendPort _send;
  final ReceivePort _rx;
  final Stream<dynamic> _responses;
  bool _busy = false;

  bool get busy => _busy;

  static Future<VisionWorker> start() async {
    final rx = ReceivePort();
    final iso = await Isolate.spawn(_main, rx.sendPort, debugName: 'aruco');
    final stream = rx.asBroadcastStream();
    final send = await stream.first as SendPort;
    return VisionWorker._(iso, send, rx, stream);
  }

  /// Y (parlaklık) düzlemini işler. `bytes` kopyalanarak gönderilir.
  Future<FrameResult> process(Uint8List bytes, int width, int height, int stride) async {
    _busy = true;
    try {
      final reply = _responses.first;
      _send.send([TransferableTypedData.fromList([bytes]), width, height, stride]);
      final msg = await reply as List;
      final flat = msg[0] as List;
      return FrameResult(
        [for (final m in flat) DetectedMarker.fromList((m as List).cast<double>())],
        width,
        height,
        msg[1] as double,
      );
    } finally {
      _busy = false;
    }
  }

  void dispose() {
    _rx.close();
    _isolate.kill(priority: Isolate.immediate);
  }

  static void _main(SendPort out) {
    final rx = ReceivePort();
    out.send(rx.sendPort);
    final detector = ArucoDetector();
    final sw = Stopwatch();
    rx.listen((msg) {
      final m = msg as List;
      final data = (m[0] as TransferableTypedData).materialize().asUint8List();
      final w = m[1] as int, h = m[2] as int, stride = m[3] as int;
      sw
        ..reset()
        ..start();
      List<DetectedMarker> found;
      try {
        found = detector.detect(GrayImage(data, w, h, stride));
      } catch (_) {
        found = const [];
      }
      sw.stop();
      out.send([
        [for (final f in found) f.toList()],
        sw.elapsedMicroseconds / 1000.0,
      ]);
    });
  }
}
