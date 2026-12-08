import 'dart:async';
import 'dart:math';

import '../protocol/robot_protocol.dart';
import 'robot_link.dart';

/// Robot ve ESP32 olmadan geliştirme için simülasyon (uygulama.md 4.2).
///
/// Taramada sahte bir `CDTP-ROBOT` bulur, bağlanınca 1 Hz dummy telemetri
/// üretir ve her komuta sahte `CMD_EVENT` döner. Değerlerin hiçbiri gerçek
/// ölçüm değildir.
class FakeRobotLink extends RobotLink {
  FakeRobotLink({Random? random, this.latency = const Duration(milliseconds: 60)})
    : _rng = random ?? Random();

  final Random _rng;

  /// Sahte write onayı ve CMD_EVENT gecikmesi.
  final Duration latency;

  static const fakeId = 'SIM-00:00:00:00:00:01';

  @override
  bool get simulated => true;

  Timer? _scanTimer;
  Timer? _telemetryTimer;
  bool _linked = false;

  int _seq = 0;
  int _cmdSeq = 0;
  int _batteryPct = 78;
  bool _charging = false;
  bool _motorsEnabled = true;

  @override
  bool get canSend => _linked;

  @override
  Future<void> doStartScan() async {
    _scanTimer?.cancel();
    _scanTimer = Timer(const Duration(milliseconds: 600), () {
      onDeviceFound(const FoundDevice(
        id: fakeId,
        name: '${RobotUuids.advertisedName} (simülasyon)',
        rssi: -48,
        isRobot: true,
      ));
      _scanTimer = Timer(const Duration(milliseconds: 900), onScanFinished);
    });
  }

  @override
  Future<void> doStopScan() async {
    _scanTimer?.cancel();
  }

  @override
  Future<void> doConnect(FoundDevice device) async {
    await Future<void>.delayed(const Duration(milliseconds: 300));
    _linked = true;
    onLinkReady();
    _tick();
    _telemetryTimer?.cancel();
    _telemetryTimer = Timer.periodic(const Duration(seconds: 1), (_) => _tick());
  }

  @override
  Future<void> doDisconnect() async {
    _linked = false;
    _telemetryTimer?.cancel();
  }

  @override
  Future<void> doWrite(List<int> bytes) async {
    await Future<void>.delayed(latency);
    final code = bytes.first;
    final cmd = RobotCommand.fromCode(code);
    Timer(latency, () {
      if (!_linked) return;
      final status = switch (cmd) {
        null => CommandStatus.invalid,
        final c when c.isMotion && !_motorsEnabled => CommandStatus.rejected,
        _ => CommandStatus.applied,
      };
      if (status == CommandStatus.applied) {
        if (cmd == RobotCommand.powerOff) _motorsEnabled = false;
        if (cmd == RobotCommand.powerOn) _motorsEnabled = true;
      }
      onCmdEventBytes(CmdEventPacket(
        cmdSeq: _cmdSeq = (_cmdSeq + 1) & 0xFF,
        cmdCode: code,
        source: CommandSource.phone,
        status: status,
        gloveLatencyMs: null,
        robotMs: _robotMs,
      ).encode());
      if (cmd == RobotCommand.restart) _simulateRestart();
    });
  }

  /// ESP32 yeniden başlıyormuş gibi: bağlantı düşer, robot açık olarak döner.
  void _simulateRestart() {
    _linked = false;
    _telemetryTimer?.cancel();
    _motorsEnabled = true;
    onLinkLost('Robot yeniden başlatılıyor…');
  }

  int get _robotMs => 1200000 + now.inMilliseconds;

  void _tick() {
    if (!_linked) return;
    final t = now.inMilliseconds / 1000;
    _seq = (_seq + 1) & 0xFF;
    _charging = (t ~/ 20).isOdd;
    if (_rng.nextInt(8) == 0) {
      _batteryPct = (_batteryPct + (_charging ? 1 : -1)).clamp(0, 100);
    }
    final tilt = 3 * sin(t / 4) + (_rng.nextDouble() - 0.5) * 0.6;
    onTelemetryBytes(TelemetryPacket(
      version: protocolVersion,
      seq: _seq,
      batteryPct: _batteryPct,
      charging: _charging,
      motorsEnabled: _motorsEnabled,
      fault: false,
      tiltCdeg: (tilt * 100).round(),
      batteryMv: 6400 + _batteryPct * 18 + _rng.nextInt(20),
      robotMs: _robotMs,
    ).encode());
  }

  /// Eldivenden komut gelmiş gibi davranır (firmware'deki `g0`…`g4`).
  void simulateGloveCommand(RobotCommand cmd, {int latencyMs = 140}) {
    onCmdEventBytes(CmdEventPacket(
      cmdSeq: _cmdSeq = (_cmdSeq + 1) & 0xFF,
      cmdCode: cmd.code,
      source: CommandSource.glove,
      status: CommandStatus.applied,
      gloveLatencyMs: latencyMs,
      robotMs: _robotMs,
    ).encode());
  }

  /// Test/simülasyon için: telemetri akışını kes (kopma senaryosu).
  void simulateSilence() => _telemetryTimer?.cancel();

  @override
  void dispose() {
    _scanTimer?.cancel();
    _telemetryTimer?.cancel();
    super.dispose();
  }
}
