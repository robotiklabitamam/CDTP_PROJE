/// Görev değerlendiricileri ve otomatik bitiş koşulları (uygulama.md 7. bölüm).
///
/// Saf Dart fonksiyonlarıdır: ölçüm dizisini ([TestTrace]) alır, sonucu döndürür.
/// Sonuç yalnızca ölçümlerden hesaplanır; elle değiştirilemez.
library;

import 'dart:math' as math;

import 'test_trace.dart';
import 'thresholds.dart';

/// Testi değerlendirir. [duration]: "Testi Başlat"tan bitişe kadar geçen süre.
Evaluation evaluate(TestTrace trace, Duration duration) => switch (trace.task) {
      TestTask.staticBalance => evaluateStaticBalance(trace, duration),
      TestTask.guidance => evaluateGuidance(trace, duration),
      _ => throw UnsupportedError('${trace.task.title} değerlendiricisi henüz yok'),
    };

/// Test sürerken çağrılır; test bitmeliyse nedenini döndürür.
EndReason? checkAutoEnd(TestTrace trace, Duration now) => switch (trace.task) {
      TestTask.staticBalance => _autoEndStaticBalance(trace, now),
      TestTask.guidance => _autoEndGuidance(trace, now),
      _ => null,
    };

// =============================================================================
// A: Statik Denge

Evaluation evaluateStaticBalance(TestTrace trace, Duration duration) {
  final criteria = <Criterion>[];

  // 1. Süre ≥ 30 s (±2 s).
  final minDuration = Thresholds.balanceDuration - Thresholds.durationTolerance;
  criteria.add(Criterion(
    id: 'duration',
    label: 'Denge süresi',
    measured: '${_f(secondsOf(duration), 1)} s',
    threshold: '≥ ${_f(secondsOf(Thresholds.balanceDuration), 0)} s (±${_f(secondsOf(Thresholds.durationTolerance), 0)} s)',
    pass: duration >= minDuration,
    value: secondsOf(duration),
  ));

  // 2. Robot marker'ı sürekli görünür.
  criteria.add(_markerLossCriterion(trace, duration));

  // 3. Başlangıç konumundan yer değiştirme < 10 cm.
  final baseline = _baselinePose(trace);
  double? maxShift;
  if (baseline != null) {
    maxShift = 0;
    for (final s in trace.poses) {
      if (!s.hasPose) continue;
      final m = _medianPose(_posesIn(trace, s.t - Thresholds.balanceMedianWindow, s.t));
      if (m == null) continue;
      maxShift = math.max(maxShift!, _dist(m, baseline));
    }
  }
  criteria.add(Criterion(
    id: 'displacement',
    label: 'Yer değiştirme',
    measured: maxShift == null ? 'ölçülemedi' : '${_f(maxShift * 100, 1)} cm',
    threshold: '< ${_f(Thresholds.balanceMaxDisplacementM * 100, 0)} cm',
    pass: maxShift != null && maxShift < Thresholds.balanceMaxDisplacementM,
    value: maxShift,
  ));

  // 4. |eğim| < 15°.
  criteria.add(_tiltCriterion(trace, Thresholds.balanceMaxTiltDeg, id: 'tilt', label: 'En büyük |eğim|'));

  // 5. Kutu robot üzerinde.
  criteria.add(_boxCriterion(trace, duration));

  return Evaluation(
    pass: criteria.every((c) => c.pass),
    criteria: criteria,
    measurements: {
      'baseline': baseline?.toJson(),
      'max_displacement_m': maxShift,
    },
  );
}

EndReason? _autoEndStaticBalance(TestTrace trace, Duration now) {
  final fail = _commonFailure(trace, now, markerLossEnds: true);
  if (fail != null) return fail;
  if (now >= Thresholds.balanceDuration) return EndReason.durationReached;
  return null;
}

// =============================================================================
// B: Robot Yönlendirmesi

