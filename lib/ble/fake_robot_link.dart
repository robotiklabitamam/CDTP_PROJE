import 'dart:async';
import 'dart:math';

import '../protocol/robot_protocol.dart';
import 'robot_link.dart';

/// Robot ve ESP32 olmadan geliştirme için simülasyon (uygulama.md 4.2).
///
/// Taramada sahte bir `CDTP-ROBOT` bulur, bağlanınca 1 Hz dummy telemetri
/// üretir ve her komuta sahte `CMD_EVENT` döner. Gerçek robot gibi: bir hareket
/// komutu tek ölçülü harekettir (telefon 1 m, eldiven 0,5 m, dönüş 90°), eldiven
/// açıkken telefonun hareket komutları, eğim ≥ 20° iken AÇ reddedilir. Robot
/// kapalı başlar. Değerlerin hiçbiri gerçek ölçüm değildir.
class FakeRobotLink extends RobotLink {
  FakeRobotLink({Random? random, this.latency = const Duration(milliseconds: 60), bool poweredOn = false})
    : _rng = random ?? Random(),
      _motorsEnabled = poweredOn;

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
  /// Gerçek robot gibi her açılışta (ve yeniden başlatınca) kapalıdır.
  bool _motorsEnabled;

  // Süren ölçülü hareket: aynı komut tekrar gelirse robot reddeder.
  RobotCommand? _running;
  Duration _runningUntil = Duration.zero;

  /// Eldiven açıkmış gibi: telefondan yalnız DUR ve güç komutları kabul edilir.
  bool gloveActive = false;

  /// Verilirse telemetri eğimi buna sabitlenir (°), örn. yatık robot.
  double? forcedTiltDeg;

  /// Robotun başladığı ölçülü hareketler (en yeni sonda): metre ya da derece, işaretli.
  final List<({RobotCommand command, double amount})> motions = [];

  static const phoneStepM = 1.0;
  static const gloveStepM = 0.5;
  static const turnDeg = 90.0;
  static const powerOnMaxTiltDeg = 20.0;

  void _startMotion(RobotCommand c, double stepM) {
    _running = c;
    _runningUntil = now + Duration(milliseconds: c == RobotCommand.left || c == RobotCommand.right ? 3500 : (stepM * 5500).round());
    motions.add((
        command: c,
        amount: switch (c) {
          RobotCommand.forward => stepM,
          RobotCommand.backward => -stepM,
          RobotCommand.left => turnDeg,
          _ => -turnDeg,
        },
      ));
  }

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
        final c when c.isMotion && (!_motorsEnabled || gloveActive) => CommandStatus.rejected,
        final c when c.isMotion && c == _running && now < _runningUntil => CommandStatus.rejected,
        RobotCommand.powerOn when (forcedTiltDeg ?? 0).abs() >= powerOnMaxTiltDeg => CommandStatus.rejected,
        _ => CommandStatus.applied,
      };
      if (status == CommandStatus.applied) {
        if (cmd == RobotCommand.powerOff) _motorsEnabled = false;
        if (cmd == RobotCommand.powerOn) _motorsEnabled = true;
        if (cmd!.isMotion) {
          _startMotion(cmd, phoneStepM);
        } else {
          _running = null;
        }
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

  /// ESP32 yeniden başlıyormuş gibi: bağlantı düşer, robot kapalı olarak döner.
  void _simulateRestart() {
    _linked = false;
    _telemetryTimer?.cancel();
    _motorsEnabled = false;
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
    final tilt = forcedTiltDeg ?? 3 * sin(t / 4) + (_rng.nextDouble() - 0.5) * 0.6;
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
    if (cmd.isMotion) _startMotion(cmd, gloveStepM);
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
