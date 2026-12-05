import 'dart:async';

import 'package:flutter_blue_plus/flutter_blue_plus.dart';

import '../protocol/robot_protocol.dart';
import 'robot_link.dart';

/// Gerçek BLE bağlantısı (flutter_blue_plus). Telefon central, ESP32
/// peripheral'dır (uygulama.md 2 ve 3).
class BleRobotLink extends RobotLink {
  BleRobotLink() {
    FlutterBluePlus.setLogLevel(LogLevel.warning, color: false);
  }

  static final Guid _service = Guid(RobotUuids.service);
  static final Guid _telemetryUuid = Guid(RobotUuids.telemetry);
  static final Guid _commandUuid = Guid(RobotUuids.command);
  static final Guid _cmdEventUuid = Guid(RobotUuids.cmdEvent);

  static const scanDuration = Duration(seconds: 8);

  @override
  bool get simulated => false;

  StreamSubscription<List<ScanResult>>? _scanSub;
  StreamSubscription<bool>? _scanningSub;
  final List<StreamSubscription<Object?>> _linkSubs = [];

  BluetoothDevice? _bleDevice;
  BluetoothCharacteristic? _commandChar;

  @override
  bool get canSend => _commandChar != null && (_bleDevice?.isConnected ?? false);

  @override
  Future<void> doStartScan() async {
    if (!await FlutterBluePlus.isSupported) {
      throw StateError('Bu cihazda Bluetooth LE desteklenmiyor');
    }
    await _ensureAdapterOn();

    await _scanSub?.cancel();
    _scanSub = FlutterBluePlus.onScanResults.listen((results) {
      for (final r in results) {
        final adv = r.advertisementData;
        final name = adv.advName.isNotEmpty ? adv.advName : r.device.platformName;
        final isRobot = adv.serviceUuids.contains(_service) || name.toUpperCase().startsWith('CDTP');
        // İsimsiz ve robot olmayan cihazlar listeyi kalabalıklaştırır.
        if (!isRobot && name.isEmpty) continue;
        onDeviceFound(FoundDevice(
          id: r.device.remoteId.str,
          name: name.isEmpty ? '(adsız)' : name,
          rssi: r.rssi,
          isRobot: isRobot,
        ));
      }
    });

    await _scanningSub?.cancel();
    _scanningSub = FlutterBluePlus.isScanning.skip(1).listen((on) {
      if (!on) onScanFinished();
    });

    // Filtresiz tarama: ESP32 128 bit servis UUID'sini scan response'a
    // koymuş olabilir; ada göre de eşleştirebilmek için hepsini dinliyoruz.
    await FlutterBluePlus.startScan(timeout: scanDuration, androidUsesFineLocation: false);
  }

  Future<void> _ensureAdapterOn() async {
    // iOS'ta ilk okuma "unknown" olabilir; gerçek durum kısa sürede gelir.
    final state = await FlutterBluePlus.adapterState
        .where((s) => s != BluetoothAdapterState.unknown)
        .first
        .timeout(const Duration(seconds: 3), onTimeout: () => FlutterBluePlus.adapterStateNow);
    switch (state) {
      case BluetoothAdapterState.on:
        return;
      case BluetoothAdapterState.unauthorized:
        throw StateError('Bluetooth izni verilmedi. Ayarlar → CDTP Robot → Bluetooth');
      case BluetoothAdapterState.off:
      case BluetoothAdapterState.turningOff:
        throw StateError('Bluetooth kapalı. Lütfen açın');
      default:
        throw StateError('Bluetooth hazır değil (${state.name})');
    }
  }

  @override
  Future<void> doStopScan() => FlutterBluePlus.stopScan();

  @override
  Future<void> doConnect(FoundDevice device) async {
    await _ensureAdapterOn();
    await _clearLink();
    final d = BluetoothDevice.fromId(device.id);
    _bleDevice = d;

    _linkSubs.add(d.connectionState.skip(1).listen((s) {
      if (s == BluetoothConnectionState.disconnected) {
        _commandChar = null;
        onLinkLost('BLE bağlantısı koptu');
      }
    }));

    // Eğitim amaçlı kullanım: FlutterBluePlus lisansı 2. bölüm (nonprofit).
    // MTU büyütmeye gerek yok: tüm paketler 20 bayta sığar (3. bölüm).
    await d.connect(license: License.nonprofit, timeout: const Duration(seconds: 10), mtu: null);

    final services = await d.discoverServices();
    final svc = services.where((s) => s.uuid == _service).firstOrNull;
    if (svc == null) {
      await d.disconnect();
      throw StateError('CDTP servisi bulunamadı (yanlış cihaz ya da eski firmware)');
    }
    BluetoothCharacteristic? find(Guid id) =>
        svc.characteristics.where((c) => c.uuid == id).firstOrNull;

    final tel = find(_telemetryUuid);
    final cmd = find(_commandUuid);
    final evt = find(_cmdEventUuid);
    if (tel == null || cmd == null) {
      await d.disconnect();
      throw StateError('TELEMETRY/COMMAND karakteristiği eksik');
    }

    _linkSubs.add(tel.onValueReceived.listen(onTelemetryBytes));
    d.cancelWhenDisconnected(_linkSubs.last);
    await tel.setNotifyValue(true);
    if (evt != null) {
      _linkSubs.add(evt.onValueReceived.listen(onCmdEventBytes));
      d.cancelWhenDisconnected(_linkSubs.last);
      await evt.setNotifyValue(true);
    }
    _commandChar = cmd;
    onLinkReady();

    // İlk değeri hemen oku, 1 s beklemeyelim.
    try {
      onTelemetryBytes(await tel.read());
    } catch (_) {}
  }

  @override
  Future<void> doDisconnect() async {
    final d = _bleDevice;
    await _clearLink();
    if (d != null) await d.disconnect();
  }

  @override
  Future<void> doWrite(List<int> bytes) async {
    final c = _commandChar;
    if (c == null) throw StateError('Robota bağlı değil');
    await c.write(bytes, withoutResponse: false, timeout: 3);
  }

  Future<void> _clearLink() async {
    _commandChar = null;
    for (final s in _linkSubs) {
      await s.cancel();
    }
    _linkSubs.clear();
  }

  @override
  String describeError(Object e) {
    if (e is FlutterBluePlusException) {
      return e.description ?? '${e.function}: hata ${e.code}';
    }
    if (e is StateError) return e.message;
    if (e is TimeoutException) return 'Zaman aşımı';
    return e.toString();
  }

  @override
  void dispose() {
    _scanSub?.cancel();
    _scanningSub?.cancel();
    final d = _bleDevice;
    _clearLink();
    d?.disconnect();
    super.dispose();
  }
}
