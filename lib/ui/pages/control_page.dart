import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../audio/voice_announcer.dart';
import '../../ble/robot_link.dart';
import '../../protocol/robot_protocol.dart';
import '../theme.dart';
import '../widgets/section_card.dart';
import '../widgets/status_bar.dart' show formatSigned;

/// 1. sekme: BLE cihaz tarama/bağlantı, manuel komutlar ve komut olayları.
class ControlPage extends StatelessWidget {
  const ControlPage({
    super.key,
    required this.link,
    required this.voice,
    required this.simulationAvailable,
    required this.onSimulationChanged,
  });

  final RobotLink link;
  final VoiceAnnouncer voice;

  /// Gerçek BLE bu platformda varsa simülasyon anahtarı gösterilir.
  final bool simulationAvailable;
  final ValueChanged<bool> onSimulationChanged;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: link,
      builder: (context, _) {
        final connection = _ConnectionCard(
          key: const ValueKey('connection'),
          link: link,
          simulationAvailable: simulationAvailable,
          onSimulationChanged: onSimulationChanged,
        );
        final controls = [
          _PowerCard(key: const ValueKey('power'), link: link),
          SectionCard(
            key: const ValueKey('manual'),
            title: 'Manuel Komut',
            subtitle: 'Bir basış = bir hareket; robot kendisi durur',
            icon: Icons.gamepad_rounded,
            child: Column(
              children: [
                _DirectionPad(link: link),
                _VoiceSwitch(voice: voice),
              ],
            ),
          ),
        ];
        // Bağlanınca Aç/Kapat ve DUR kaydırmadan görünsün diye üste geçer.
        final cards = [
          if (link.device == null) connection,
          ...controls,
          if (link.device != null) connection,
          _CommandEventsCard(key: const ValueKey('events'), link: link),
        ];
        return ListView(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 2),
          children: [
            for (final c in cards) Padding(key: c.key, padding: const EdgeInsets.only(bottom: 14), child: c),
          ],
        );
      },
    );
  }
}

class _VoiceSwitch extends StatelessWidget {
  const _VoiceSwitch({required this.voice});

  final VoiceAnnouncer voice;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: voice,
    builder: (context, _) => SwitchListTile(
      key: const Key('voice-switch'),
      contentPadding: EdgeInsets.zero,
      dense: true,
      value: voice.enabled,
      onChanged: voice.setEnabled,
      title: const Text('Sesli bildirim', style: TextStyle(fontWeight: FontWeight.w600)),
      subtitle: const Text('Robot hareket edince telefon söyler (eldivende de)'),
    ),
  );
}

class _ConnectionCard extends StatefulWidget {
  const _ConnectionCard({super.key, required this.link, required this.simulationAvailable, required this.onSimulationChanged});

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
class _PowerCard extends StatefulWidget {
  const _PowerCard({super.key, required this.link});

  final RobotLink link;

  @override
  State<_PowerCard> createState() => _PowerCardState();
}

class _PowerCardState extends State<_PowerCard> {
  RobotCommand? _pending;

  /// Son güç komutunun başarısızlık nedeni (robot açılınca silinir).
  String? _problem;

  RobotLink get link => widget.link;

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
    // Durum bilinmiyorsa güvenli olan (KAPAT) sunulur. Test sırasında yalnızca
    // kapatmaya izin var (uygulama.md 4.3).
    final toggleCmd = known && !on ? RobotCommand.powerOn : RobotCommand.powerOff;
    final off = toggleCmd == RobotCommand.powerOff;
    final toggleOk = can && _pending != toggleCmd && (!link.testMode || RobotLink.allowedInTest(toggleCmd));
    final problem = known && on ? null : _problem;

