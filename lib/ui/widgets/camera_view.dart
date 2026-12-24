import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/services.dart' show DeviceOrientation;
import 'package:material_ui/material_ui.dart';

import '../../vision/aruco_detector.dart';
import '../../vision/camera_session.dart';
import '../../vision/vision_pipeline.dart';
import '../theme.dart';

/// Kamera önizlemesi, üzerinde tespit edilen marker'lar ve rozetler.
/// Debug ve Test sekmeleri ortak kullanır.
class CameraPreviewBox extends StatelessWidget {
  const CameraPreviewBox({
    super.key,
    required this.camera,
    this.topLeft,
    this.bottom,
    this.showReticle = true,
    this.idleText = 'Kamera kapalı',
  });

  final CameraSession camera;

  /// Sol üst rozet; verilmezse "CANLI · Arka".
  final Widget? topLeft;

  /// Alt kenardaki rozetler.
  final Widget? bottom;
  final bool showReticle;
  final String idleText;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: camera,
      builder: (context, _) {
        final c = camera.controller;
        final vision = camera.vision;
        final Widget content;
        if (c != null && c.value.isInitialized) {
          final portrait = MediaQuery.orientationOf(context) == Orientation.portrait;
          final ar = c.value.aspectRatio; // sensör yönünde (yatay) en/boy oranı
          content = Stack(
            fit: StackFit.expand,
            children: [
              FittedBox(
                fit: BoxFit.cover,
                clipBehavior: Clip.hardEdge,
                child: SizedBox(
                  width: portrait ? 100 : 100 * ar,
                  height: portrait ? 100 * ar : 100,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      CameraPreview(c),
                      ListenableBuilder(
                        listenable: vision,
                        builder: (context, _) => CustomPaint(
                          painter: MarkerOverlayPainter(
                            markers: vision.markers,
                            imageWidth: vision.imageWidth,
                            imageHeight: vision.imageHeight,
                            boxId: vision.settings.boxId,
                            markerReversed: vision.settings.markerReversed,
                            quarterTurns: _overlayTurns(c, vision.imageWidth, vision.imageHeight),
                            mirror: c.description.lensDirection == CameraLensDirection.front,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              if (showReticle) const _Reticle(),
              Positioned(
                left: 10,
                top: 10,
                child: topLeft ??
                    PreviewBadge(
                      icon: Icons.circle,
                      iconColor: Colors.redAccent,
                      text: 'CANLI · ${_lensName(c.description.lensDirection)}',
                    ),
              ),
              Positioned(
                right: 10,
                top: 10,
                child: ListenableBuilder(
                  listenable: vision,
                  builder: (context, _) => PreviewBadge(
                    icon: Icons.speed_rounded,
                    text: '${vision.processHz.toStringAsFixed(1)} Hz',
                  ),
                ),
              ),
              if (bottom != null) Positioned(left: 10, right: 10, bottom: 10, child: bottom!),
            ],
          );
        } else if (camera.error != null) {
          content = _PreviewMessage(icon: Icons.no_photography_rounded, text: camera.error!);
        } else if (camera.opening) {
          content = const _PreviewMessage(icon: Icons.photo_camera_rounded, text: 'Kamera açılıyor…', busy: true);
        } else {
          content = _PreviewMessage(icon: Icons.photo_camera_rounded, text: idleText);
        }

        return ClipRRect(
          borderRadius: BorderRadius.circular(18),
          child: AspectRatio(
            aspectRatio: 3 / 4,
            child: ColoredBox(color: YtuColors.navyDark, child: content),
          ),
        );
      },
    );
  }

  /// iOS kareleri ekran yönünde (dik) verir, Android sensör yönünde. Dik gelen
  /// kareye ayrıca dönüş uygulanmaz.
  static int _overlayTurns(CameraController c, int width, int height) {
    final portrait = switch (c.value.deviceOrientation) {
      DeviceOrientation.portraitUp || DeviceOrientation.portraitDown => true,
      _ => false,
    };
    final upright = portrait ? height > width : defaultTargetPlatform == TargetPlatform.iOS;
    return upright ? 0 : CameraSession.quarterTurns(c);
  }

  static String _lensName(CameraLensDirection d) => switch (d) {
        CameraLensDirection.back => 'Arka',
        CameraLensDirection.front => 'Ön',
        CameraLensDirection.external => 'Harici',
      };
}

/// Kalibrasyon penceresini açar.
Future<void> showCalibrationDialog(BuildContext context, VisionPipeline vision) =>
    showDialog<void>(context: context, builder: (context) => CalibrationDialog(vision: vision));

class _PreviewMessage extends StatelessWidget {
  const _PreviewMessage({required this.icon, required this.text, this.busy = false});

  final IconData icon;
  final String text;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (busy)
              const SizedBox(
                width: 36,
                height: 36,
                child: CircularProgressIndicator(color: YtuColors.gold, strokeWidth: 3),
              )
            else
              Icon(icon, size: 44, color: YtuColors.gold),
            const SizedBox(height: 12),
            Text(
              text,
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.white, height: 1.4),
            ),
          ],
        ),
      ),
    );
  }
}

