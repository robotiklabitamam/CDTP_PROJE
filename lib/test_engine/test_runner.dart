import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../ble/robot_link.dart';
import '../protocol/robot_protocol.dart';
import '../records/record_store.dart';
import '../vision/camera_session.dart';
import '../vision/motion_analyzer.dart';
import 'evaluators.dart';
import 'test_trace.dart';
import 'thresholds.dart';

const appVersion = '1.0.0+1';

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
/// Kamera, BLE ve kayıt katmanlarını birbirine bağlar; değerlendirme saf Dart
/// [evaluate] fonksiyonundadır.
class TestRunner extends ChangeNotifier {
  TestRunner({required Future<RecordStore> Function() store}) : _storeFactory = store;

  final Future<RecordStore> Function() _storeFactory;
  Future<RecordStore>? _store;
  Future<RecordStore> get store => _store ??= _storeFactory();

  RunPhase _phase = RunPhase.idle;
  RunPhase get phase => _phase;
  bool get running => _phase == RunPhase.starting || _phase == RunPhase.running || _phase == RunPhase.saving;

  TestTrace? _trace;
  TestTrace? get trace => _trace;

  final Stopwatch _sw = Stopwatch();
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
  Timer? _ticker;

  Future<void> start({
    required TestTask task,
    ExpectedDirection? direction,
    required RobotLink link,
    required CameraSession camera,
  }) async {
    if (running || !task.implemented) return;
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
    _trace = TestTrace(task: task, expectedDirection: task == TestTask.guidance ? direction : null);
    _link = link;
    _camera = camera;
    _sw.start();
    _linkT0 = link.now;
    _visionT0 = camera.vision.now;
    _startedAt = DateTime.now().toUtc();
    link.manualCommandUsed = false;
    link.testMode = true;
    try {
      await WakelockPlus.enable();
    } catch (_) {}

    final trace = _trace!;
    final vision = camera.vision;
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
    _visionListener = () {
      final d = vision.decision;
      if (d.at == _lastDecisionAt || d.at < _visionT0) return;
      _lastDecisionAt = d.at;
      _decisions.add(_decisionJson(d, d.at - _visionT0));
    };
    vision.addListener(_visionListener!);

    _phase = RunPhase.running;
    _ticker = Timer.periodic(const Duration(milliseconds: 100), (_) => _tick());
    notifyListeners();
  }

  void _tick() {
    if (_phase != RunPhase.running) return;
    final reason = checkAutoEnd(_trace!, _sw.elapsed);
    if (reason != null) {
      finish(reason);
    } else {
      notifyListeners();
    }
  }

  /// Testi bitirir, değerlendirir ve kaydı yazar.
  Future<void> finish([EndReason reason = EndReason.manual]) async {
    if (_phase != RunPhase.running) return;
    _phase = RunPhase.saving;
    _sw.stop();
    final duration = _sw.elapsed;
    _duration = duration;
    _endReason = reason;
    _ticker?.cancel();
    for (final s in _subs) {
      await s.cancel();
    }
    _subs.clear();
    final link = _link!, camera = _camera!;
    if (_visionListener != null) camera.vision.removeListener(_visionListener!);
    _visionListener = null;
    link.testMode = false;
    final manual = link.manualCommandUsed;
    notifyListeners();

    final video = await camera.stopRecording();
    try {
      await WakelockPlus.disable();
    } catch (_) {}

    final trace = _trace!;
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
      'format': 'cdtp-test-report/1',
      'app_version': appVersion,
      'task': trace.task.id,
      'task_module': trace.task.module,
      'task_title': trace.task.title,
      'params': {'expected_direction': trace.expectedDirection?.id},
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
      'thresholds': Thresholds.toJson(),
      'link': {
        'simulated': link.simulated,
        'device': link.device?.name,
        'lost_packets': link.lostPackets,
      },
      'manual_command_used': manual,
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
      recordsVersion++;
    } catch (e) {
      _error = 'Kayıt yazılamadı: $e';
    }
    _phase = RunPhase.done;
    notifyListeners();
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
        'speed_mps': double.parse(d.speedMps.toStringAsFixed(4)),
        'angular_dps': double.parse(d.angularDps.toStringAsFixed(2)),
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
