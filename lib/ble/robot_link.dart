import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';

import '../protocol/robot_protocol.dart';

/// Üst çubukta gösterilen bağlantı durumu (uygulama.md 3.4 ve 4.1).
enum LinkStatus {
  /// Hiç bağlanılmadı ya da kullanıcı bağlantıyı kesti.
  idle,

  /// Cihaz taranıyor ya da bağlantı kuruluyor.
  searching,
  connected,

  /// Bağlantı koptu (2 s telemetri gelmedi ya da BLE bağlantısı düştü);
  /// otomatik yeniden bağlanılıyor.
  disconnected,
}

/// Taramada bulunan bir cihaz.
@immutable
class FoundDevice {
  const FoundDevice({
    required this.id,
    required this.name,
    required this.rssi,
    required this.isRobot,
  });

  /// Platform kimliği (Android'de MAC, iOS'ta UUID).
  final String id;
  final String name;
  final int rssi;

  /// CDTP servis UUID'sini ya da adını advertise ediyor mu.
  final bool isRobot;
}

/// Gönderilen ya da robotun bildirdiği bir komut.
@immutable
class CommandLogEntry {
  const CommandLogEntry({
    required this.at,
    required this.command,
    required this.cmdCode,
    required this.source,
    this.status,
    this.writeLatency,
    this.gloveLatencyMs,
    this.error,
    this.ignored = false,
  });

  /// Telefonun monotonik saatine göre an.
  final Duration at;
  final RobotCommand? command;
  final int cmdCode;
  final CommandSource source;

  /// Robotun `CMD_EVENT` ile bildirdiği durum; henüz olay gelmediyse null.
  final CommandStatus? status;

  /// Telefon komut üretim süresi: dokunma → write onayı (4.4).
  final Duration? writeLatency;
  final int? gloveLatencyMs;
  final String? error;

  /// Süren hareket nedeniyle hiç gönderilmedi (peş peşe dokunma); günlüğe girmez.
  final bool ignored;

  String get label => command?.label ?? '0x${cmdCode.toRadixString(16).padLeft(2, '0')}';

  CommandLogEntry copyWith({CommandStatus? status, int? gloveLatencyMs}) => CommandLogEntry(
    at: at,
    command: command,
    cmdCode: cmdCode,
    source: source,
    status: status ?? this.status,
    writeLatency: writeLatency,
    gloveLatencyMs: gloveLatencyMs ?? this.gloveLatencyMs,
    error: error,
  );
}

/// Robotla haberleşme arayüzü. UI yalnızca bunu görür (uygulama.md 4.2).
///
/// Ortak kısımlar burada: telemetri durumu, 2 s watchdog, komut günlüğü.
/// Taşıma katmanı alt sınıflarda: [BleRobotLink] (gerçek) ve
/// [FakeRobotLink] (simülasyon).
abstract class RobotLink extends ChangeNotifier {
  RobotLink() {
    _watchdog = Timer.periodic(const Duration(milliseconds: 250), (_) => _checkWatchdog());
  }

  /// [ŞARTNAME] 2 s boyunca telemetri gelmezse bağlantı kopuk sayılır.
  static const linkTimeout = Duration(seconds: 2);
  static const maxLogEntries = 30;

  final Stopwatch _clock = clock.stopwatch()..start();
  Timer? _watchdog;
  bool _disposed = false;

  /// Monotonik saat (uygulama.md 4.4).
  Duration get now => _clock.elapsed;

  bool get simulated;

  LinkStatus _status = LinkStatus.idle;
  LinkStatus get status => _status;
  LinkStatus get link => _status;

  bool get isConnected => _status == LinkStatus.connected;

  /// Komut gönderilebilir mi (GATT bağlı ve karakteristik bulundu).
  bool get canSend;

  String? _error;

  /// Kullanıcıya gösterilecek son hata/bilgi mesajı.
  String? get error => _error;

  // --- Tarama ---
  bool _scanning = false;
  bool get scanning => _scanning;
  final Map<String, FoundDevice> _found = {};

  /// Robotlar önce, sonra sinyal gücüne göre.
  List<FoundDevice> get foundDevices => _found.values.toList()
    ..sort((a, b) {
      if (a.isRobot != b.isRobot) return a.isRobot ? -1 : 1;
      return b.rssi.compareTo(a.rssi);
    });

  FoundDevice? _device;

  /// Bağlanılan ya da bağlanılmaya çalışılan cihaz.
  FoundDevice? get device => _device;

  // --- Telemetri ---
  TelemetryPacket? _telemetry;
  TelemetryPacket? get telemetry => _telemetry;
  Duration? _lastPacketAt;
  int lostPackets = 0;