    return SectionCard(
      title: 'Robot Gücü',
      subtitle: 'Motorlar ve denge · ESP32 açık kalır',
      icon: Icons.power_settings_new_rounded,
      trailing: _Pill(label: pillLabel, color: pillColor),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          FilledButton.icon(
            key: const Key('power-toggle'),
            onPressed: toggleOk ? () => _send(toggleCmd) : null,
            style: FilledButton.styleFrom(
              backgroundColor: off ? YtuColors.danger : YtuColors.ok,
              foregroundColor: Colors.white,
              minimumSize: const Size.fromHeight(60),
            ),
            icon: const Icon(Icons.power_settings_new_rounded, size: 28),
            label: Text(
              off ? 'Robotu Kapat' : 'Robotu Aç',
              style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w800),
            ),
          ),
          if (problem != null) ...[
            const SizedBox(height: 8),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Icon(Icons.warning_amber_rounded, size: 18, color: YtuColors.danger),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    problem,
                    style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: YtuColors.danger),
                  ),
                ),
              ],
            ),
          ],
          const SizedBox(height: 4),
          Row(
            children: [
              Expanded(
                child: Text(
                  !can
                      ? 'Önce robota bağlanın.'
                      : off
                      ? 'Kapatınca motorlar durur, robot devrilir: tutun.'
                      : 'Robotu dik tutun (eğim 20°\'den az), sonra Aç\'a basın.',
                  style: const TextStyle(fontSize: 12, color: YtuColors.textMuted),
                ),
              ),
              TextButton.icon(
                key: const Key('power-restart'),
                onPressed: can && !link.testMode ? () => _confirmRestart(context) : null,
                icon: const Icon(Icons.restart_alt_rounded, size: 18),
                label: const Text('Yeniden Başlat'),
              ),
            ],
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
          'Robotu tutun: motorlar durur ve dengedeki robot devrilir. Bağlantı birkaç saniye kopar, '
          'sonra kendiliğinden geri gelir. Robot kapalı başlar; dik tutup Robotu Aç\'a basın.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Vazgeç')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Yeniden Başlat')),
        ],
      ),
    );
    if (ok == true && mounted) await _send(RobotCommand.restart);
  }

  Future<void> _send(RobotCommand c) async {
    setState(() {
      _pending = c;
      _problem = null;
    });
    final (entry, status) = await link.sendAndConfirm(c);
    if (!mounted) return;
    setState(() {
      _pending = null;
      _problem = commandProblem(link, entry, status);
    });
  }
}

/// Komut robotta uygulanmadıysa kullanıcıya gösterilecek neden, yoksa null.
String? commandProblem(RobotLink link, CommandLogEntry entry, CommandStatus? status) {
  final c = entry.command!;
  if (entry.ignored) return null;
  if (entry.error != null) return '${c.label} gönderilemedi: ${entry.error}';
  return switch (status) {
    CommandStatus.applied => null,
    CommandStatus.rejected when c == RobotCommand.powerOn =>
      link.tiltDeg.abs() >= 20
          ? 'Robot açılmadı: yatık ya da çok eğik (şu an ${formatSigned(link.tiltDeg)}°). '
                'Robotu dik tutun (eğim 20°\'den az) ve yeniden deneyin.'
          : 'Robot açılmadı: eğim 20°\'yi aşıyor ya da eğim sensörü (IMU) okunamıyor. '
                'Robotu dik tutup yeniden deneyin; sürerse sensör bağlantısını kontrol edin.',
    CommandStatus.rejected when c.isMotion && link.isConnected && !link.motorsEnabled =>
      '${c.label} reddedildi: robot kapalı. Önce Robotu Aç\'a basın.',
    CommandStatus.rejected when c.isMotion =>
      '${c.label} reddedildi: robot hâlâ önceki hareketini yapıyor ya da eldiven bağlı '
          '(eldiven bağlıyken telefondan hareket komutu alınmaz).',
    CommandStatus.rejected => '${c.label} robot tarafından reddedildi.',
    CommandStatus.invalid => 'Robotun yazılımı ${c.label} komutunu tanımıyor. Robot yazılımını güncelleyin.',
    // Yeniden başlatmada cevap gelmeden bağlantı kopabilir.
    _ => c == RobotCommand.restart ? null : 'Robot ${c.label} komutuna cevap vermedi.',
  };
}

