import 'dart:math' as math;

import 'package:camera/camera.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../ble/robot_link.dart';
import '../../vision/aruco_detector.dart';
import '../../vision/calibration_store.dart';
import '../../vision/motion_analyzer.dart';
import '../../vision/vision_config.dart';
import '../../vision/vision_pipeline.dart';
import '../theme.dart';
import '../widgets/status_bar.dart' show formatSigned;

/// 4. sekme (geçici): telefon kamerasını açar, ArUco marker'larını (DICT_4X4_50,
/// 5 cm) tespit eder ve robotun (ID 0) hareketini 1 Hz'de sınıflandırır.
///
/// Kamera yalnızca bu sekme görünürken açık tutulur; sekmeden çıkınca ya da
/// uygulama arka plana geçince kapatılır.
class DebugPage extends StatefulWidget {
  const DebugPage({super.key, required this.active, required this.telemetry});

  final bool active;
  final RobotLink telemetry;

  @override
  State<DebugPage> createState() => _DebugPageState();
}

class _DebugPageState extends State<DebugPage> with WidgetsBindingObserver {
  CameraController? _controller;
  List<CameraDescription> _cameras = const [];
  int _cameraIndex = 0;
  String? _error;
  bool _opening = false;

  /// Her açma/kapama isteğinde artar; geç biten eski açma işlemlerini ayıklar.
  int _generation = 0;

  final VisionPipeline _vision = VisionPipeline();

