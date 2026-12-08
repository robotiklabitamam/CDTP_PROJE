import 'package:material_ui/material_ui.dart';

import '../../ble/robot_link.dart';
import '../../protocol/robot_protocol.dart';
import '../theme.dart';
import '../widgets/section_card.dart';

/// 1. sekme: BLE cihaz tarama/bağlantı, manuel komutlar ve komut olayları.
class ControlPage extends StatelessWidget {
  const ControlPage({
    super.key,
    required this.link,
    required this.simulationAvailable,
    required this.onSimulationChanged,
  });

  final RobotLink link;

  /// Gerçek BLE bu platformda varsa simülasyon anahtarı gösterilir.
  final bool simulationAvailable;
  final ValueChanged<bool> onSimulationChanged;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: link,
      builder: (context, _) => ListView(
        padding: const EdgeInsets.all(16),
        children: [
          _ConnectionCard(
            link: link,
            simulationAvailable: simulationAvailable,
            onSimulationChanged: onSimulationChanged,
          ),
          const SizedBox(height: 14),
          SectionCard(
            title: 'Manuel Komut',
            subtitle: 'Yalnızca geliştirme ve deneme içindir',
            icon: Icons.gamepad_rounded,
            child: _DirectionPad(link: link),
          ),
          const SizedBox(height: 14),
          _PowerCard(link: link),
          const SizedBox(height: 14),
          _CommandEventsCard(link: link),
        ],
      ),
    );
  }
}

class _ConnectionCard extends StatefulWidget {
  const _ConnectionCard({required this.link, required this.simulationAvailable, required this.onSimulationChanged});

  final RobotLink link;
  final bool simulationAvailable;
  final ValueChanged<bool> onSimulationChanged;

  @override
  State<_ConnectionCard> createState() => _ConnectionCardState();
}

class _ConnectionCardState extends State<_ConnectionCard> {
  String? _selectedId;

  FoundDevice? get _selected {
    final devices = widget.link.foundDevices;
    if (devices.isEmpty) return null;
    return devices.where((d) => d.id == _selectedId).firstOrNull ?? devices.where((d) => d.isRobot).firstOrNull;
  }

