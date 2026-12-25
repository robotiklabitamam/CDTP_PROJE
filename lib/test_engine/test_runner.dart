import 'dart:async';
import 'dart:io';

import 'dart:math';

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../ble/robot_link.dart';
import '../protocol/robot_protocol.dart';
import '../records/record_store.dart';
import '../vision/aruco_detector.dart';
import '../vision/camera_session.dart';
import '../vision/charge_light.dart';
import '../vision/charge_monitor.dart';
import '../vision/marker_pose.dart';
import '../vision/motion_analyzer.dart';
import '../vision/robot_tracker.dart';
import '../vision/vision_config.dart';
import 'evaluators.dart';
import 'test_trace.dart';
import 'thresholds.dart';

const appVersion = '1.5.0+6';

enum _Drive { off, waiting, sending, driving, stopped }

enum RunPhase {
  idle,

  /// Video kaydı başlatılıyor.
  starting,
  running,

  /// Değerlendirme ve kayıt yazılıyor.
  saving,

  /// Sonuç ekranı.
  done,
}

/// Test sayfası akışı (uygulama.md 5. bölüm): Testi Başlat → ölçüm toplama →
/// otomatik ya da elle bitiş → değerlendirme → değiştirilemez kayıt.
///
/// Alt testler oturumlar hâlinde yürütülür: bir oturum bir ölçütün (Ö1, Ö2)
/// dört alt testidir ve değerlendirme formundaki bir satıra (__/20) karşılık
/// gelir. Oturumdaki her alt test bir kez koşulur; sonucu kayıttan okunur.
///
/// Kamera, BLE ve kayıt katmanlarını birbirine bağlar; değerlendirme saf Dart
/// [evaluate] fonksiyonundadır.
class TestRunner extends ChangeNotifier {
  TestRunner({required Future<RecordStore> Function() store}) : _storeFactory = store {
    _loadSessions();
    reloadRecords();
  }

  final Future<RecordStore> Function() _storeFactory;
  Future<RecordStore>? _store;
  Future<RecordStore> get store => _store ??= _storeFactory();

  RunPhase _phase = RunPhase.idle;
  RunPhase get phase => _phase;
  bool get running => _phase == RunPhase.starting || _phase == RunPhase.running || _phase == RunPhase.saving;

  TestTrace? _trace;
  TestTrace? get trace => _trace;

  final Stopwatch _sw = clock.stopwatch();
  Duration? _duration;

  /// Test süresi: çalışırken canlı, bittikten sonra ölçülen değer.
  Duration get elapsed => _duration ?? _sw.elapsed;

  Evaluation? _result;
  Evaluation? get result => _result;

  EndReason? _endReason;
  EndReason? get endReason => _endReason;

  RecordSummary? _record;

  /// Yazılan kayıt (yazılamadıysa null, bkz. [error]).
  RecordSummary? get record => _record;

  String? _error;
  String? get error => _error;

  String? _videoError;
  String? get videoError => _videoError;

  /// Kayıtlar sayfası yenilensin diye her yeni kayıtta artar.
  int recordsVersion = 0;

  // --------------------------------------------------------------- Kayıtlar

  List<RecordSummary> _records = const [];

  /// Bütün kayıtlar, en yeni başta.
  List<RecordSummary> get records => _records;

  String? _recordsError;
  String? get recordsError => _recordsError;

  Future<void> reloadRecords() async {
    try {
      final s = await store;
      _records = await s.list();
      _recordsError = null;
    } catch (e) {
      _recordsError = 'Kayıtlar okunamadı: $e';
    }
    recordsVersion++;
    notifyListeners();
  }

  /// Oturumdaki alt testin kaydı (aynı alt test birden fazla koşulduysa ilki).
  RecordSummary? resultOf(String sessionId, SubTest t) {
    RecordSummary? found;
    for (final r in _records) {
      if (r.sessionId == sessionId && r.subtestId == t.id) found = r; // liste en yeni başta
    }
    return found;
  }

  // ---------------------------------------------------------------- Oturumlar

  static const _sessionPrefix = 'test.session.';
  final Map<TestGroup, String> _sessions = {};
  static final _rng = Random();

  /// Ölçütün açık oturumu.
  String sessionId(TestGroup g) => _sessions[g] ??= _newSessionId(g);

  /// Ölçüt için yeni oturum açar (önceki oturumun kayıtları olduğu gibi kalır).
  void newSession(TestGroup g) {
    if (running) return;
    _sessions[g] = _newSessionId(g);
    _saveSession(g);
    notifyListeners();
  }