  /// Kare akışı başlatılamadıysa nedeni (kamera yine de gösterilir).
  String? _streamError;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _vision.loadCalibration();
    if (widget.active) _activate();
  }

  @override
  void didUpdateWidget(DebugPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.active != oldWidget.active) {
      widget.active ? _activate() : _deactivate();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!widget.active) return;
    if (state == AppLifecycleState.inactive || state == AppLifecycleState.paused) {
      _closeCamera();
    } else if (state == AppLifecycleState.resumed && _controller == null) {
      _openCamera();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _generation++;
    _controller?.dispose();
    _vision.dispose();
    super.dispose();
  }

  void _activate() {
    _vision.start();
    _openCamera();
  }

  void _deactivate() {
    _vision.stop();
    _closeCamera();
  }

  Future<void> _openCamera() async {
    final gen = ++_generation;
    await _disposeController();
    setState(() {
      _opening = true;
      _error = null;
    });

    String? error;
    CameraController? controller;
    try {
      if (_cameras.isEmpty) {
        _cameras = await availableCameras();
        final back = _cameras.indexWhere((c) => c.lensDirection == CameraLensDirection.back);
        _cameraIndex = back < 0 ? 0 : back;
      }
      if (_cameras.isEmpty) {
        error = 'Bu cihazda kamera bulunamadı.';
      } else {
        controller = CameraController(
          _cameras[_cameraIndex],
          ResolutionPreset.high, // 1280x720: 5 cm marker ~1 m'de ~50 px
          enableAudio: false,
          imageFormatGroup: ImageFormatGroup.yuv420, // ilk düzlem = gri (Y)
        );
        await controller.initialize();
      }
    } on CameraException catch (e) {
      error = switch (e.code) {
        'CameraAccessDenied' || 'CameraAccessDeniedWithoutPrompt' || 'CameraAccessRestricted' =>
          'Kamera izni verilmedi.\nAyarlar → Gizlilik ve Güvenlik → Kamera bölümünden izin verin.',
        _ => 'Kamera açılamadı (${e.code}).\n${e.description ?? ''}'.trim(),
      };
    } on MissingPluginException {
      error = 'Bu platformda kamera desteklenmiyor.\nUygulamayı iPhone ya da Android telefonda çalıştırın.';
    } catch (e) {
      error = 'Kamera açılamadı: $e';
    }

    if (!mounted || gen != _generation) {
      await controller?.dispose();
      return;
    }
    if (error != null) {
      await controller?.dispose();
      controller = null;
    }
    String? streamError;
    if (controller != null) {
      try {
        await controller.startImageStream(_vision.onCameraImage);
      } catch (e) {
        streamError = 'Kare akışı başlatılamadı: $e';
      }
      if (!mounted || gen != _generation) {
        await controller.dispose();
        return;
      }
    }
    setState(() {
      _controller = controller;
      _error = error;
      _streamError = streamError;
      _opening = false;
    });
  }

  Future<void> _closeCamera() async {
    _generation++;
    await _disposeController();
    if (mounted) setState(() => _opening = false);
  }

  Future<void> _disposeController() async {
    final c = _controller;
    if (c == null) return;
    if (mounted) {
      setState(() => _controller = null);
    } else {
      _controller = null;
    }
    try {
      if (c.value.isStreamingImages) await c.stopImageStream();
    } catch (_) {}
    await c.dispose();
  }

  void _switchCamera() {
    if (_cameras.length < 2) return;
    _cameraIndex = (_cameraIndex + 1) % _cameras.length;
    _vision.tracker.reset(); // farklı kamera, farklı geometri
    _openCamera();
  }

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        _buildPreview(),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: FilledButton.icon(
                onPressed: _cameras.length > 1 && !_opening ? _switchCamera : null,
                icon: const Icon(Icons.cameraswitch_rounded),
                label: const Text('Ön / Arka'),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: OutlinedButton.icon(
                onPressed: _opening ? null : _openCamera,
                icon: const Icon(Icons.refresh_rounded),
                label: const Text('Yeniden Aç'),
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        ListenableBuilder(listenable: _vision, builder: (context, _) => _buildVision()),
        const SizedBox(height: 12),
        ListenableBuilder(
          listenable: widget.telemetry,
          builder: (context, _) {
            final t = widget.telemetry;
            return _ValueSection(
              title: t.simulated ? 'Telemetri (simülasyon, 1 Hz)' : 'Telemetri (BLE, 1 Hz)',
              icon: Icons.sensors_rounded,
              values: [
                ('seq', '${t.seq}'),
                ('Şarj', '${t.batteryPct} %'),
                ('Şarj oluyor', t.charging ? 'Evet' : 'Hayır'),
                ('Eğim', '${formatSigned(t.tiltDeg, digits: 2)}°'),
                ('Batarya', '${t.batteryMv} mV'),
                ('robot_ms', '${t.robotMs}'),
                ('Kayıp paket', '${t.lostPackets}'),
                ('Kopma sayısı', '${t.outages.length}'),
              ],
            );
          },
        ),
      ],
    );
  }

  Widget _buildPreview() {
    final c = _controller;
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
                    listenable: _vision,
                    builder: (context, _) => CustomPaint(
                      painter: _MarkerOverlayPainter(
                        markers: _vision.markers,
                        imageWidth: _vision.imageWidth,
                        imageHeight: _vision.imageHeight,
                        quarterTurns: _quarterTurns(c),
                        mirror: c.description.lensDirection == CameraLensDirection.front,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const _Reticle(),
          Positioned(
            left: 10,
            top: 10,
            child: _Badge(
              icon: Icons.circle,
              iconColor: Colors.redAccent,
              text: 'CANLI · ${_lensName(c.description.lensDirection)}',
            ),
          ),
          Positioned(
            right: 10,
            top: 10,
            child: ListenableBuilder(
              listenable: _vision,
              builder: (context, _) => _Badge(
                icon: Icons.speed_rounded,
                text: '${_vision.processHz.toStringAsFixed(1)} Hz',
              ),
            ),
          ),
        ],
      );
    } else if (_error != null) {
      content = _PreviewMessage(icon: Icons.no_photography_rounded, text: _error!);
    } else if (_opening) {
      content = const _PreviewMessage(icon: Icons.photo_camera_rounded, text: 'Kamera açılıyor…', busy: true);
    } else {
      content = const _PreviewMessage(icon: Icons.photo_camera_rounded, text: 'Kamera kapalı');
    }

    return ClipRRect(
      borderRadius: BorderRadius.circular(18),
      child: AspectRatio(
        aspectRatio: 3 / 4,
        child: ColoredBox(color: YtuColors.navyDark, child: content),
      ),
    );
  }

  /// Ham kare (sensör yönünde) ile ekrandaki önizleme arasındaki dönüş.
  static int _quarterTurns(CameraController c) {
    final device = switch (c.value.deviceOrientation) {
      DeviceOrientation.portraitUp => 0,
      DeviceOrientation.landscapeLeft => 90,
      DeviceOrientation.portraitDown => 180,
      DeviceOrientation.landscapeRight => 270,
    };
    final sensor = c.description.sensorOrientation;
    final deg = c.description.lensDirection == CameraLensDirection.front
        ? (sensor + device) % 360
        : (sensor - device + 360) % 360;
    return deg ~/ 90;
  }

  Widget _buildVision() {
    final v = _vision;
    final d = v.decision;
    final cal = v.calibration;
    final robot = v.tracker.robotMarker;
    final ground = v.tracker.robotGround;
    final dist = v.tracker.robotPose?.distance;
    final planeReady = v.tracker.plane.plane != null;

    String cm(double m) => '${formatSigned(m * 100, digits: 1)} cm';

    return Column(
      children: [
        _CalibrationCard(
          calibration: cal,
          onCalibrate: _showCalibrationDialog,
          streamError: _streamError,
        ),
        const SizedBox(height: 12),
        _MotionCard(
          decision: d,
          robotVisible: v.isVisible(VisionConfig.robotId),
          planeReady: planeReady,
          planeSamples: v.tracker.plane.sampleCount,
          history: v.history.toList(),
          onReset: () => v.tracker.reset(),
        ),
        const SizedBox(height: 12),
        _ValueSection(
          title: 'ArUco (DICT_4X4_50, 5 cm)',
          icon: Icons.qr_code_2_rounded,
          values: [
            for (final id in const [VisionConfig.robotId, VisionConfig.boxId, VisionConfig.chargerId])
              ('ID $id · ${VisionConfig.markerName(id)}', v.isVisible(id) ? 'Görünüyor' : 'Yok'),
            ('Kenar (ID 0)', robot == null ? '—' : '${robot.meanSidePx.toStringAsFixed(1)} px'),
            ('Mesafe (ID 0)', dist == null ? '—' : '${(dist * 100).toStringAsFixed(0)} cm'),
            ('Zemin x', ground == null ? '—' : cm(ground.x)),
            ('Zemin y', ground == null ? '—' : cm(ground.y)),
            ('Yön açısı', ground == null ? '—' : '${formatSigned(ground.yaw * 180 / math.pi)}°'),
            ('İşleme', '${v.processHz.toStringAsFixed(1)} Hz · ${v.processMs.toStringAsFixed(0)} ms'),
            ('Görüntü', v.imageWidth == 0 ? '—' : '${v.imageWidth}×${v.imageHeight}'),
          ],
        ),
      ],
    );
  }

  Future<void> _showCalibrationDialog() async {
    await showDialog<void>(
      context: context,
      builder: (context) => _CalibrationDialog(vision: _vision),
    );
  }

  static String _lensName(CameraLensDirection d) => switch (d) {
        CameraLensDirection.back => 'Arka',
        CameraLensDirection.front => 'Ön',
        CameraLensDirection.external => 'Harici',
      };
}