Evaluation evaluateGuidance(TestTrace trace, Duration duration) {
  final criteria = <Criterion>[];
  final expected = trace.expectedDirection ?? ExpectedDirection.forward;
  final motionCmds = [for (final c in trace.commands) if (c.isMotion && c.applied) c];

  // 1. Komut alındı mı.
  criteria.add(Criterion(
    id: 'command_received',
    label: 'Hareket komutu alındı',
    measured: motionCmds.isEmpty ? 'yok' : '${motionCmds.length} komut',
    threshold: '≥ 1',
    pass: motionCmds.isNotEmpty,
    value: motionCmds.length,
  ));

  // 2. Komuttan önce hareket yok: robot ilk komuttan önce yerinde durmalı.
  final firstCmdT = motionCmds.isEmpty ? duration : motionCmds.first.t;
  final start = _baselinePose(trace) ??
      _medianPose(_posesIn(trace, Duration.zero, firstCmdT));
  double? preShift;
  if (start != null) {
    preShift = 0;
    for (final s in trace.poses) {
      if (!s.hasPose || s.t > firstCmdT) continue;
      final m = _medianPose(_posesIn(trace, s.t - Thresholds.balanceMedianWindow, s.t));
      if (m != null) preShift = math.max(preShift!, _dist(m, start));
    }
  }
  criteria.add(Criterion(
    id: 'no_motion_before_command',
    label: 'Komuttan önce hareket yok',
    measured: preShift == null ? 'ölçülemedi' : '${_f(preShift * 100, 1)} cm',
    threshold: '< ${_f(Thresholds.balanceMaxDisplacementM * 100, 0)} cm',
    pass: preShift != null && preShift < Thresholds.balanceMaxDisplacementM,
    value: preShift,
  ));

  // 3. Her komutta fiziksel tepki < 2 s.
  final reactions = <Map<String, Object?>>[];
  Duration? worst;
  var missing = 0;
  for (final c in motionCmds) {
    final r = reactionTime(trace, c.t);
    if (r == null) {
      missing++;
    } else if (worst == null || r > worst) {
      worst = r;
    }
    reactions.add({
      't': secondsOf(c.t),
      'command': c.label,
      'source': c.source,
      'glove_latency_ms': c.gloveLatencyMs,
      'reaction_s': r == null ? null : secondsOf(r),
      'end_to_end_s': r == null || c.gloveLatencyMs == null ? null : secondsOf(r) + c.gloveLatencyMs! / 1000,
    });
  }
  criteria.add(Criterion(
    id: 'reaction',
    label: 'Komut → hareket süresi',
    measured: motionCmds.isEmpty
        ? '—'
        : missing > 0
            ? '$missing komutta hareket yok'
            : 'en uzun ${_f(secondsOf(worst!), 2)} s',
    threshold: '< ${_f(secondsOf(Thresholds.maxReaction), 0)} s (her komutta)',
    pass: motionCmds.isNotEmpty && missing == 0 && worst! < Thresholds.maxReaction,
    value: worst == null ? null : secondsOf(worst),
  ));

  // 4–5. Yön ve net mesafe: başlangıç ile son durma konumu arasında.
  final endWindow = _posesIn(trace, duration - Thresholds.guidanceFinalStop, duration);
  final end = _medianPose(endWindow) ?? _lastPose(trace);
  double? net, along;
  if (start != null && end != null) {
    final dx = end.x - start.x, dy = end.y - start.y;
    net = math.sqrt(dx * dx + dy * dy);
    // Robotun başlangıçtaki ileri yönü: (−sin yaw, cos yaw).
    along = dx * -math.sin(start.yaw) + dy * math.cos(start.yaw);
  }
  final measuredDir = along == null
      ? null
      : along >= 0
          ? ExpectedDirection.forward
          : ExpectedDirection.backward;
  criteria.add(Criterion(
    id: 'direction',
    label: 'Hareket yönü',
    measured: measuredDir == null ? 'ölçülemedi' : '${measuredDir.label} (${_f(along! * 100, 0)} cm)',
    threshold: expected.label,
    pass: measuredDir == expected && net != null && net > 0,
    value: along,
  ));
  criteria.add(Criterion(
    id: 'distance',
    label: 'Net mesafe',
    measured: net == null ? 'ölçülemedi' : '${_f(net, 2)} m',
    threshold: '${_f(Thresholds.guidanceMinDistanceM, 1)}–${_f(Thresholds.guidanceMaxDistanceM, 1)} m',
    pass: net != null && net >= Thresholds.guidanceMinDistanceM && net <= Thresholds.guidanceMaxDistanceM,
    value: net,
  ));

  // 6. Sonunda ≥ 3 s durma.
  final stop = _stopSpread(trace, duration);
  criteria.add(Criterion(
    id: 'final_stop',
    label: 'Sonda durma (${_f(secondsOf(Thresholds.guidanceFinalStop), 0)} s)',
    measured: stop == null
        ? 'ölçülemedi'
        : stop.isInfinite
            ? 'robot dönüyor'
            : 'oynama ${_f(stop * 100, 1)} cm',
    threshold: '≤ ${_f(Thresholds.stopMaxSpreadM * 100, 0)} cm',
    pass: stop != null && stop <= Thresholds.stopMaxSpreadM,
    value: stop == null || stop.isInfinite ? null : stop,
  ));

  // 7. Kutu robot üzerinde.
  criteria.add(_boxCriterion(trace, duration));

  // 8. Düşme yok.
  criteria.add(_tiltCriterion(trace, Thresholds.fallTiltDeg, id: 'no_fall', label: 'Düşme yok (|eğim|)'));

  return Evaluation(
    pass: criteria.every((c) => c.pass),
    criteria: criteria,
    measurements: {
      'expected_direction': expected.id,
      'start': start?.toJson(),
      'end': end?.toJson(),
      'net_distance_m': net,
      'along_heading_m': along,
      'reactions': reactions,
    },
  );
}