  int get seq => _telemetry?.seq ?? 0;
  int get batteryPct => _telemetry?.batteryPct ?? 0;
  bool get charging => _telemetry?.charging ?? false;
  double get tiltDeg => _telemetry?.tiltDeg ?? 0;
  int get batteryMv => _telemetry?.batteryMv ?? 0;
  int get robotMs => _telemetry?.robotMs ?? 0;
  bool get fault => _telemetry?.fault ?? false;
  bool get motorsEnabled => _telemetry?.motorsEnabled ?? false;

  /// Son telemetri 2 s'den eskiyse true (uygulama.md 4.1, veri tazeliği).
  bool get isStale => _lastPacketAt == null || now - _lastPacketAt! > linkTimeout;

  /// Kopma kayıtları (başlangıç, süre). Süre null ise kopukluk sürüyor.
  final List<({Duration start, Duration? length})> outages = [];

  // --- Komutlar ---
  final List<CommandLogEntry> _log = [];

  /// En yeni başta.
  List<CommandLogEntry> get commandLog => List.unmodifiable(_log);

  final _telemetryEvents = StreamController<({Duration at, TelemetryPacket packet})>.broadcast(sync: true);
  final _cmdEvents = StreamController<({Duration at, CmdEventPacket event})>.broadcast(sync: true);

  /// Gelen her telemetri paketi, varış anıyla (test kaydı bunu dinler).
  Stream<({Duration at, TelemetryPacket packet})> get telemetryEvents => _telemetryEvents.stream;

  /// Robotun bildirdiği her `CMD_EVENT`, telefona ulaştığı anla (4.4).
  Stream<({Duration at, CmdEventPacket event})> get cmdEvents => _cmdEvents.stream;

  /// Test kipinde yalnızca DUR ve KAPAT gönderilebilir (uygulama.md 4.3).
  bool _testMode = false;
  bool get testMode => _testMode;
  set testMode(bool v) {
    if (_testMode == v) return;
    _testMode = v;
    notifyListeners();
  }

  // --- Tek komut = tek hareket ---
  RobotCommand? _motion;
  Duration _motionUntil = Duration.zero;

  /// Telefondan gönderilmiş ve robotun hâlâ yaptığı varsayılan hareket.
  /// Bitmeden ikinci hareket komutu gönderilmez; DUR ve KAPAT her zaman gider.
  RobotCommand? get activeMotion => _motion != null && now < _motionUntil ? _motion : null;

  /// Test kipinde telefondan komut gönderildi mi (rapora yazılır).
  bool manualCommandUsed = false;

  // ---------------------------------------------------------------------------
  // Alt sınıfların uyguladığı taşıma işlemleri

  @protected
  Future<void> doStartScan();
  @protected
  Future<void> doStopScan();
  @protected
  Future<void> doConnect(FoundDevice device);
  @protected
  Future<void> doDisconnect();

  /// Komut baytını yazar; write onayı gelince tamamlanır.
  @protected
  Future<void> doWrite(List<int> bytes);

  // ---------------------------------------------------------------------------
  // UI'nin çağırdığı işlemler

  Future<void> startScan() async {
    if (_scanning) return;
    _found.clear();
    _error = null;
    _scanning = true;
    if (_status == LinkStatus.idle) _setStatus(LinkStatus.searching);
    notifyListeners();
    try {
      await doStartScan();
    } catch (e) {
      _error = describeError(e);
      _scanning = false;
      if (_status == LinkStatus.searching && _device == null) _setStatus(LinkStatus.idle);
      notifyListeners();
    }
  }

  Future<void> stopScan() async {
    if (!_scanning) return;
    try {
      await doStopScan();
    } catch (_) {}
    onScanFinished();
  }

  Future<void> connect(FoundDevice device) async {
    await stopScan();
    if (_device?.id == device.id && _status == LinkStatus.connected) return;
    if (_device != null) await disconnect();
    _device = device;
    _userDisconnected = false;
    _error = null;
    _setStatus(LinkStatus.searching);
    await _tryConnect();
  }

  Future<void> disconnect() async {
    _userDisconnected = true;
    _reconnectTimer?.cancel();
    _linkReadyAt = null;
    _closeOutage();
    try {
      await doDisconnect();
    } catch (_) {}
    _device = null;
    _motion = null;
    _telemetry = null;
    _lastPacketAt = null;
    _setStatus(LinkStatus.idle);
  }

  /// Komut gönderir ve günlüğe yazar. Gönderilemezse hata mesajlı kayıt döner.
  ///
  /// Robot tek hareket komutuyla ölçülü hareketin tamamını yapar. Hareket
  /// sürerken gelen ikinci bir hareket komutu (basılı tutma, peş peşe dokunma)
  /// gönderilmez ve [CommandLogEntry.ignored] döner.
  Future<CommandLogEntry> send(RobotCommand cmd) => _send(cmd, auto: false);