class _ValueSection extends StatelessWidget {
  const _ValueSection({required this.title, required this.icon, required this.values});

  final String title;
  final IconData icon;
  final List<(String, String)> values;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(icon, size: 18, color: YtuColors.gold),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    title,
                    style: const TextStyle(fontWeight: FontWeight.w700, color: YtuColors.navy),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            LayoutBuilder(
              builder: (context, constraints) {
                const spacing = 8.0;
                final columns = constraints.maxWidth > 420 ? 3 : 2;
                final w = (constraints.maxWidth - spacing * (columns - 1)) / columns;
                return Wrap(
                  spacing: spacing,
                  runSpacing: spacing,
                  children: [
                    for (final (label, value) in values)
                      SizedBox(width: w, child: _ValueTile(label: label, value: value)),
                  ],
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}

class _ValueTile extends StatelessWidget {
  const _ValueTile({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: YtuColors.background,
        borderRadius: BorderRadius.circular(10),
        border: const Border(left: BorderSide(color: YtuColors.gold, width: 3)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: const TextStyle(fontSize: 11, color: YtuColors.textMuted)),
          const SizedBox(height: 2),
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w700,
              color: YtuColors.navy,
              fontFeatures: tabularFigures,
            ),
          ),
        ],
      ),
    );
  }
}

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