EndReason? _autoEndGuidance(TestTrace trace, Duration now) {
  final fail = _commonFailure(trace, now, markerLossEnds: false);
  if (fail != null) return fail;
  if (now >= Thresholds.guidanceTimeout) return EndReason.timeout;

  // Komut gelmiş, robot yol almış ve son 3 s durmuşsa biter.
  final hasCmd = trace.commands.any((c) => c.isMotion && c.applied);
  if (!hasCmd) return null;
  final start = _baselinePose(trace);
  final cur = _medianPose(_posesIn(trace, now - Thresholds.balanceMedianWindow, now));
  if (start == null || cur == null || _dist(start, cur) < Thresholds.guidanceMovedM) return null;
  final lastCmd = trace.commands.lastWhere((c) => c.isMotion && c.applied).t;
  if (now - lastCmd < Thresholds.guidanceFinalStop) return null;
  final spread = _stopSpread(trace, now);
  if (spread != null && spread <= Thresholds.stopMaxSpreadM) return EndReason.robotStopped;
  return null;
}

/// Komut olayı [cmdT] anından sonra hareketin başladığı ana kadar geçen süre.
///
/// Komut anındaki konum, komuttan önceki kısa penceredeki pozların medyanıdır.
/// Robot bu konumdan [Thresholds.motionStartDistanceM] uzaklaştığı ya da
/// [Thresholds.motionStartYawDeg] döndüğü ilk an (ardışık kare onaylı)
/// hareket başlangıcıdır. Hareket yoksa null.
Duration? reactionTime(TestTrace trace, Duration cmdT) {
  final base = _medianPose(_posesIn(trace, cmdT - Thresholds.commandBaselineWindow, cmdT)) ??
      _lastPoseBefore(trace, cmdT);
  if (base == null) return null;
  final yawLimit = Thresholds.motionStartYawDeg * math.pi / 180;
  var streak = 0;
  Duration? first;
  for (final s in trace.poses) {
    if (s.t <= cmdT || !s.hasPose) continue;
    final moved = _dist(_P(s.x!, s.y!, s.yaw!), base) > Thresholds.motionStartDistanceM ||
        _wrap(s.yaw! - base.yaw).abs() > yawLimit;
    if (moved) {
      first ??= s.t;
      if (++streak >= Thresholds.motionStartConfirmFrames) return first - cmdT;
    } else {
      streak = 0;
      first = null;
    }
  }
  return null;
}

// =============================================================================
// Ortak kriterler

/// Test sırasında hemen KALDI ile bitiren durumlar.
EndReason? _commonFailure(TestTrace trace, Duration now, {required bool markerLossEnds}) {
  if (trace.telemetry.any((s) => s.tiltDeg.abs() > Thresholds.fallTiltDeg)) return EndReason.fall;
  if (markerLossEnds && _currentLoss(trace, now) > Thresholds.maxMarkerLoss) return EndReason.markerLost;
  final box = _BoxCheck(trace);
  if (box.baseline != null) {
    if (box.lossStreak(now) > Thresholds.boxMaxLoss) return EndReason.boxDropped;
    final cur = box.medianAt(now);
    if (cur != null && cur.distanceTo(box.baseline!) > Thresholds.boxMaxShiftM) return EndReason.boxDropped;
  }
  return null;
}