  /// Komutu gönderir ve robotun cevabını (`CMD_EVENT` durumu) bekler.
  /// [timeout] içinde cevap gelmezse durum null döner.
  Future<(CommandLogEntry, CommandStatus?)> sendAndConfirm(
    RobotCommand cmd, {
    Duration timeout = const Duration(seconds: 2),
  }) async {
    final done = Completer<CommandStatus?>();
    final sub = cmdEvents.listen((e) {
      if (!done.isCompleted && e.event.source == CommandSource.phone && e.event.cmdCode == cmd.code) {
        done.complete(e.event.status);
      }
    });
    try {
      final entry = await send(cmd);
      if (entry.ignored || entry.error != null) return (entry, null);
      return (entry, await done.future.timeout(timeout, onTimeout: () => null));
    } finally {
      unawaited(sub.cancel());
    }
  }

  /// Test motorunun otomatik sürüşü (Ö1.2/Ö1.3) için: test kipinde de
  /// gönderilir ve elle komut sayılmaz.
  Future<CommandLogEntry> sendAuto(RobotCommand cmd) => _send(cmd, auto: true);

  Future<CommandLogEntry> _send(RobotCommand cmd, {required bool auto}) async {
    final start = now;
    String? err;
    Duration? latency;
    if (cmd.isMotion && !auto && activeMotion != null) {
      return CommandLogEntry(
        at: start,
        command: cmd,
        cmdCode: cmd.code,
        source: CommandSource.phone,
        error: '${_motion!.label} hareketi sürüyor',
        ignored: true,
      );
    }
    if (_testMode && !auto && !allowedInTest(cmd)) {
      err = 'Test sırasında yalnızca DUR ve KAPAT gönderilebilir';
    } else if (!canSend) {
      err = 'Robota bağlı değil';
    } else {
      // Kilit yazmadan önce konur: yazma onayı beklenirken gelen ikinci dokunuş da gitmez.
      if (cmd.isMotion) {
        _motion = cmd;
        _motionUntil = start + cmd.motionTime;
        notifyListeners();
      }
      try {
        await doWrite(cmd.encode());
        latency = now - start;
        if (!cmd.isMotion) _motion = null; // DUR, KAPAT, yeniden başlatma hareketi keser
        if (_testMode && !auto) manualCommandUsed = true;
      } catch (e) {
        err = describeError(e);
        if (cmd.isMotion) _motion = null;
      }
    }
    final entry = CommandLogEntry(
      at: start,
      command: cmd,
      cmdCode: cmd.code,
      source: CommandSource.phone,
      writeLatency: latency,
      error: err,
    );
    _addLog(entry);
    if (err != null) _error = err;
    notifyListeners();
    return entry;
  }

  /// Güvenlik komutları test sırasında da gönderilebilir.
  static bool allowedInTest(RobotCommand cmd) => cmd == RobotCommand.stop || cmd == RobotCommand.powerOff;

  // ---------------------------------------------------------------------------
  // Alt sınıfların bildirdiği olaylar

  @protected
  void onDeviceFound(FoundDevice d) {
    if (_disposed) return;
    _found[d.id] = d;
    notifyListeners();
  }

  @protected
  void onScanFinished() {
    if (_disposed || !_scanning) return;
    _scanning = false;
    if (_status == LinkStatus.searching && _device == null) _setStatus(LinkStatus.idle);
    if (_found.isEmpty && _error == null) {
      _error = 'Robot bulunamadı. ESP32 açık ve yakında mı?';
    }
    notifyListeners();
  }

  /// GATT bağlantısı kuruldu, servisler bulundu, bildirimler açıldı.
  @protected
  void onLinkReady() {
    if (_disposed) return;
    _error = null;
    _linkReadyAt = now;
    // Telemetri gelene kadar "aranıyor"; ilk paketle "bağlı" olur.
    notifyListeners();
  }

  /// Taşıma katmanı bağlantının düştüğünü bildirir.
  @protected
  void onLinkLost([String? reason]) {
    if (_disposed || _userDisconnected || _device == null) return;
    if (reason != null) _error = reason;
    _markDisconnected();
    _scheduleReconnect();
  }

  @protected
  void onTelemetryBytes(List<int> bytes) {
    if (_disposed) return;
    final TelemetryPacket p;
    try {
      p = TelemetryPacket.parse(bytes);
    } on FormatException catch (e) {
      _error = e.message;
      notifyListeners();
      return;
    }
    final prev = _telemetry;
    if (prev != null) lostPackets += lostPacketsBetween(prev.seq, p.seq);
    _telemetry = p;
    _lastPacketAt = now;
    _telemetryEvents.add((at: now, packet: p));
    if (_status != LinkStatus.connected) {
      _closeOutage();
      _setStatus(LinkStatus.connected);
    }
    notifyListeners();
  }