  /// Oturumdaki koşulmamış ilk alt test.
  SubTest? nextSubtest(TestGroup g) {
    final id = sessionId(g);
    for (final t in g.subtests) {
      if (resultOf(id, t) == null) return t;
    }
    return null;
  }

  String _newSessionId(TestGroup g) {
    final n = DateTime.now();
    String two(int v) => v.toString().padLeft(2, '0');
    final suffix = _rng.nextInt(0x10000).toRadixString(16).padLeft(4, '0');
    return '${g.id}-${n.year}${two(n.month)}${two(n.day)}-${two(n.hour)}${two(n.minute)}-$suffix';
  }

  Future<void> _loadSessions() async {
    try {
      final p = await SharedPreferences.getInstance();
      for (final g in TestGroup.values) {
        final v = p.getString('$_sessionPrefix${g.id}');
        if (v != null && !_sessions.containsKey(g)) _sessions[g] = v;
      }
      notifyListeners();
    } catch (_) {}
  }

  Future<void> _saveSession(TestGroup g) async {
    try {
      final p = await SharedPreferences.getInstance();
      await p.setString('$_sessionPrefix${g.id}', _sessions[g]!);
    } catch (_) {}
  }

  RobotLink? _link;
  CameraSession? _camera;
  Duration _linkT0 = Duration.zero;
  Duration _visionT0 = Duration.zero;
  DateTime? _startedAt;
  Duration _pressToStart = Duration.zero;
  final List<StreamSubscription<Object?>> _subs = [];
  final List<Map<String, Object?>> _decisions = [];
  Duration? _lastDecisionAt;
  VoidCallback? _visionListener;

  /// Pozların ham köşeleri (trace.poses ile aynı sırada). Zemin düzlemi robot
  /// yol aldıkça iyileşir; her yenilenmede bütün pozlar aynı düzlemde yeniden
  /// hesaplanır, böylece başlangıç ve bitiş aynı ölçekle karşılaştırılır.
  final List<(DetectedMarker, CameraIntrinsics)?> _raw = [];
  int _planeVersion = 0;
  Timer? _ticker;

  // ------------------------------------------------ Otomatik sürüş (Ö1.2/1.3)

  _Drive _drive = _Drive.off;
  Duration _driveStopAt = Duration.zero;
  Duration? _driveCmdAt;
  final List<Map<String, Object?>> _driveLog = [];

  /// Ö1.1 → Ö1.2 → Ö1.3 arka arkaya kendiliğinden koşulsun mu (Test sayfası kullanır).
  bool autoSequence = true;

  /// Otomatik sürüşün kullanıcıya gösterilecek durumu.
  String? get autoDriveStatus => switch (_drive) {
        _Drive.off => null,
        _Drive.waiting => 'Başlangıç konumu ölçülüyor…',
        _Drive.sending => 'Komut gönderiliyor…',
        _Drive.driving => 'Tek komut gönderildi · robot kendisi duracak, sonra 3 s beklenir',
        _Drive.stopped => 'Güvenlik için DUR gönderildi',
      };

  String? _sessionId;