Criterion _markerLossCriterion(TestTrace trace, Duration duration) {
  final loss = longestMarkerLoss(trace, duration);
  return Criterion(
    id: 'marker_visible',
    label: 'Robot sürekli görünür',
    measured: 'en uzun kayıp ${_f(secondsOf(loss), 1)} s',
    threshold: '≤ ${_f(secondsOf(Thresholds.maxMarkerLoss), 0)} s',
    pass: loss <= Thresholds.maxMarkerLoss,
    value: secondsOf(loss),
  );
}

/// Robot marker'ının görülmediği en uzun aralık (test başı ve sonu dahil).
Duration longestMarkerLoss(TestTrace trace, Duration duration) {
  var last = Duration.zero;
  var worst = Duration.zero;
  for (final s in trace.poses) {
    if (!s.robotVisible || s.t > duration) continue;
    if (s.t - last > worst) worst = s.t - last;
    last = s.t;
  }
  if (duration - last > worst) worst = duration - last;
  return worst;
}

Duration _currentLoss(TestTrace trace, Duration now) {
  for (final s in trace.poses.reversed) {
    if (s.robotVisible) return now - s.t;
  }
  return now;
}

Criterion _tiltCriterion(TestTrace trace, double limit, {required String id, required String label}) {
  double? worst;
  for (final s in trace.telemetry) {
    worst = math.max(worst ?? 0, s.tiltDeg.abs());
  }
  return Criterion(
    id: id,
    label: label,
    measured: worst == null ? 'telemetri yok' : '${_f(worst, 1)}°',
    threshold: '< ${_f(limit, 0)}°',
    pass: worst != null && worst < limit,
    value: worst,
  );
}

Criterion _boxCriterion(TestTrace trace, Duration duration) {
  final box = _BoxCheck(trace);
  final base = box.baseline;
  if (base == null) {
    return const Criterion(
      id: 'box_on_robot',
      label: 'Kutu robot üzerinde',
      measured: 'kutu test başında görülmedi',
      threshold: 'kayma ≤ 5 cm, kayıp ≤ 1 s',
      pass: false,
    );
  }
  var maxShift = 0.0;
  for (final s in trace.poses) {
    if (!s.hasBox || s.t > duration) continue;
    final m = box.medianAt(s.t);
    if (m != null) maxShift = math.max(maxShift, m.distanceTo(base));
  }
  final loss = box.longestLoss(duration);
  final pass = maxShift <= Thresholds.boxMaxShiftM && loss <= Thresholds.boxMaxLoss;
  return Criterion(
    id: 'box_on_robot',
    label: 'Kutu robot üzerinde',
    measured: 'kayma ${_f(maxShift * 100, 1)} cm, kayıp ${_f(secondsOf(loss), 1)} s',
    threshold: 'kayma ≤ ${_f(Thresholds.boxMaxShiftM * 100, 0)} cm, kayıp ≤ ${_f(secondsOf(Thresholds.boxMaxLoss), 0)} s',
    pass: pass,
    value: maxShift,
  );
}

/// Kutu marker'ının robota göre konumu ve görünürlüğü.
class _BoxCheck {
  _BoxCheck(this.trace) {
    final boxes = [for (final s in trace.poses) if (s.hasBox) s];
    final first = [
      for (final s in boxes)
        if (s.t <= boxes.first.t + Thresholds.boxBaselineWindow) _V(s.boxRelX!, s.boxRelY!),
    ];
    if (first.isNotEmpty) baseline = _V(_median(first.map((v) => v.x)), _median(first.map((v) => v.y)));
  }

  final TestTrace trace;
  _V? baseline;

  _V? medianAt(Duration t) {
    final lo = t - Thresholds.boxMedianWindow;
    final w = [for (final s in trace.poses) if (s.hasBox && s.t > lo && s.t <= t) _V(s.boxRelX!, s.boxRelY!)];
    if (w.isEmpty) return null;
    return _V(_median(w.map((v) => v.x)), _median(w.map((v) => v.y)));
  }

  /// Robot görünürken kutunun görünmediği en uzun aralık.
  Duration longestLoss(Duration until) {
    var worst = Duration.zero;
    Duration? since;
    for (final s in trace.poses) {
      if (s.t > until) break;
      if (s.robotVisible && !s.boxVisible) {
        since ??= s.t;
        if (s.t - since > worst) worst = s.t - since;
      } else if (s.boxVisible) {
        if (since != null && s.t - since > worst) worst = s.t - since;
        since = null;
      }
    }
    return worst;
  }