class _Badge extends StatelessWidget {
  const _Badge({required this.icon, required this.text, this.iconColor = YtuColors.gold});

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
class _MarkerOverlayPainter extends CustomPainter {
  _MarkerOverlayPainter({
    required this.markers,
    required this.imageWidth,
    required this.imageHeight,
    required this.quarterTurns,
    required this.mirror,
  });

  final List<DetectedMarker> markers;
  final int imageWidth;
  final int imageHeight;
  final int quarterTurns;
  final bool mirror;

  static Color colorFor(int id) => switch (id) {
        VisionConfig.robotId => YtuColors.gold,
        VisionConfig.boxId => const Color(0xFF4CAF50),
        VisionConfig.chargerId => const Color(0xFF42A5F5),
        _ => Colors.white70,
      };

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
      final color = colorFor(m.id);
      final pts = [for (final c in m.corners) _map(c.x, c.y, size)];
      final path = Path()..addPolygon(pts, true);
      canvas.drawPath(
        path,
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = stroke,
      );
      // Sol üst köşe (marker'ın / robotun ön-sol köşesi) ve ileri yönü.
      canvas.drawCircle(pts[0], stroke * 1.8, Paint()..color = Colors.redAccent);
      final front = (pts[0] + pts[1]) / 2;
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
  bool shouldRepaint(_MarkerOverlayPainter old) =>
      old.markers != markers || old.quarterTurns != quarterTurns || old.mirror != mirror;
}

class _CalibrationCard extends StatelessWidget {
  const _CalibrationCard({required this.calibration, required this.onCalibrate, this.streamError});

  final CameraCalibration? calibration;
  final VoidCallback onCalibrate;
  final String? streamError;

  @override
  Widget build(BuildContext context) {
    final c = calibration;
    final text = c == null
        ? 'Kalibre edilmedi — mesafeler kaba tahmin.'
        : 'fx = ${c.fxPx.toStringAsFixed(0)} px  ·  ${c.distanceCm.toStringAsFixed(0)} cm\'de, '
            'kenar ${c.sidePx.toStringAsFixed(1)} px';
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(
                  c == null ? Icons.straighten_rounded : Icons.verified_rounded,
                  size: 18,
                  color: c == null ? YtuColors.warning : YtuColors.ok,
                ),
                const SizedBox(width: 8),
                const Expanded(
                  child: Text(
                    'Kamera kalibrasyonu',
                    style: TextStyle(fontWeight: FontWeight.w700, color: YtuColors.navy),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(text, style: const TextStyle(fontSize: 13, color: YtuColors.textMuted)),
            if (streamError != null) ...[
              const SizedBox(height: 6),
              Text(streamError!, style: const TextStyle(fontSize: 12, color: YtuColors.danger)),
            ],
            const SizedBox(height: 10),
            FilledButton.icon(
              onPressed: onCalibrate,
              icon: const Icon(Icons.tune_rounded),
              label: const Text('Kalibre Et'),
            ),
          ],
        ),
      ),
    );
  }
}

class _CalibrationDialog extends StatefulWidget {
  const _CalibrationDialog({required this.vision});

  final VisionPipeline vision;

  @override
  State<_CalibrationDialog> createState() => _CalibrationDialogState();
}