  Future<void> start({
    required SubTest task,
    required RobotLink link,
    required CameraSession camera,
    ChargeMonitor? charge,
  }) async {
    if (running) return;
    final session = sessionId(task.group);
    if (resultOf(session, task) != null) return; // oturumda bir kez koşulur
    _sessionId = session;
    _saveSession(task.group);
    _phase = RunPhase.starting;
    _result = null;
    _endReason = null;
    _record = null;
    _error = null;
    _duration = null;
    _decisions.clear();
    _lastDecisionAt = null;
    _sw
      ..stop()
      ..reset();
    notifyListeners();

    final press = Stopwatch()..start();
    _videoError = await camera.startRecording();
    _pressToStart = press.elapsed;

    // t0: video kaydı başladığı an (Testi Başlat'a basıştan [_pressToStart] sonra).
    _trace = TestTrace(task: task);
    _link = link;
    _camera = camera;
    _sw.start();
    _linkT0 = link.now;
    _visionT0 = camera.vision.now;
    _startedAt = DateTime.now().toUtc();
    link.manualCommandUsed = false;
    link.testMode = true;
    // Ekran açık tutulur (5.3); eklentinin cevabı beklenmez.
    _wakelock(true);

    final trace = _trace!;
    final vision = camera.vision;
    _raw.clear();
    vision.tracker.plane.accumulate = true;
    _planeVersion = vision.tracker.plane.version;
    _subs.add(vision.frames.listen((o) {
      final t = o.t - _visionT0;
      if (t < Duration.zero) return; // t0'dan önce yakalanmış kare
      final g = o.ground;
      trace.poses.add(PoseSample(
        t: t,
        robotVisible: o.robotVisible,
        x: g?.x,
        y: g?.y,
        yaw: g?.yaw,
        boxVisible: o.boxVisible,
        boxRelX: o.boxRel?.x,
        boxRelY: o.boxRel?.y,
      ));
      final m = o.marker, k = o.intrinsics;
      _raw.add(m == null || k == null ? null : (m, k));
      if (vision.tracker.plane.version != _planeVersion) _reproject(trace, vision.tracker);
    }));
    _subs.add(link.telemetryEvents.listen((e) {
      trace.telemetry.add(TelemetrySample(
        t: e.at - _linkT0,
        tiltDeg: e.packet.tiltDeg,
        charging: e.packet.charging,
        batteryPct: e.packet.batteryPct,
      ));
    }));
    _subs.add(link.cmdEvents.listen((e) {
      final ev = e.event;
      trace.commands.add(CommandSample(
        t: e.at - _linkT0,
        code: ev.cmdCode,
        label: ev.command?.label ?? '0x${ev.cmdCode.toRadixString(16)}',
        source: switch (ev.source) {
          CommandSource.phone => 'phone',
          CommandSource.glove => 'glove',
          CommandSource.unknown => 'unknown',
        },
        applied: ev.status == CommandStatus.applied,
        gloveLatencyMs: ev.gloveLatencyMs,
      ));
    }));
    if (charge != null) {
      final t0 = charge.now;
      _subs.add(charge.samples.listen((e) => trace.lights.add(LightSample(t: e.$1 - t0, light: e.$2))));
    }
    _visionListener = () {
      final d = vision.decision;
      if (d.at == _lastDecisionAt || d.at < _visionT0) return;
      _lastDecisionAt = d.at;
      _decisions.add(_decisionJson(d, d.at - _visionT0));
    };
    vision.addListener(_visionListener!);

    _drive = task.autoDrive ? _Drive.waiting : _Drive.off;
    _driveCmdAt = null;
    _driveLog.clear();
    _phase = RunPhase.running;
    _ticker = Timer.periodic(const Duration(milliseconds: 100), (_) => _tick());
    notifyListeners();
  }

  /// Bütün pozları güncel zemin düzleminde yeniden hesaplar.
  void _reproject(TestTrace trace, RobotTracker tracker) {
    _planeVersion = tracker.plane.version;
    for (var i = 0; i < trace.poses.length; i++) {
      final raw = _raw[i];
      if (raw == null) continue;
      final g = tracker.groundOf(raw.$1, raw.$2);
      if (g != null) trace.poses[i] = trace.poses[i].withPose(g.x, g.y, g.yaw);
    }
  }

  void _tick() {
    if (_phase != RunPhase.running) return;
    if (_drive != _Drive.off) _driveStep(_sw.elapsed);
    if (_phase != RunPhase.running) return;
    final reason = checkAutoEnd(_trace!, _sw.elapsed);
    if (reason != null) {
      finish(reason);
    } else {
      notifyListeners();
    }
  }