  /// Şu anda süren kayıp (robot görünürken kutu yok).
  Duration lossStreak(Duration now) {
    Duration? since;
    for (final s in trace.poses.reversed) {
      if (s.boxVisible) break;
      if (s.robotVisible) since = s.t;
    }
    return since == null ? Duration.zero : now - since;
  }
}

// =============================================================================
// Yardımcılar

class _P {
  const _P(this.x, this.y, this.yaw);
  final double x, y, yaw;
  Map<String, double> toJson() => {'x': x, 'y': y, 'yaw': yaw};
}

class _V {
  const _V(this.x, this.y);
  final double x, y;
  double distanceTo(_V o) => math.sqrt((x - o.x) * (x - o.x) + (y - o.y) * (y - o.y));
}

/// (lo, hi] aralığındaki pozlu kareler (lo = 0 ise 0 dahil).
List<PoseSample> _posesIn(TestTrace trace, Duration lo, Duration hi) => [
      for (final s in trace.poses)
        if (s.hasPose && (s.t > lo || (lo <= Duration.zero && s.t >= lo)) && s.t <= hi) s,
    ];

_P? _medianPose(List<PoseSample> w) {
  if (w.isEmpty) return null;
  final ref = w[w.length ~/ 2].yaw!;
  return _P(
    _median(w.map((s) => s.x!)),
    _median(w.map((s) => s.y!)),
    ref + _median(w.map((s) => _wrap(s.yaw! - ref))),
  );
}

/// Başlangıç konumu: ilk pozlu kareden itibaren kısa penceredeki pozların medyanı.
/// (Video kaydı başlarken kare akışında kısa bir boşluk olabilir.)
_P? _baselinePose(TestTrace trace) {
  for (final s in trace.poses) {
    if (s.hasPose) return _medianPose(_posesIn(trace, Duration.zero, s.t + Thresholds.balanceBaselineWindow));
  }
  return null;
}

_P? _lastPose(TestTrace trace) {
  for (final s in trace.poses.reversed) {
    if (s.hasPose) return _P(s.x!, s.y!, s.yaw!);
  }
  return null;
}

_P? _lastPoseBefore(TestTrace trace, Duration t) {
  for (final s in trace.poses.reversed) {
    if (s.hasPose && s.t <= t) return _P(s.x!, s.y!, s.yaw!);
  }
  return null;
}

/// [end]'den önceki durma penceresinde robotun medyandan en büyük uzaklığı (m).
/// Pencere yeterince dolu değilse ya da robot dönüyorsa null / büyük değer döner.
double? _stopSpread(TestTrace trace, Duration end) {
  final lo = end - Thresholds.guidanceFinalStop;
  if (lo < Duration.zero) return null;
  final w = _posesIn(trace, lo, end);
  if (w.length < 4) return null;
  // Pencerenin başı ve sonu kapsanmalı (kayıp kare durma sayılmaz).
  const slack = Duration(milliseconds: 600);
  if (w.first.t - lo > slack || end - w.last.t > slack) return null;
  final m = _medianPose(w)!;
  var spread = 0.0;
  var yawSpread = 0.0;
  for (final s in w) {
    spread = math.max(spread, _dist(_P(s.x!, s.y!, s.yaw!), m));
    yawSpread = math.max(yawSpread, _wrap(s.yaw! - m.yaw).abs());
  }
  if (yawSpread * 180 / math.pi > Thresholds.stopMaxYawSpreadDeg) return double.infinity;
  return spread;
}

double _dist(_P a, _P b) => math.sqrt((a.x - b.x) * (a.x - b.x) + (a.y - b.y) * (a.y - b.y));

double _wrap(double a) {
  var v = a % (2 * math.pi);
  if (v > math.pi) v -= 2 * math.pi;
  if (v < -math.pi) v += 2 * math.pi;
  return v;
}

double _median(Iterable<double> values) {
  final v = values.toList()..sort();
  final n = v.length;
  return n.isOdd ? v[n ~/ 2] : (v[n ~/ 2 - 1] + v[n ~/ 2]) / 2;
}

/// Türkçe ondalık (virgül).
String _f(double v, int digits) => v.toStringAsFixed(digits).replaceAll('.', ',');