  @override
  Widget build(BuildContext context) {
    final link = widget.link;
    final (pillLabel, pillColor) = switch (link.status) {
      LinkStatus.connected => ('Bağlı', YtuColors.ok),
      LinkStatus.searching => (link.device == null ? 'Aranıyor' : 'Bağlanıyor', YtuColors.warning),
      LinkStatus.disconnected => ('Kopuk', YtuColors.danger),
      LinkStatus.idle => ('Bağlı değil', YtuColors.textMuted),
    };
    final hasDevice = link.device != null;

    return SectionCard(
      title: 'Robot Bağlantısı',
      subtitle: link.simulated ? 'Simülasyon · ${RobotUuids.advertisedName}' : 'BLE · ${RobotUuids.advertisedName}',
      icon: Icons.bluetooth_rounded,
      trailing: _Pill(label: pillLabel, color: pillColor),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (hasDevice) _connectedBox(link) else _deviceList(link),
          if (link.error != null) ...[
            const SizedBox(height: 8),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Icon(Icons.error_outline_rounded, size: 16, color: YtuColors.danger),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(link.error!, style: const TextStyle(fontSize: 12, color: YtuColors.danger)),
                ),
              ],
            ),
          ],
          const SizedBox(height: 12),
          if (hasDevice)
            OutlinedButton.icon(
              onPressed: link.disconnect,
              icon: const Icon(Icons.link_off_rounded),
              label: const Text('Bağlantıyı Kes'),
            )
          else
            Row(
              children: [
                Expanded(
                  child: FilledButton.icon(
                    onPressed: link.scanning ? link.stopScan : link.startScan,
                    icon: link.scanning
                        ? const SizedBox.square(
                            dimension: 18,
                            child: CircularProgressIndicator(strokeWidth: 2.5, color: Colors.white),
                          )
                        : const Icon(Icons.radar_rounded),
                    label: Text(link.scanning ? 'Durdur' : 'Cihaz Ara'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _selected == null ? null : () => link.connect(_selected!),
                    icon: const Icon(Icons.link_rounded),
                    label: const Text('Bağlan'),
                  ),
                ),
              ],
            ),
          if (widget.simulationAvailable) ...[
            const SizedBox(height: 4),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              title: const Text('Simülasyon modu', style: TextStyle(fontWeight: FontWeight.w600)),
              subtitle: const Text('Robot olmadan sahte telemetri ve komut olayları'),
              value: link.simulated,
              onChanged: widget.onSimulationChanged,
            ),
          ],
        ],
      ),
    );
  }

  Widget _box({required Widget child}) => Container(
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(color: YtuColors.background, borderRadius: BorderRadius.circular(12)),
    child: child,
  );

  Widget _connectedBox(RobotLink link) {
    final d = link.device!;
    final info = switch (link.status) {
      LinkStatus.connected =>
        'Telemetri alınıyor · seq ${link.seq}'
            '${link.lostPackets > 0 ? ' · ${link.lostPackets} kayıp paket' : ''}',
      LinkStatus.disconnected => 'Bağlantı koptu, yeniden bağlanılıyor…',
      _ => 'Bağlanılıyor…',
    };
    return _box(
      child: Row(
        children: [
          Icon(
            link.isConnected ? Icons.smart_toy_rounded : Icons.smart_toy_outlined,
            color: link.isConnected ? YtuColors.ok : YtuColors.navy,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  d.name,
                  style: const TextStyle(fontWeight: FontWeight.w700, color: YtuColors.navy),
                ),
                const SizedBox(height: 2),
                Text(info, style: const TextStyle(fontSize: 12, color: YtuColors.textMuted)),
              ],
            ),
          ),
          if (!link.isConnected)
            const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2.5)),
        ],
      ),
    );
  }

  Widget _deviceList(RobotLink link) {
    final devices = link.foundDevices;
    if (devices.isEmpty) {
      return _box(
        child: Row(
          children: [
            const Icon(Icons.smart_toy_outlined, color: YtuColors.navy),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                link.scanning
                    ? 'Robot aranıyor…\nESP32\'nin açık ve yakında olduğundan emin olun.'
                    : 'Henüz cihaz bulunmadı.\n"Cihaz Ara" ile taramayı başlatın.',
                style: const TextStyle(color: YtuColors.textMuted, fontSize: 13),
              ),
            ),
          ],
        ),
      );
    }
    final selected = _selected;
    return Material(
      color: YtuColors.background,
      borderRadius: BorderRadius.circular(12),
      clipBehavior: Clip.antiAlias,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 240),
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.symmetric(vertical: 4),
          children: [
            for (final d in devices)
              ListTile(
                dense: true,
                selected: d.id == selected?.id,
                selectedTileColor: YtuColors.navy.withValues(alpha: 0.08),
                leading: Icon(
                  d.isRobot ? Icons.smart_toy_rounded : Icons.bluetooth_rounded,
                  color: d.isRobot ? YtuColors.navy : YtuColors.textMuted,
                ),
                title: Text(d.name, style: TextStyle(fontWeight: d.isRobot ? FontWeight.w700 : FontWeight.w500)),
                subtitle: Text('${d.rssi} dBm${d.isRobot ? ' · CDTP robotu' : ''}'),
                trailing: d.id == selected?.id ? const Icon(Icons.check_circle_rounded, color: YtuColors.navy) : null,
                onTap: () => setState(() => _selectedId = d.id),
              ),
          ],
        ),
      ),
    );
  }
}

/// Robotu aç/kapat ve ESP32'yi yeniden başlat (BOOT/EN tuşuna basmak yerine).
class _PowerCard extends StatelessWidget {
  const _PowerCard({required this.link});

  final RobotLink link;