  /// Ö1.2/Ö1.3: başlangıç konumu ölçülünce **bir kez** İLERİ/GERİ gönderir.
  /// Robot 1 m'yi kendisi ölçüp durur; bitişi değerlendirici belirler (robot
  /// 3 s durunca). DUR yalnız güvenlik için gider: robot hiç hareket etmezse,
  /// ya da süresinde durmazsa. Marker'ın yolda kısa süre
  /// okunamaması (hareket bulanıklığı) hareketi kesmez.
  void _driveStep(Duration now) {
    final trace = _trace!;
    final link = _link!;
    final forward = trace.task == SubTest.o1Forward;
    switch (_drive) {
      case _Drive.waiting:
        if (now < Thresholds.autoDriveDelay || !hasBaseline(trace, now)) return;
        _drive = _Drive.sending;
        final cmd = forward ? RobotCommand.forward : RobotCommand.backward;
        link.sendAuto(cmd).then((e) {
          if (_phase != RunPhase.running || _drive != _Drive.sending) return;
          _logDrive('command', cmd.label, error: e.error);
          if (e.error != null) {
            _drive = _Drive.stopped;
            finish(EndReason.autoDriveFailed);
          } else {
            _driveCmdAt = _sw.elapsed;
            _drive = _Drive.driving;
          }
        });
      case _Drive.driving:
        final along = travelledAlongStart(trace, now);
        final since = now - _driveCmdAt!;
        if (_driveRejected(trace, forward ? RobotCommand.forward : RobotCommand.backward)) {
          _logDrive('rejected', 'robot_rejected');
          _drive = _Drive.stopped;
          _error = 'Robot komutu reddetti: robot kapalı, eldiven bağlı ya da önceki hareket sürüyor olabilir.';
          finish(EndReason.autoDriveFailed);
          return;
        }
        String? why;
        var failed = false;
        if (since >= Thresholds.autoDriveNoMotion &&
            along != null &&
            along.abs() < Thresholds.motionStartDistanceM) {
          why = 'no_motion';
          failed = true;
        } else if (since >= Thresholds.autoDriveMaxTime) {
          // Robot bu arada kendisi durduysa test bitmiş olurdu.
          why = 'max_time';
        }
        if (why != null) {
          _stopDrive(why);
          if (failed) finish(EndReason.autoDriveFailed);
        }
      case _Drive.stopped:
        if (now - _driveStopAt >= Thresholds.autoDriveGiveUp) finish(EndReason.timeout);
      case _Drive.off || _Drive.sending:
        break;
    }
  }

  /// Robot, telefondan gelen sürüş komutunu uygulamadığını bildirdi mi.
  static bool _driveRejected(TestTrace trace, RobotCommand cmd) =>
      trace.commands.any((c) => c.source == 'phone' && c.code == cmd.code && !c.applied);

  Future<void> _stopDrive(String why) async {
    _drive = _Drive.stopped;
    _driveStopAt = _sw.elapsed;
    final e = await _link!.sendAuto(RobotCommand.stop);
    _logDrive('stop', why, error: e.error);
  }

  void _logDrive(String type, String detail, {String? error}) {
    _driveLog.add({
      't': secondsOf(_sw.elapsed),
      'type': type,
      'detail': detail,
      'error': ?error,
    });
  }

