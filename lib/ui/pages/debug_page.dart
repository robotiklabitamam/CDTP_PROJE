import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../ble/robot_link.dart';
import '../../vision/calibration_store.dart';
import '../../vision/camera_session.dart';
import '../../vision/motion_analyzer.dart';
import '../../vision/vision_pipeline.dart';
import '../theme.dart';
import '../widgets/aruco_settings_card.dart';
import '../widgets/camera_view.dart';
import '../widgets/status_bar.dart' show formatSigned;

/// 4. sekme (geçici): telefon kamerasını açar, ArUco marker'larını (DICT_4X4_50,
/// tespit eder ve robotun hareketini 1 Hz'de sınıflandırır.
///
/// Kamera [CameraSession] ile Test sekmesiyle paylaşılır; HomeShell yalnızca
/// bu sekme (ya da Test sekmesi) görünürken açık tutar.
class DebugPage extends StatelessWidget {
  const DebugPage({super.key, required this.camera, required this.telemetry});

  final CameraSession camera;
  final RobotLink telemetry;

  VisionPipeline get _vision => camera.vision;

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        CameraPreviewBox(camera: camera),
        const SizedBox(height: 12),
        ListenableBuilder(
          listenable: camera,
          builder: (context, _) => Row(
            children: [
              Expanded(
                child: FilledButton.icon(
                  onPressed: camera.canSwitch ? camera.switchCamera : null,
                  icon: const Icon(Icons.cameraswitch_rounded),
                  label: const Text('Ön / Arka'),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: camera.opening || camera.recording ? null : camera.open,
                  icon: const Icon(Icons.refresh_rounded),
                  label: const Text('Yeniden Aç'),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        ListenableBuilder(
          listenable: Listenable.merge([_vision, camera]),
          builder: (context, _) => _buildVision(context),
        ),
        const SizedBox(height: 12),
        ListenableBuilder(
          listenable: telemetry,
          builder: (context, _) {
            final t = telemetry;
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

  Widget _buildVision(BuildContext context) {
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
          onCalibrate: () => showCalibrationDialog(context, _vision),
          streamError: camera.streamError,
        ),
        const SizedBox(height: 12),
        ArucoSettingsCard(vision: _vision, enabled: !camera.recording),
        const SizedBox(height: 12),
        _MotionCard(
          decision: d,
          robotId: v.settings.robotId,
          robotVisible: v.robotVisible,
          planeReady: planeReady,
          planeSamples: v.tracker.plane.sampleCount,
          history: v.history.toList(),
          onReset: () => v.tracker.reset(),
        ),
        const SizedBox(height: 12),
        _ValueSection(
          title: 'ArUco (DICT_4X4_50)',
          icon: Icons.qr_code_2_rounded,
          values: [
            ('Robot (ID ${v.settings.robotId})', v.robotVisible ? 'Görünüyor' : 'Yok'),
            if (v.settings.boxId case final int id) ('Kutu (ID $id)', v.isVisible(id) ? 'Görünüyor' : 'Yok'),
            ('Kenar', robot == null ? '—' : '${robot.meanSidePx.toStringAsFixed(1)} px'),
            ('Mesafe', dist == null ? '—' : '${(dist * 100).toStringAsFixed(0)} cm'),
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

class _CalibrationCard extends StatelessWidget {
  const _CalibrationCard({required this.calibration, required this.onCalibrate, this.streamError});

  final CameraCalibration? calibration;
  final VoidCallback onCalibrate;
  final String? streamError;

  @override
  Widget build(BuildContext context) {
    final c = calibration;
    final text = c == null
        ? 'Yapılmadı (gerekmez): iPhone için varsayılan odak uzaklığı kullanılıyor.'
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
                  color: c == null ? YtuColors.gold : YtuColors.ok,
                ),
                const SizedBox(width: 8),
                const Expanded(
                  child: Text(
                    'Kamera kalibrasyonu (isteğe bağlı)',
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

/// 1 Hz hareket kararı: büyük durum etiketi, ayrıntılar ve son kararlar.
class _MotionCard extends StatelessWidget {
  const _MotionCard({
    required this.decision,
    required this.robotId,
    required this.robotVisible,
    required this.planeReady,
    required this.planeSamples,
    required this.history,
    required this.onReset,
  });

  final MotionDecision decision;
  final int robotId;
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
      hint = 'ID $robotId (robot) görünmüyor.';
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
                    'Hareket (1 Hz)',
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
