import 'dart:io' show Directory, Platform;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../audio/voice_announcer.dart';
import '../ble/ble_robot_link.dart';
import '../ble/fake_robot_link.dart';
import '../ble/robot_link.dart';
import '../records/record_store.dart';
import '../test_engine/test_runner.dart';
import '../test_engine/test_trace.dart';
import '../vision/camera_session.dart';
import '../vision/charge_monitor.dart';
import '../vision/vision_pipeline.dart';
import 'pages/control_page.dart';
import 'pages/debug_page.dart';
import 'pages/records_page.dart';
import 'pages/test_page.dart';
import 'theme.dart';
import 'widgets/status_bar.dart';
import 'widgets/ytu_logo.dart';

class HomeShell extends StatefulWidget {
  const HomeShell({super.key});

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> with WidgetsBindingObserver {
  static const _testTab = 1;
  static const _debugTab = 3;

  static const _tabs = [
    (title: 'Kontrol', icon: Icons.gamepad_outlined, selected: Icons.gamepad_rounded),
    (title: 'Test', icon: Icons.fact_check_outlined, selected: Icons.fact_check_rounded),
    (title: 'Kayıtlar', icon: Icons.video_library_outlined, selected: Icons.video_library_rounded),
    (title: 'Debug', icon: Icons.bug_report_outlined, selected: Icons.bug_report_rounded),
  ];

  static const _simPrefKey = 'simulation_mode';

  /// Gerçek BLE yalnızca telefonda; masaüstü/test ortamında simülasyon.
  static final bool _bleAvailable = !kIsWeb && (Platform.isIOS || Platform.isAndroid);

  late RobotLink _link = _bleAvailable ? BleRobotLink() : FakeRobotLink();
  int _index = 0;

  /// Robotun yaptığı hareketi sesli söyler (hangi sekme açık olursa olsun).
  final VoiceAnnouncer _voice = VoiceAnnouncer();

  /// İstasyon ışığından şarj algılama ve demo pil yüzdesi.
  late final ChargeMonitor _charge = ChargeMonitor(
    onChargingChanged: (on) => _voice.announce(on ? 'Şarj oluyor' : 'Şarj bitti'),
  );

  /// Görüntü hattı ve kamera Debug ve Test sekmelerinde ortak.
  final VisionPipeline _vision = VisionPipeline();
  late final CameraSession _camera = CameraSession(_vision);
  late final TestRunner _runner = TestRunner(
    store: () async => RecordStore(Directory('${(await getApplicationDocumentsDirectory()).path}/records')),
  );

  bool _cameraOn = false;
  bool _foreground = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _vision.loadCalibration();
    _vision.onImage = _charge.onCameraImage;
    _voice
      ..attach(_link)
      ..load();
    _runner.addListener(_syncCamera);
    if (_bleAvailable) _restoreSimulation();
  }

  /// Kamera Test/Debug sekmesi görünürken ya da test sürerken açık tutulur.
  void _syncCamera() {
    final want = _foreground && (_index == _testTab || _index == _debugTab || _runner.running);
    if (want == _cameraOn) return;
    _cameraOn = want;
    if (want) {
      _vision.start();
      _camera.open();
    } else {
      _vision.stop();
      _camera.close();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused || state == AppLifecycleState.hidden) {
      _foreground = false;
      // Arka planda kamera kapanır; süren test KALDI olarak kaydedilir.
      if (_runner.phase == RunPhase.running) {
        _runner.finish(EndReason.aborted);
      } else {
        _syncCamera();
      }
    } else if (state == AppLifecycleState.resumed) {
      _foreground = true;
      _syncCamera();
    }
  }

  void _selectTab(int i) {
    if (i == _debugTab && _runner.running) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Test sürerken Debug sekmesi kullanılamaz.')),
      );
      return;
    }
    setState(() => _index = i);
    _syncCamera();
  }

  Future<void> _restoreSimulation() async {
    final prefs = await SharedPreferences.getInstance();
    if ((prefs.getBool(_simPrefKey) ?? false) && mounted) _setSimulation(true, persist: false);
  }

  void _setSimulation(bool on, {bool persist = true}) {
    if (on == _link.simulated) return;
    if (_runner.running) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Test sürerken simülasyon modu değiştirilemez.')),
      );
      return;
    }
    final old = _link;
    setState(() => _link = on ? FakeRobotLink() : BleRobotLink());
    _voice.attach(_link);
    old.disconnect().whenComplete(old.dispose);
    if (persist) SharedPreferences.getInstance().then((p) => p.setBool(_simPrefKey, on));
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _runner.removeListener(_syncCamera);
    _runner.dispose();
    _camera.dispose();
    _vision.dispose();
    _charge.dispose();
    _voice.dispose();
    _link.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        toolbarHeight: 64,
        titleSpacing: 16,
        title: Row(
          children: [
            const YtuLogo(size: 42),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    _tabs[_index].title,
                    style: const TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w700,
                      color: Colors.white,
                    ),
                  ),
                  const Text(
                    'ÇDTP · Hasta Destek Robotu',
                    style: TextStyle(fontSize: 12, color: YtuColors.gold, fontWeight: FontWeight.w600),
                  ),
                ],
              ),
            ),
          ],
        ),
        bottom: StatusBar(telemetry: _link, charge: _charge),
      ),
      body: IndexedStack(
        index: _index,
        children: [
          ControlPage(
            link: _link,
            voice: _voice,
            simulationAvailable: _bleAvailable,
            onSimulationChanged: _setSimulation,
          ),
          TestPage(runner: _runner, camera: _camera, link: _link, charge: _charge),
          RecordsPage(runner: _runner),
          DebugPage(camera: _camera, telemetry: _link),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _index,
        onDestinationSelected: _selectTab,
        destinations: [
          for (final tab in _tabs)
            NavigationDestination(
              icon: Icon(tab.icon),
              selectedIcon: Icon(tab.selected),
              label: tab.title,
            ),
        ],
      ),
    );
  }
}