  /// Testi bitirir, değerlendirir ve kaydı yazar.
  Future<void> finish([EndReason reason = EndReason.manual]) async {
    if (_phase != RunPhase.running) return;
    _phase = RunPhase.saving;
    _sw.stop();
    // Otomatik sürüş yarıda kesiliyorsa önce robotu durdur. Robot hareketini
    // bitirip kendisi durduysa ikinci bir komut gönderilmez.
    if (reason != EndReason.robotStopped && (_drive == _Drive.sending || _drive == _Drive.driving)) {
      await _stopDrive('test_end');
    }
    final duration = _sw.elapsed;
    _duration = duration;
    _endReason = reason;
    _ticker?.cancel();
    // Aboneliklerin iptali beklenmez (yayın akışlarında iptal geleceği geç tamamlanabiliyor).
    for (final s in _subs) {
      unawaited(s.cancel());
    }
    _subs.clear();
    final link = _link!, camera = _camera!;
    if (_visionListener != null) camera.vision.removeListener(_visionListener!);
    _visionListener = null;
    link.testMode = false;
    final manual = link.manualCommandUsed;
    notifyListeners();

    final video = await camera.stopRecording();
    _wakelock(false);

    final trace = _trace!;
    // Son ölçüm: düzlem testin bütün kareleriyle çözülür, pozlar ona göre hesaplanır.
    final tracker = camera.vision.tracker;
    if (_raw.any((r) => r != null)) {
      tracker.plane.refit();
      _reproject(trace, tracker);
    }
    final plane = tracker.plane.plane;
    tracker.plane.accumulate = false;
    var eval = evaluate(trace, duration);
    if (reason == EndReason.aborted) {
      eval = Evaluation(
        pass: false,
        criteria: [
          ...eval.criteria,
          const Criterion(
            id: 'completed',
            label: 'Test tamamlandı',
            measured: 'uygulama arka plana geçti',
            threshold: 'kesintisiz',
            pass: false,
          ),
        ],
        measurements: eval.measurements,
      );
    }
    _result = eval;

    final outages = [
      for (final o in link.outages)
        if (o.start >= _linkT0 || o.length == null || o.start + o.length! > _linkT0)
          {
            'start_s': secondsOf(o.start - _linkT0),
            'length_s': o.length == null ? null : secondsOf(o.length!),
          },
    ];
    final cal = camera.vision.calibration;
    final report = <String, Object?>{
      'format': 'cdtp-test-report/4',
      'app_version': appVersion,
      'group': trace.task.group.id,
      'group_code': trace.task.group.code,
      'group_title': trace.task.group.title,
      'subtest': trace.task.no,
      'subtest_id': trace.task.id,
      'subtest_title': trace.task.title,
      'session_id': _sessionId,
      'points': eval.pass ? pointsPerSubtest : 0,
      'max_points': pointsPerSubtest,
      'started_at': _startedAt!.toIso8601String(),
      'press_to_start_s': secondsOf(_pressToStart),
      'duration_s': secondsOf(duration),
      'end_reason': reason.id,
      'end_reason_label': reason.label,
      'video_start_offset_s': 0.0,
      'video_error': _videoError,
      'calibration': cal == null
          ? null
          : {
              'fx_per_width': cal.fxPerWidth,
              'distance_cm': cal.distanceCm,
              'side_px': cal.sidePx,
              'image_width': cal.imageWidth,
              'image_height': cal.imageHeight,
              'at': cal.at.toUtc().toIso8601String(),
            },
      'vision': {
        ...camera.vision.settings.toJson(),
        // Kalibrasyon yoksa iPhone için varsayılan odak uzaklığı kullanılır.
        'fx_source': cal == null ? 'default' : 'calibration',
        'fx_per_width': cal?.fxPerWidth ?? VisionConfig.defaultFxPerWidth,
        'estimated_height_cm': plane == null ? null : double.parse((plane.d.abs() * 100).toStringAsFixed(1)),
      },
      'not_measured': [for (final c in eval.notMeasured) c.id],
      'thresholds': Thresholds.toJson(),
      'link': {
        'simulated': link.simulated,
        'device': link.device?.name,
        'lost_packets': link.lostPackets,
      },
      'manual_command_used': manual,
      'auto_drive': trace.task.autoDrive ? {'log': [..._driveLog]} : null,
      'ble_outages': outages,
      'counts': {
        'frames': trace.poses.length,
        'telemetry': trace.telemetry.length,
        'commands': trace.commands.length,
      },
      'result': {
        'pass': eval.pass,
        'criteria': [for (final c in eval.criteria) c.toJson()],
      },
      'measurements': eval.measurements,
    };

    final events = <Map<String, Object?>>[
      {'type': 'start', 't': 0.0, 'task': trace.task.id},
      ...[
        for (final s in trace.poses) s.toJson(),
        for (final s in trace.telemetry) s.toJson(),
        for (final s in trace.commands) s.toJson(),
        ..._lightChanges(trace.lights),
        ..._decisions,
        for (final o in outages) {'type': 'ble_outage', 't': o['start_s'], 'length_s': o['length_s']},
      ]..sort((a, b) => (a['t'] as num).compareTo(b['t'] as num)),
      {'type': 'end', 't': secondsOf(duration), 'reason': reason.id, 'pass': eval.pass},
    ];

    try {
      final s = await store;
      _record = await s.write(
        report: report,
        events: events,
        video: video == null ? null : File(video.path),
      );
    } catch (e) {
      _error = 'Kayıt yazılamadı: $e';
    }
    await reloadRecords();
    _phase = RunPhase.done;
    notifyListeners();
  }

  /// Kare kare aynı ışık yazılmaz, yalnız renk değişimleri kaydedilir.
  static Iterable<Map<String, Object?>> _lightChanges(List<LightSample> lights) sync* {
    ChargeLight? last;
    for (final s in lights) {
      if (s.light != last) yield s.toJson();
      last = s.light;
    }
  }

  /// Eklenti yoksa (test, masaüstü) hata senkron da gelebilir; ikisi de yutulur.
  static void _wakelock(bool on) {
    try {
      unawaited((on ? WakelockPlus.enable() : WakelockPlus.disable()).catchError((_) {}));
    } catch (_) {}
  }

  /// Sonuç ekranını kapatır (kayıt değişmez, Kayıtlar sekmesinde kalır).
  void dismissResult() {
    if (_phase != RunPhase.done) return;
    _phase = RunPhase.idle;
    _trace = null;
    _result = null;
    _duration = null;
    _sw.reset();
    notifyListeners();
  }

  static Map<String, Object?> _decisionJson(MotionDecision d, Duration t) => {
        'type': 'motion',
        't': secondsOf(t),
        'state': d.state.name,
        'direction': d.direction.name,
      };

  @override
  void dispose() {
    _ticker?.cancel();
    for (final s in _subs) {
      s.cancel();
    }
    super.dispose();
  }
}