class _DirectionPad extends StatelessWidget {
  const _DirectionPad({required this.link});

  final RobotLink link;

  @override
  Widget build(BuildContext context) {
    const gap = 10.0;
    final can = link.canSend;
    // Hareket sürerken yön tuşları kilitlidir: bir basış tek komuttur. DUR hep açık.
    final active = link.activeMotion;
    final poweredOff = can && link.isConnected && !link.motorsEnabled;
    final moveOk = can && !link.testMode && active == null && !poweredOff;
    Widget btn(RobotCommand c, IconData icon, String label, {bool stop = false}) => _PadButton(
      icon: icon,
      label: label,
      amount: c.phoneAmount,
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
                    : link.testMode
                    ? 'Test sürüyor: yalnızca DUR ve Robotu Kapat aktif.'
                    : poweredOff
                    ? 'Robot kapalı. Robotu dik tutup Robotu Aç\'a basın.'
                    : active != null
                    ? 'Robot ${active.label} hareketini yapıyor (${active.phoneAmount}). DUR ile kesebilirsiniz.'
                    : 'İLERİ/GERİ yaklaşık 1 m gider, SOL/SAĞ yaklaşık 90° döner. '
                          'Kabul testlerinde komutlar eldivenden gelir (eldivende 0,5 m).',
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
    final (entry, status) = await link.sendAndConfirm(c);
    final problem = commandProblem(link, entry, status);
    if (problem != null && messenger != null && messenger.mounted) {
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(problem)));
    }
  }
}

class _PadButton extends StatefulWidget {
  const _PadButton({required this.icon, required this.label, required this.onPressed, this.amount, this.stop = false});

  final IconData icon;
  final String label;

  /// Hareketin miktarı ("1 m", "90°").
  final String? amount;
  final bool stop;
  final VoidCallback? onPressed;

  @override
  State<_PadButton> createState() => _PadButtonState();
}

class _PadButtonState extends State<_PadButton> {
  /// DUR bu dokunuşta parmak değer değmez gönderildi mi.
  bool _sentOnDown = false;

  @override
  Widget build(BuildContext context) {
    final stop = widget.stop;
    final onPressed = widget.onPressed;
    return Expanded(
      child: AspectRatio(
        aspectRatio: 1.4,
        // DUR parmağın kalkmasını beklemez: basılı tutulsa ya da parmak kaysa da gider.
        child: Listener(
          onPointerDown: stop && onPressed != null
              ? (_) {
                  _sentOnDown = true;
                  onPressed();
                }
              : null,
          // Parmak düğmenin dışında kalktıysa onPressed gelmez; işaret bir sonraki basışa kalmasın.
          onPointerUp: (_) => scheduleMicrotask(() => _sentOnDown = false),
          onPointerCancel: (_) => _sentOnDown = false,
          child: FilledButton(
            onPressed: onPressed == null
                ? null
                : () {
                    if (_sentOnDown) {
                      _sentOnDown = false;
                      return;
                    }
                    onPressed(); // yön tuşları ve erişilebilirlik dokunuşu
                  },
            style: FilledButton.styleFrom(
              padding: EdgeInsets.zero,
              backgroundColor: stop ? YtuColors.gold : YtuColors.navy,
              foregroundColor: stop ? YtuColors.navy : Colors.white,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(stop ? 100 : 20)),
            ),
            // Büyük yazı boyutunda taşmasın diye küçülür.
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(widget.icon, size: stop ? 34 : 28),
                  const SizedBox(height: 2),
                  Text(
                    widget.label,
                    style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w800, letterSpacing: 0.5),
                  ),
                  if (widget.amount != null)
                    Text(
                      widget.amount!,
                      style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: YtuColors.gold),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _CommandEventsCard extends StatelessWidget {
  const _CommandEventsCard({super.key, required this.link});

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