class PreviewBadge extends StatelessWidget {
  const PreviewBadge({super.key, required this.icon, required this.text, this.iconColor = YtuColors.gold});

  final IconData icon;
  final Color iconColor;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 12, color: iconColor),
          const SizedBox(width: 5),
          Text(
            text,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 12,
              fontWeight: FontWeight.w600,
              fontFeatures: tabularFigures,
            ),
          ),
        ],
      ),
    );
  }
}

/// Önizlemenin ortasında altın renkli nişangâh.
class _Reticle extends StatelessWidget {
  const _Reticle();

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: Center(
        child: Container(
          width: 120,
          height: 120,
          decoration: BoxDecoration(
            border: Border.all(color: YtuColors.gold.withValues(alpha: 0.9), width: 2),
            borderRadius: BorderRadius.circular(12),
          ),
          child: const Center(child: Icon(Icons.add, color: YtuColors.gold, size: 22)),
        ),
      ),
    );
  }
}

/// Tespit edilen marker'ları önizlemenin üzerine çizer.
class MarkerOverlayPainter extends CustomPainter {
  MarkerOverlayPainter({
    required this.markers,
    required this.imageWidth,
    required this.imageHeight,
    required this.quarterTurns,
    required this.mirror,
    this.boxId,
    this.markerReversed = false,
  });

  final List<DetectedMarker> markers;
  final int imageWidth;
  final int imageHeight;
  final int quarterTurns;
  final bool mirror;

  /// Kutu marker'ı izleniyorsa ID'si; diğer marker robottur.
  final int? boxId;

  /// Robotun önü marker'ın alt kenarına mı bakıyor.
  final bool markerReversed;