  @override
  Widget build(BuildContext context) {
    final can = link.canSend;
    // Durum telemetrideki motors_enabled bitinden okunur; tahmin edilmez.
    final known = link.isConnected && !link.isStale;
    final on = link.motorsEnabled;
    final (pillLabel, pillColor) = !known
        ? ('Bilinmiyor', YtuColors.textMuted)
        : on
        ? ('Açık', YtuColors.ok)
        : ('Kapalı', YtuColors.danger);
    // Test sırasında yalnızca kapatmaya izin var (uygulama.md 4.3).
    final toggleCmd = on ? RobotCommand.powerOff : RobotCommand.powerOn;
    final toggleOk =
        can && known && (!link.testMode || RobotLink.allowedInTest(toggleCmd));

    return SectionCard(
      title: 'Robot Gücü',
      subtitle: 'Motorlar ve denge · ESP32 açık kalır',
      icon: Icons.power_settings_new_rounded,
      trailing: _Pill(label: pillLabel, color: pillColor),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                flex: 3,
                child: FilledButton.icon(
                  key: const Key('power-toggle'),
                  onPressed: toggleOk ? () => _send(context, toggleCmd) : null,
                  style: FilledButton.styleFrom(
                    backgroundColor: on ? YtuColors.danger : YtuColors.ok,
                    foregroundColor: Colors.white,
                    minimumSize: const Size.fromHeight(48),
                  ),
                  icon: const Icon(Icons.power_settings_new_rounded),
                  label: Text(on ? 'Robotu Kapat' : 'Robotu Aç'),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                flex: 2,
                child: OutlinedButton.icon(
                  key: const Key('power-restart'),
                  onPressed: can && !link.testMode
                      ? () => _confirmRestart(context)
                      : null,
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size.fromHeight(48),
                  ),
                  icon: const Icon(Icons.restart_alt_rounded),
                  label: const Text('Yeniden Başlat'),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            !can
                ? 'Önce robota bağlanın.'
                : 'Kapalıyken hareket komutları reddedilir. Yeniden başlatınca bağlantı '
                      'birkaç saniye kopar ve uygulama kendiliğinden yeniden bağlanır.',
            style: const TextStyle(fontSize: 12, color: YtuColors.textMuted),
          ),
        ],
      ),
    );
  }

  Future<void> _confirmRestart(BuildContext context) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('ESP32 yeniden başlatılsın mı?'),
        content: const Text(
          'Robot durur, bağlantı birkaç saniye kopar ve ardından otomatik olarak geri gelir.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Vazgeç'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Yeniden Başlat'),
          ),
        ],
      ),
    );
    if (ok == true && context.mounted) await _send(context, RobotCommand.restart);
  }

  Future<void> _send(BuildContext context, RobotCommand c) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    final e = await link.send(c);
    if (e.error != null) {
      messenger
        ?..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(content: Text('${c.label} gönderilemedi: ${e.error}')),
        );
    }
  }
}


class _DirectionPad extends StatelessWidget {
  const _DirectionPad({required this.link});

  final RobotLink link;

  @override
  Widget build(BuildContext context) {
    const gap = 10.0;
    final can = link.canSend;
    final moveOk = can && !link.testMode;
    Widget btn(RobotCommand c, IconData icon, String label, {bool stop = false}) => _PadButton(
      icon: icon,
      label: label,
      stop: stop,
      onPressed: (stop ? can : moveOk) ? () => _send(context, c) : null,
    );

    return Column(
      children: [
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 300),
            child: Column(
              children: [
                Row(
                  children: [
                    const Spacer(),
                    const SizedBox(width: gap),
                    btn(RobotCommand.forward, Icons.arrow_upward_rounded, 'İLERİ'),
                    const SizedBox(width: gap),
                    const Spacer(),
                  ],
                ),
                const SizedBox(height: gap),
                Row(
                  children: [
                    btn(RobotCommand.left, Icons.turn_left_rounded, 'SOL'),
                    const SizedBox(width: gap),
                    btn(RobotCommand.stop, Icons.stop_rounded, 'DUR', stop: true),
                    const SizedBox(width: gap),
                    btn(RobotCommand.right, Icons.turn_right_rounded, 'SAĞ'),
                  ],
                ),
                const SizedBox(height: gap),
                Row(
                  children: [
                    const Spacer(),
                    const SizedBox(width: gap),
                    btn(RobotCommand.backward, Icons.arrow_downward_rounded, 'GERİ'),
                    const SizedBox(width: gap),
                    const Spacer(),
                  ],
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            const Icon(Icons.info_outline_rounded, size: 16, color: YtuColors.gold),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                !can
                    ? 'Komut göndermek için önce robota bağlanın.'
                    : 'Kabul testlerinde komutlar yalnızca eldivenden gelir. '
                          'Test sırasında yalnızca DUR aktif kalır.',
                style: const TextStyle(fontSize: 12, color: YtuColors.textMuted),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Future<void> _send(BuildContext context, RobotCommand c) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    final e = await link.send(c);
    if (e.error != null) {
      messenger
        ?..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text('${c.label} gönderilemedi: ${e.error}')));
    }
  }
}

class _PadButton extends StatelessWidget {
  const _PadButton({required this.icon, required this.label, required this.onPressed, this.stop = false});

  final IconData icon;
  final String label;
  final bool stop;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: AspectRatio(
        aspectRatio: 1,
        child: FilledButton(
          onPressed: onPressed,
          style: FilledButton.styleFrom(
            padding: EdgeInsets.zero,
            backgroundColor: stop ? YtuColors.gold : YtuColors.navy,
            foregroundColor: stop ? YtuColors.navy : Colors.white,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(stop ? 100 : 20)),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: stop ? 38 : 32),
              const SizedBox(height: 2),
              Text(label, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w800, letterSpacing: 0.5)),
            ],
          ),
        ),
      ),
    );
  }
}