  @protected
  void onCmdEventBytes(List<int> bytes) {
    if (_disposed) return;
    final CmdEventPacket ev;
    try {
      ev = CmdEventPacket.parse(bytes);
    } on FormatException catch (e) {
      _error = e.message;
      notifyListeners();
      return;
    }
    // Robot hareketi yapmıyorsa (reddetti) ya da eldiven devraldıysa kilit kalkar.
    if (ev.source == CommandSource.glove ||
        (ev.cmdCode == _motion?.code && ev.status != CommandStatus.applied)) {
      _motion = null;
    }
    _cmdEvents.add((at: now, event: ev));
    // Telefondan gönderilen ve henüz olayı gelmemiş en yeni aynı komutu eşle.
    if (ev.source == CommandSource.phone) {
      final i = _log.indexWhere(
        (e) => e.source == CommandSource.phone && e.status == null && e.error == null && e.cmdCode == ev.cmdCode,
      );
      if (i >= 0) {
        _log[i] = _log[i].copyWith(status: ev.status);
        notifyListeners();
        return;
      }
    }
    _addLog(CommandLogEntry(
      at: now,
      command: ev.command,
      cmdCode: ev.cmdCode,
      source: ev.source,
      status: ev.status,
      gloveLatencyMs: ev.gloveLatencyMs,
    ));
    notifyListeners();
  }

  @protected
  String describeError(Object e) => e.toString();

  // ---------------------------------------------------------------------------
  // İç mantık

  bool _userDisconnected = true;
  Timer? _reconnectTimer;
  Duration? _linkReadyAt;
  bool _connecting = false;

  Future<void> _tryConnect() async {
    final d = _device;
    if (d == null || _connecting || _disposed) return;
    _connecting = true;
    try {
      await doConnect(d);
    } catch (e) {
      if (_device?.id == d.id && !_userDisconnected) {
        _error = 'Bağlanılamadı: ${describeError(e)}';
        if (_status == LinkStatus.connected || outages.isNotEmpty) {
          _markDisconnected();
        }
        notifyListeners();
        _scheduleReconnect();
      }
    } finally {
      _connecting = false;
    }
  }

  void _scheduleReconnect() {
    if (_disposed || _userDisconnected) return;
    _reconnectTimer?.cancel();
    _linkReadyAt = null;
    _reconnectTimer = Timer(const Duration(seconds: 1), () async {
      try {
        await doDisconnect();
      } catch (_) {}
      await _tryConnect();
    });
  }

  void _checkWatchdog() {
    if (_status == LinkStatus.connected && isStale) {
      _error = 'Telemetri ${linkTimeout.inSeconds} s gelmedi, yeniden bağlanılıyor';
      _markDisconnected();
      _scheduleReconnect();
    } else if (_status != LinkStatus.connected &&
        !_userDisconnected &&
        _linkReadyAt != null &&
        now - _linkReadyAt! > linkTimeout &&
        (_lastPacketAt == null || _lastPacketAt! < _linkReadyAt!)) {
      _linkReadyAt = null;
      _error = 'Bağlandı ama telemetri gelmiyor, yeniden deneniyor';
      _markDisconnected();
      _scheduleReconnect();
    } else if (_status != LinkStatus.idle) {
      // "veri yok" göstergesi için periyodik yenile.
      notifyListeners();
    }
  }

  void _markDisconnected() {
    _motion = null; // bağlantı kopunca robot telefonun hareketini kendisi iptal eder (3.4)
    if (_status != LinkStatus.disconnected) {
      outages.add((start: now, length: null));
    }
    _setStatus(LinkStatus.disconnected);
  }

  void _closeOutage() {
    if (outages.isNotEmpty && outages.last.length == null) {
      final o = outages.removeLast();
      outages.add((start: o.start, length: now - o.start));
    }
  }

  void _addLog(CommandLogEntry e) {
    _log.insert(0, e);
    if (_log.length > maxLogEntries) _log.removeLast();
  }

  void _setStatus(LinkStatus s) {
    if (_status == s) return;
    _status = s;
    notifyListeners();
  }

  @override
  void notifyListeners() {
    if (!_disposed) super.notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _userDisconnected = true;
    _watchdog?.cancel();
    _reconnectTimer?.cancel();
    _clock.stop();
    _telemetryEvents.close();
    _cmdEvents.close();
    super.dispose();
  }
}