  /// Ham kare koordinatını önizleme kutusuna taşır.
  Offset _map(double u, double v, Size size) {
    final w = imageWidth.toDouble(), h = imageHeight.toDouble();
    var (x, y) = switch (quarterTurns % 4) {
      1 => ((h - v) / h, u / w),
      2 => ((w - u) / w, (h - v) / h),
      3 => (v / h, (w - u) / w),
      _ => (u / w, v / h),
    };
    if (mirror) x = 1 - x;
    return Offset(x * size.width, y * size.height);
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (imageWidth == 0 || markers.isEmpty) return;
    final stroke = size.shortestSide / 150;
    for (final m in markers) {
      final isBox = m.id == boxId;
      final color = isBox ? const Color(0xFF4CAF50) : YtuColors.gold;
      final pts = [for (final c in m.corners) _map(c.x, c.y, size)];
      final path = Path()..addPolygon(pts, true);
      canvas.drawPath(
        path,
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = stroke,
      );
      // Kırmızı nokta = marker'ın kendi sol üst köşesi; çizgi = robotun ileri yönü.
      canvas.drawCircle(pts[0], stroke * 1.8, Paint()..color = Colors.redAccent);
      final front = markerReversed && !isBox ? (pts[2] + pts[3]) / 2 : (pts[0] + pts[1]) / 2;
      final center = (pts[0] + pts[1] + pts[2] + pts[3]) / 4;
      canvas.drawLine(
        center,
        front,
        Paint()
          ..color = color
          ..strokeWidth = stroke,
      );
      final tp = TextPainter(
        text: TextSpan(
          text: '${m.id}',
          style: TextStyle(color: color, fontSize: size.shortestSide / 14, fontWeight: FontWeight.w800),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, center - Offset(tp.width / 2, tp.height / 2));
    }
  }

  @override
  bool shouldRepaint(MarkerOverlayPainter old) =>
      old.markers != markers || old.quarterTurns != quarterTurns || old.mirror != mirror ||
      old.boxId != boxId ||
      old.markerReversed != markerReversed;
}

String _cmText(double v) => v.toStringAsFixed(v == v.roundToDouble() ? 0 : 1).replaceAll('.', ',');

class CalibrationDialog extends StatefulWidget {
  const CalibrationDialog({super.key, required this.vision});

  final VisionPipeline vision;

  @override
  State<CalibrationDialog> createState() => _CalibrationDialogState();
}

class _CalibrationDialogState extends State<CalibrationDialog> {
  late final TextEditingController _cm = TextEditingController(
    text: widget.vision.calibration?.distanceCm.toStringAsFixed(0) ?? '25',
  );
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _cm.dispose();
    super.dispose();
  }

  Future<void> _apply() async {
    final value = double.tryParse(_cm.text.replaceAll(',', '.').trim());
    if (value == null) {
      setState(() => _error = 'Geçerli bir sayı girin.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    final err = await widget.vision.calibrate(value);
    if (!mounted) return;
    if (err == null) {
      Navigator.of(context).pop();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Kalibrasyon uygulandı (${value.toStringAsFixed(0)} cm).')),
      );
    } else {
      setState(() {
        _busy = false;
        _error = err;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Kalibre Et'),
      content: ListenableBuilder(
        listenable: widget.vision,
        builder: (context, _) {
          final side = widget.vision.recentRobotSidePx;
          final dist = widget.vision.frontalDistanceM();
          final id = widget.vision.settings.robotId;
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'İsteğe bağlıdır; test kalibrasyonsuz da çalışır. ID $id marker\'ını (${_cmText(widget.vision.settings.markerSizeCm)} cm) '
                'kameraya dik tutup objektiften aşağıdaki mesafeye koyun (20–30 cm önerilir), sonra Uygula\'ya basın.',
                style: const TextStyle(fontSize: 13, height: 1.35),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _cm,
                autofocus: true,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(
                  labelText: 'Mesafe',
                  suffixText: 'cm',
                  border: OutlineInputBorder(),
                ),
                onSubmitted: (_) => _apply(),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Icon(
                    side == null ? Icons.visibility_off_rounded : Icons.visibility_rounded,
                    size: 16,
                    color: side == null ? YtuColors.danger : YtuColors.ok,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      side == null
                          ? 'ID $id görünmüyor'
                          : 'ID $id: kenar ${side.toStringAsFixed(1)} px · şu anki tahmin '
                              '${(dist! * 100).toStringAsFixed(0)} cm',
                      style: const TextStyle(fontSize: 12, fontFeatures: tabularFigures),
                    ),
                  ),
                ],
              ),
              if (_error != null) ...[
                const SizedBox(height: 8),
                Text(_error!, style: const TextStyle(color: YtuColors.danger, fontSize: 12)),
              ],
            ],
          );
        },
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Vazgeç')),
        FilledButton(onPressed: _busy ? null : _apply, child: const Text('Uygula')),
      ],
    );
  }
}
