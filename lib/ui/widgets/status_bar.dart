import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../ble/robot_link.dart';
import '../../vision/charge_monitor.dart';
import '../theme.dart';

/// Her sayfanın üstündeki sabit çubuk (README 4.1):
/// solda eğim, ortada BLE durumu, sağda robotun ölçtüğü pil yüzdesi.
/// ⚡ istasyon ışığından, kamerayla algılanır ([ChargeMonitor]).
class StatusBar extends StatelessWidget implements PreferredSizeWidget {
  const StatusBar({super.key, required this.telemetry, required this.charge});

  final RobotLink telemetry;
  final ChargeMonitor charge;

  static const double height = 44;

  @override
  Size get preferredSize => const Size.fromHeight(height);

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([telemetry, charge]),
      builder: (context, _) {
        final t = telemetry;
        final disconnected = t.link == LinkStatus.disconnected;
        final hasData = t.telemetry != null;
        final stale = t.isStale;
        final fg = disconnected ? Colors.white : YtuColors.navy;

        return Container(
          height: height,
          padding: const EdgeInsets.symmetric(horizontal: 16),
          decoration: BoxDecoration(
            color: disconnected ? YtuColors.danger : Colors.white,
            border: const Border(bottom: BorderSide(color: YtuColors.gold, width: 2)),
          ),
          child: DefaultTextStyle.merge(
            style: TextStyle(
              color: fg,
              fontWeight: FontWeight.w700,
              fontSize: 15,
              fontFeatures: tabularFigures,
            ),
            child: Row(
              children: [
                Expanded(
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: _Tilt(tiltDeg: hasData ? t.tiltDeg : null, stale: stale, baseColor: fg),
                  ),
                ),
                _Link(status: t.link, simulated: t.simulated, color: fg),
                Expanded(
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: _Battery(
                        // Robot, pil ölçümü bağlı değilken 0 mV gönderir.
                        pct: hasData && t.batteryMv > 0 ? t.batteryPct : null,
                        stale: stale,
                        charging: charge.charging,
                        baseColor: fg,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

String formatSigned(double v, {int digits = 1}) {
  final s = v.abs().toStringAsFixed(digits);
  if (double.parse(s) == 0) return s;
  return v < 0 ? '−$s' : s;
}

class _Tilt extends StatelessWidget {
  const _Tilt({required this.tiltDeg, required this.stale, required this.baseColor});

  /// Hiç telemetri gelmediyse null.
  final double? tiltDeg;
  final bool stale;
  final Color baseColor;

  @override
  Widget build(BuildContext context) {
    final tiltDeg = this.tiltDeg;
    if (tiltDeg == null) {
      return const Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.arrow_upward_rounded, size: 18, color: YtuColors.stale),
          SizedBox(width: 4),
          Text('—°', style: TextStyle(color: YtuColors.stale)),
        ],
      );
    }
    final abs = tiltDeg.abs();
    final color = stale
        ? YtuColors.stale
        : abs > 30
        ? YtuColors.danger
        : abs > 15
        ? YtuColors.warning
        : baseColor;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Transform.rotate(
          angle: tiltDeg * math.pi / 180,
          child: Icon(Icons.arrow_upward_rounded, size: 18, color: color),
        ),
        const SizedBox(width: 4),
        Text('${formatSigned(tiltDeg)}°', style: TextStyle(color: color)),
        if (stale) const _NoData(),
      ],
    );
  }
}

class _Battery extends StatelessWidget {
  const _Battery({
    required this.pct,
    required this.charging,
    required this.stale,
    required this.baseColor,
  });

  /// Telemetri ya da pil ölçümü yoksa null.
  final int? pct;
  final bool charging;
  final bool stale;
  final Color baseColor;

  IconData get _icon {
    final pct = this.pct;
    if (pct == null) return Icons.battery_unknown_rounded;
    if (pct >= 95) return Icons.battery_full_rounded;
    if (pct >= 80) return Icons.battery_6_bar_rounded;
    if (pct >= 65) return Icons.battery_5_bar_rounded;
    if (pct >= 50) return Icons.battery_4_bar_rounded;
    if (pct >= 35) return Icons.battery_3_bar_rounded;
    if (pct >= 20) return Icons.battery_2_bar_rounded;
    if (pct >= 10) return Icons.battery_1_bar_rounded;
    return Icons.battery_alert_rounded;
  }

  @override
  Widget build(BuildContext context) {
    final pct = this.pct;
    final color = pct == null || stale
        ? YtuColors.stale
        : pct < 20 && baseColor != Colors.white
        ? YtuColors.danger
        : baseColor;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (pct != null && stale) const _NoData(),
        if (charging)
          const Icon(Icons.bolt_rounded, size: 18, color: YtuColors.gold),
        Icon(_icon, size: 18, color: color),
        const SizedBox(width: 2),
        Text(pct == null ? '—%' : '$pct%', style: TextStyle(color: color)),
      ],
    );
  }
}

class _Link extends StatelessWidget {
  const _Link({required this.status, required this.simulated, required this.color});

  final LinkStatus status;
  final bool simulated;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final (icon, label) = switch (status) {
      LinkStatus.connected => (Icons.bluetooth_connected_rounded, 'Bağlı'),
      LinkStatus.searching => (Icons.bluetooth_searching_rounded, 'Aranıyor'),
      LinkStatus.disconnected => (Icons.bluetooth_disabled_rounded, 'Kopuk'),
      LinkStatus.idle => (Icons.bluetooth_rounded, 'Bağlı değil'),
    };
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 18, color: color),
        const SizedBox(width: 4),
        Text(label, style: TextStyle(color: color, fontSize: 13)),
        if (simulated) ...[
          const SizedBox(width: 6),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
            decoration: BoxDecoration(
              color: YtuColors.gold,
              borderRadius: BorderRadius.circular(5),
            ),
            child: const Text(
              'SİM',
              style: TextStyle(fontSize: 10, color: YtuColors.navy, fontWeight: FontWeight.w800),
            ),
          ),
        ],
      ],
    );
  }
}

class _NoData extends StatelessWidget {
  const _NoData();

  @override
  Widget build(BuildContext context) {
    return const Padding(
      padding: EdgeInsets.symmetric(horizontal: 4),
      child: Text(
        'veri yok',
        style: TextStyle(fontSize: 11, color: YtuColors.stale, fontWeight: FontWeight.w500),
      ),
    );
  }
}