class _CommandEventsCard extends StatelessWidget {
  const _CommandEventsCard({required this.link});

  final RobotLink link;

  @override
  Widget build(BuildContext context) {
    const header = TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: YtuColors.textMuted);
    final log = link.commandLog.take(10).toList();
    return SectionCard(
      title: 'Son Komut Olayları',
      icon: Icons.history_rounded,
      child: Column(
        children: [
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 4),
            child: Row(
              children: [
                Expanded(flex: 3, child: Text('Komut', style: header)),
                Expanded(flex: 3, child: Text('Kaynak', style: header)),
                Expanded(
                  flex: 2,
                  child: Text('Gecikme', style: header, textAlign: TextAlign.end),
                ),
              ],
            ),
          ),
          const Divider(height: 18),
          if (log.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 10),
              child: Text('Henüz komut olayı yok', style: TextStyle(color: YtuColors.textMuted.withValues(alpha: 0.9))),
            )
          else
            for (final e in log) _EventRow(entry: e),
        ],
      ),
    );
  }
}

class _EventRow extends StatelessWidget {
  const _EventRow({required this.entry});

  final CommandLogEntry entry;

  @override
  Widget build(BuildContext context) {
    final e = entry;
    final (IconData icon, Color color, String tip) = switch (e) {
      CommandLogEntry(error: final String err) => (Icons.error_rounded, YtuColors.danger, err),
      CommandLogEntry(status: CommandStatus.applied) => (Icons.check_circle_rounded, YtuColors.ok, 'Uygulandı'),
      CommandLogEntry(status: null) => (Icons.schedule_rounded, YtuColors.textMuted, 'Robot onayı bekleniyor'),
      CommandLogEntry(status: final s?) => (Icons.cancel_rounded, YtuColors.warning, s.label),
    };
    final latency = e.writeLatency != null
        ? '${e.writeLatency!.inMilliseconds} ms'
        : e.gloveLatencyMs != null
        ? '${e.gloveLatencyMs} ms'
        : '—';
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 5),
      child: Row(
        children: [
          Expanded(
            flex: 3,
            child: Row(
              children: [
                Tooltip(
                  message: tip,
                  child: Icon(icon, size: 16, color: color),
                ),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    e.label,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w700, color: YtuColors.navy, fontSize: 13),
                  ),
                ),
              ],
            ),
          ),
          Expanded(flex: 3, child: Text(e.source.label, style: const TextStyle(fontSize: 13))),
          Expanded(
            flex: 2,
            child: Text(
              latency,
              textAlign: TextAlign.end,
              style: TextStyle(fontSize: 13, fontFeatures: tabularFigures),
            ),
          ),
        ],
      ),
    );
  }
}

class _Pill extends StatelessWidget {
  const _Pill({required this.label, required this.color});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(color: color.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(20)),
      child: Text(
        label,
        style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: color),
      ),
    );
  }
}