class _CalibrationDialogState extends State<_CalibrationDialog> {
  late final TextEditingController _cm = TextEditingController(
    text: widget.vision.calibration?.distanceCm.toStringAsFixed(0) ?? '50',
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
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'ID 0 marker\'ını (5 cm) kameraya dik tutup objektiften aşağıdaki '
                'mesafeye koyun, sonra Uygula\'ya basın.',
                style: TextStyle(fontSize: 13, height: 1.35),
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
                          ? 'ID 0 görünmüyor'
                          : 'ID 0: kenar ${side.toStringAsFixed(1)} px · şu anki tahmin '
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

/// 1 Hz hareket kararı: büyük durum etiketi, ayrıntılar ve son kararlar.
class _MotionCard extends StatelessWidget {
  const _MotionCard({
    required this.decision,
    required this.robotVisible,
    required this.planeReady,
    required this.planeSamples,
    required this.history,
    required this.onReset,
  });

  final MotionDecision decision;
  final bool robotVisible;
  final bool planeReady;
  final int planeSamples;
  final List<MotionDecision> history;
  final VoidCallback onReset;

  static IconData iconFor(MotionDecision d) => switch ((d.state, d.direction)) {
        (MotionState.moving, MotionDirection.forward) => Icons.arrow_upward_rounded,
        (MotionState.moving, MotionDirection.backward) => Icons.arrow_downward_rounded,
        (MotionState.turning, MotionDirection.left) => Icons.rotate_left_rounded,
        (MotionState.turning, MotionDirection.right) => Icons.rotate_right_rounded,
        (MotionState.balancing, _) => Icons.balance_rounded,
        _ => Icons.help_outline_rounded,
      };

  static String labelFor(MotionDecision d) =>
      d.direction == MotionDirection.none ? d.state.label : '${d.state.label} · ${d.direction.label}';

  @override
  Widget build(BuildContext context) {
    final d = decision;
    final known = d.state != MotionState.unknown;
    final String hint;
    if (!robotVisible) {
      hint = 'ID 0 (robot) görünmüyor.';
    } else if (!planeReady) {
      hint = 'Zemin düzlemi kestiriliyor… ($planeSamples kare)';
    } else {
      hint = 'Son 1 s: ileri ${formatSigned(d.forwardM * 100, digits: 1)} cm, '
          'yan ${formatSigned(d.lateralM * 100, digits: 1)} cm, '
          'dönüş ${formatSigned(d.yawDeg)}°';
    }

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.directions_run_rounded, size: 18, color: YtuColors.gold),
                const SizedBox(width: 8),
                const Expanded(
                  child: Text(
                    'Hareket (ID 0, 1 Hz)',
                    style: TextStyle(fontWeight: FontWeight.w700, color: YtuColors.navy),
                  ),
                ),
                TextButton.icon(
                  onPressed: onReset,
                  icon: const Icon(Icons.restart_alt_rounded, size: 18),
                  label: const Text('Sıfırla'),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Row(
              children: [
                Icon(iconFor(d), size: 40, color: known ? YtuColors.navy : YtuColors.stale),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    labelFor(d),
                    style: TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.w800,
                      color: known ? YtuColors.navy : YtuColors.stale,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(hint, style: const TextStyle(fontSize: 13, color: YtuColors.textMuted, fontFeatures: tabularFigures)),
            if (known) ...[
              const SizedBox(height: 4),
              Text(
                'Hız ${(d.speedMps * 100).toStringAsFixed(1)} cm/s · açısal ${formatSigned(d.angularDps)}°/s',
                style: const TextStyle(fontSize: 13, color: YtuColors.textMuted, fontFeatures: tabularFigures),
              ),
            ],
            if (history.length > 1) ...[
              const SizedBox(height: 10),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final h in history.skip(1))
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                      decoration: BoxDecoration(
                        color: YtuColors.background,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(iconFor(h), size: 14, color: YtuColors.textMuted),
                          const SizedBox(width: 4),
                          Text(
                            h.direction == MotionDirection.none ? h.state.label : h.direction.label,
                            style: const TextStyle(fontSize: 11, color: YtuColors.textMuted),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}
