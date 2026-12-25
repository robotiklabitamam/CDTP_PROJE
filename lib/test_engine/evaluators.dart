/// Alt test değerlendiricileri ve otomatik bitiş koşulları (şartname 8. bölüm, Ö1, Ö2, Ö3, Ö5).
///
/// Saf Dart fonksiyonlarıdır: ölçüm dizisini ([TestTrace]) alır, sonucu döndürür.
/// Her alt test yalnız "geçti = 5" ya da "kaldı = 0" olur; sonuç yalnızca
/// ölçümlerden hesaplanır ve elle değiştirilemez.
library;

import 'dart:math' as math;

import '../vision/charge_light.dart';
import 'test_trace.dart';
import 'thresholds.dart';

/// Alt testi değerlendirir. [duration]: "Testi Başlat"tan bitişe kadar geçen süre.
Evaluation evaluate(TestTrace trace, Duration duration) => switch (trace.task) {
      SubTest.o1Balance => evaluateStaticBalance(trace, duration),
      SubTest.o1Forward => evaluateLinearMove(trace, duration, forward: true),
      SubTest.o1Backward => evaluateLinearMove(trace, duration, forward: false),
      SubTest.o1TiltRecovery => evaluateTiltRecovery(trace, duration),
      SubTest.o2Forward || SubTest.o2Backward || SubTest.o2Left || SubTest.o2Right =>
        evaluateGloveCommand(trace, duration),
      SubTest.o3ChargeStart => evaluateChargeStart(trace, duration),
      SubTest.o3Reconnect => evaluateReconnect(trace, duration),
      SubTest.o5Mission1 || SubTest.o5Mission2 || SubTest.o5Mission3 || SubTest.o5Mission4 =>
        evaluateMission(trace, duration),
    };

/// Test sürerken çağrılır; test bitmeliyse nedenini döndürür.
EndReason? checkAutoEnd(TestTrace trace, Duration now) => switch (trace.task) {
      SubTest.o1Balance => _autoEndStaticBalance(trace, now),
      SubTest.o1Forward || SubTest.o1Backward => _autoEndLinearMove(trace, now),
      SubTest.o1TiltRecovery => _autoEndTiltRecovery(trace, now),
      SubTest.o2Forward || SubTest.o2Backward || SubTest.o2Left || SubTest.o2Right => _autoEndGloveCommand(trace, now),
      SubTest.o3ChargeStart || SubTest.o3Reconnect => _autoEndCharge(trace, now),
      SubTest.o5Mission1 || SubTest.o5Mission2 || SubTest.o5Mission3 || SubTest.o5Mission4 => _autoEndMission(trace, now),
    };

// =============================================================================
// Ö1.1: 30 s statik denge

Evaluation evaluateStaticBalance(TestTrace trace, Duration duration) {
  final criteria = <Criterion>[];

  // Süre ≥ 30 s (±2 s).
  final minDuration = Thresholds.balanceDuration - Thresholds.durationTolerance;
  criteria.add(Criterion(
    id: 'duration',
    label: 'Denge süresi',
    measured: '${_f(secondsOf(duration), 1)} s',
    threshold: '≥ ${_f(secondsOf(Thresholds.balanceDuration), 0)} s (±${_f(secondsOf(Thresholds.durationTolerance), 0)} s)',
    pass: duration >= minDuration,
    value: secondsOf(duration),
  ));

  criteria.add(_markerLossCriterion(trace, duration));

  // Başlangıç konumundan yer değiştirme < 10 cm.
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

  criteria.add(_tiltCriterion(trace, Thresholds.balanceMaxTiltDeg, id: 'tilt', label: 'En büyük |eğim|'));
  criteria.add(_boxCriterion(trace, duration));

  return Evaluation(
    pass: !criteria.any((c) => c.failed),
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
// Ö1.2 / Ö1.3: ~1 m ileri / geri gidip 3 s durma

Evaluation evaluateLinearMove(TestTrace trace, Duration duration, {required bool forward}) {
  final criteria = <Criterion>[];
  final start = _baselinePose(trace);
  final end = _medianPose(_posesIn(trace, duration - Thresholds.guidanceFinalStop, duration)) ?? _lastPose(trace);

  // Mesafe ölçülmez; yalnız hareket var mı ve hangi yöne, ona bakılır.
  final along = start == null || end == null ? null : _along(start, end.x - start.x, end.y - start.y);
  criteria.add(Criterion(
    id: 'direction',
    label: 'Hareket yönü',
    measured: _moveText(along, 'İleri', 'Geri', Thresholds.guidanceMovedM),
    threshold: forward ? 'İleri' : 'Geri',
    pass: along != null && (forward ? along : -along) >= Thresholds.guidanceMovedM,
  ));
  criteria.add(const Criterion.notMeasured(
    id: 'distance',
    label: 'Mesafe',
    measured: 'ölçülmedi',
    threshold: 'hedef ~1 m',
  ));

  // Robot 1 m'yi bitirip kendisi durmalı; telefondan (güvenlik) DUR gittiyse durmuş sayılmaz.
  final forced = trace.commands.any((c) => c.code == 0 && c.source == 'phone');
  final stop = _stopSpread(trace, duration);
  criteria.add(Criterion(
    id: 'final_stop',
    label: 'Sonda durma (${_f(secondsOf(Thresholds.guidanceFinalStop), 0)} s)',
    measured: forced ? 'robot kendisi durmadı, DUR ile durduruldu' : _spreadText(stop),
    threshold: '≤ ${_f(Thresholds.stopMaxSpreadM * 100, 0)} cm',
    pass: !forced && stop != null && stop <= Thresholds.stopMaxSpreadM,
    value: stop == null || stop.isInfinite ? null : stop,
  ));

  criteria.add(_boxCriterion(trace, duration));
  criteria.add(_tiltCriterion(trace, Thresholds.fallTiltDeg, id: 'no_fall', label: 'Denge korundu (|eğim|)'));

  return Evaluation(
    pass: !criteria.any((c) => c.failed),
    criteria: criteria,
    measurements: {
      'reactions': _reactions(trace),
    },
  );
}

EndReason? _autoEndLinearMove(TestTrace trace, Duration now) {
  final fail = _commonFailure(trace, now, markerLossEnds: false);
  if (fail != null) return fail;
  if (now >= Thresholds.guidanceTimeout) return EndReason.timeout;
  final start = _baselinePose(trace);
  final cur = _medianPose(_posesIn(trace, now - Thresholds.balanceMedianWindow, now));
  if (start == null || cur == null || _dist(start, cur) < Thresholds.guidanceMovedM) return null;
  final spread = _stopSpread(trace, now);
  if (spread != null && spread <= Thresholds.stopMaxSpreadM) return EndReason.robotStopped;
  return null;
}

/// Otomatik sürüş için: robotun başlangıç yönü boyunca şu ana kadar gittiği
/// yol (m, + = ileri). Son kısa penceredeki pozların medyanıyla; ölçülemezse null.
double? travelledAlongStart(TestTrace trace, Duration now) {
  final start = _baselinePose(trace);
  final cur = _medianPose(_posesIn(trace, now - Thresholds.balanceMedianWindow, now));
  if (start == null || cur == null) return null;
  return _along(start, cur.x - start.x, cur.y - start.y);
}

/// Başlangıç konumu ölçüldü mü (otomatik sürüş komutu bundan sonra gönderilir).
bool hasBaseline(TestTrace trace, Duration now) {
  for (final s in trace.poses) {
    if (s.hasPose) return now - s.t >= Thresholds.balanceBaselineWindow;
  }
  return false;
}

// =============================================================================
// Ö1.4: +10° ve −10° başlangıç eğiminden 10 s içinde toparlanma

/// Bir yöndeki toparlanma denemesi.
class TiltAttempt {
  const TiltAttempt({required this.sign, required this.release, required this.peakDeg, this.recovery, this.fell = false});

  /// +1 ya da −1.
  final int sign;

  /// Eğik tutulan son telemetri paketinin anı (bırakılma).
  final Duration release;
  final double peakDeg;

  /// Bırakılmadan dengeye kadar geçen süre; toparlanmadıysa null.
  final Duration? recovery;
  final bool fell;

  bool get pass => !fell && recovery != null && recovery! <= Thresholds.tiltRecoveryMax;

  Map<String, Object?> toJson() => {
        'sign': sign,
        'release_s': secondsOf(release),
        'peak_deg': peakDeg,
        'recovery_s': recovery == null ? null : secondsOf(recovery!),
        'fell': fell,
      };
}

/// Telemetriden ±10° denemelerini çıkarır: her yön için ilk deneme.
///
/// Robot [Thresholds.tiltStartDeg] ve üstüne eğik tutulur, bırakılır; |eğim|
/// [Thresholds.tiltRecoveredPackets] ardışık pakette [Thresholds.tiltRecoveredDeg]
/// altında kalınca toparlanmış sayılır. Bir denemenin toparlanması sürerken
/// karşı yöne aşma (overshoot) yeni deneme sayılmaz.
Map<int, TiltAttempt> tiltAttempts(TestTrace trace, Duration now) {
  final tel = trace.telemetry;
  final out = <int, TiltAttempt>{};
  var i = 0;
  while (i < tel.length && out.length < 2) {
    final tilt = tel[i].tiltDeg;
    final sign = tilt >= Thresholds.tiltStartDeg
        ? 1
        : tilt <= -Thresholds.tiltStartDeg
            ? -1
            : 0;
    if (sign == 0 || out.containsKey(sign)) {
      i++;
      continue;
    }
    // Eğik tutulan bölümün sonu = bırakılma.
    var j = i;
    var peak = tilt.abs();
    while (j + 1 < tel.length && sign * tel[j + 1].tiltDeg >= Thresholds.tiltStartDeg) {
      j++;
      peak = math.max(peak, tel[j].tiltDeg.abs());
    }
    final release = tel[j].t;
    if (j == tel.length - 1) {
      // Hâlâ eğik tutuluyor ya da yeni bırakıldı: sonuç henüz yok.
      if (now - release > Thresholds.tiltRecoveryMax) {
        out[sign] = TiltAttempt(sign: sign, release: release, peakDeg: peak);
      }
      break;
    }
    Duration? recovery;
    var fell = false;
    var k = j + 1;
    var run = 0;
    for (; k < tel.length; k++) {
      final a = tel[k].tiltDeg.abs();
      if (a > Thresholds.fallTiltDeg) {
        fell = true;
        break;
      }
      if (a <= Thresholds.tiltRecoveredDeg) {
        run++;
        if (run >= Thresholds.tiltRecoveredPackets) {
          recovery = tel[k - run + 1].t - release;
          break;
        }
      } else {
        run = 0;
      }
    }
    if (recovery == null && !fell && now - release <= Thresholds.tiltRecoveryMax + const Duration(seconds: 2)) {
      break; // henüz karar verilemez
    }
    out[sign] = TiltAttempt(sign: sign, release: release, peakDeg: peak, recovery: recovery, fell: fell);
    i = k + 1;
  }
  return out;
}

Evaluation evaluateTiltRecovery(TestTrace trace, Duration duration) {
  final attempts = tiltAttempts(trace, duration + const Duration(days: 1));
  final criteria = <Criterion>[];
  for (final sign in const [1, -1]) {
    final a = attempts[sign];
    final name = sign > 0 ? '+10°' : '−10°';
    criteria.add(Criterion(
      id: sign > 0 ? 'recovery_plus' : 'recovery_minus',
      label: '$name eğimden toparlanma',
      measured: a == null
          ? 'robot ${sign > 0 ? '+' : '−'}${_f(Thresholds.tiltStartDeg, 0)}°\'ye eğilmedi'
          : a.fell
              ? 'düştü'
              : a.recovery == null
                  ? 'toparlanmadı (tepe ${_f(a.peakDeg, 1)}°)'
                  : '${_f(secondsOf(a.recovery!), 1)} s (tepe ${_f(a.peakDeg, 1)}°)',
      threshold: '≤ ${_f(secondsOf(Thresholds.tiltRecoveryMax), 0)} s',
      pass: a != null && a.pass,
      value: a?.recovery == null ? null : secondsOf(a!.recovery!),
    ));
  }
  criteria.add(_tiltCriterion(trace, Thresholds.fallTiltDeg, id: 'no_fall', label: 'Düşme yok (|eğim|)'));
  criteria.add(_boxCriterion(trace, duration, lenientLoss: true));
  return Evaluation(
    pass: !criteria.any((c) => c.failed),
    criteria: criteria,
    measurements: {
      'attempts': [for (final a in attempts.values) a.toJson()],
    },
  );
}

EndReason? _autoEndTiltRecovery(TestTrace trace, Duration now) {
  if (trace.telemetry.any((s) => s.tiltDeg.abs() > Thresholds.fallTiltDeg)) return EndReason.fall;
  if (now >= Thresholds.tiltTestTimeout) return EndReason.timeout;
  if (tiltAttempts(trace, now).length == 2) return EndReason.recovered;
  return null;
}

// =============================================================================
// Ö2: eldiven komutu (ileri / geri / sola / sağa) + DUR

/// Ö2'de değerlendirilen komut ve ardından gelen DUR.
({CommandSample? command, CommandSample? stop}) _gloveCommands(TestTrace trace) {
  CommandSample? first, stop;
  for (final c in trace.commands) {
    if (!c.applied) continue;
    if (first == null) {
      if (c.isMotion) first = c;
    } else if (c.code == 0x00) {
      stop = c;
      break;
    }
  }
  return (command: first, stop: stop);
}

Evaluation evaluateGloveCommand(TestTrace trace, Duration duration) {
  final want = trace.task.commandCode!;
  final turn = want == 0x03 || want == 0x04;
  final wantLabel = _cmdLabel(want);
  final criteria = <Criterion>[];
  final (:command, :stop) = _gloveCommands(trace);

  // 1. Doğru komut, eldivenden.
  criteria.add(Criterion(
    id: 'command',
    label: 'Komut eldivenden geldi',
    measured: command == null ? 'komut yok' : '${command.label} · ${_sourceLabel(command.source)}',
    threshold: '$wantLabel · Eldiven',
    pass: command != null && command.code == want && command.source == 'glove',
  ));

  // 2. 2 s içinde fiziksel tepki.
  final reaction = command == null ? null : reactionTime(trace, command.t);
  criteria.add(Criterion(
    id: 'reaction',
    label: 'Komut → hareket süresi',
    measured: command == null
        ? '—'
        : reaction == null
            ? 'hareket yok'
            : '${_f(secondsOf(reaction), 2)} s',
    threshold: '< ${_f(secondsOf(Thresholds.maxReaction), 0)} s',
    pass: reaction != null && reaction < Thresholds.maxReaction,
    value: reaction == null ? null : secondsOf(reaction),
  ));

  // 3. Hareket yönü. Mesafe ve dönüş açısı ölçülmez.
  final base = command == null
      ? null
      : _medianPose(_posesIn(trace, command.t - Thresholds.commandBaselineWindow, command.t)) ??
          _lastPoseBefore(trace, command.t) ??
          _baselinePose(trace);
  final end = _medianPose(_posesIn(trace, duration - Thresholds.afterStopWindow, duration)) ??
      _lastPose(trace);
  final moved = base == null || end == null
      ? null
      : turn
          ? _turnedDeg(trace, base, command!.t, duration)
          : _along(base, end.x - base.x, end.y - base.y);
  final min = turn ? Thresholds.guidanceMovedYawDeg : Thresholds.guidanceMovedM;
  final (positive, negative) = turn ? ('Sola', 'Sağa') : ('İleri', 'Geri');
  final wantPositive = want == 0x01 || want == 0x03;
  criteria.add(Criterion(
    id: 'direction',
    label: turn ? 'Dönüş yönü' : 'Hareket yönü',
    measured: _moveText(moved, positive, negative, min),
    threshold: wantPositive ? positive : negative,
    pass: moved != null && (wantPositive ? moved : -moved) >= min,
  ));
  criteria.add(Criterion.notMeasured(
    id: 'amount',
    label: turn ? 'Dönüş açısı' : 'Mesafe',
    measured: 'ölçülmedi',
    threshold: turn ? 'hedef ~90°' : 'hedef ~0,5 m',
  ));

  // 4. DUR (eldivenden) ve hareketin zamanında bitmesi.
  final spread = _windowSpread(trace, duration - Thresholds.afterStopWindow, duration);
  final settled = command == null || end == null ? null : _settledAt(trace, end, command.t);
  final limit = command == null || stop == null ? null : _settleLimit(command, stop);
  final late = settled != null && limit != null && settled > limit;
  criteria.add(Criterion(
    id: 'stop',
    label: 'DUR geldi ve robot durdu',
    measured: stop == null
        ? 'DUR gelmedi'
        : stop.source != 'glove'
            ? 'DUR ${_sourceLabel(stop.source).toLowerCase()} ile'
            : spread == null
                ? 'ölçülemedi'
                : spread.isInfinite
                    ? 'dönmeye devam etti'
                    : late
                        ? 'geç durdu (komuttan ${_f(secondsOf(settled - command!.t), 1)} s sonra)'
                        : 'oynama ${_f(spread * 100, 1)} cm',
    threshold: 'eldivenden DUR, komuttan sonra ${_f(secondsOf(Thresholds.commandMotionMax), 0)} s içinde durma',
    pass: stop != null &&
        stop.source == 'glove' &&
        spread != null &&
        spread <= Thresholds.stopMaxSpreadM &&
        settled != null &&
        !late,
    value: spread == null || spread.isInfinite ? null : spread,
  ));

  // 5. Denge ve kutu.
  criteria.add(_tiltCriterion(trace, Thresholds.fallTiltDeg, id: 'no_fall', label: 'Denge korundu (|eğim|)'));
  criteria.add(_boxCriterion(trace, duration));

  return Evaluation(
    pass: !criteria.any((c) => c.failed),
    criteria: criteria,
    measurements: {
      'expected_command': wantLabel,
      'reactions': _reactions(trace),
    },
  );
}

EndReason? _autoEndGloveCommand(TestTrace trace, Duration now) {
  final fail = _commonFailure(trace, now, markerLossEnds: false);
  if (fail != null) return fail;
  if (now >= Thresholds.commandTestTimeout) return EndReason.timeout;
  final (:command, :stop) = _gloveCommands(trace);
  if (command == null || stop == null) return null;
  // DUR, el düzelince robot hareketini bitirmeden gelir: robotun önce yol
  // alması (ya da dönmesi), sonra durması beklenir.
  if (now - stop.t < Thresholds.afterStopWindow) return null;
  final giveUp = now > _settleLimit(command, stop) + Thresholds.afterStopWindow;
  final base = _medianPose(_posesIn(trace, command.t - Thresholds.commandBaselineWindow, command.t)) ??
      _lastPoseBefore(trace, command.t);
  final cur = _medianPose(_posesIn(trace, now - Thresholds.balanceMedianWindow, now));
  final moved = base != null &&
      cur != null &&
      (_dist(base, cur) >= Thresholds.guidanceMovedM ||
          _turnedDeg(trace, base, command.t, now).abs() >= Thresholds.guidanceMovedYawDeg);
  if (moved) {
    final spread = _windowSpread(trace, now - Thresholds.afterStopWindow, now);
    if (spread != null && spread <= Thresholds.stopMaxSpreadM) return EndReason.robotStopped;
  }
  return giveUp ? EndReason.timeout : null;
}

/// [from]–[to] arasında robotun döndüğü yön ve miktar (°, + = sola). Kareden
/// kareye toplanır; bu yüzden 180°'yi aşan dönüşte de yön doğru kalır.
double _turnedDeg(TestTrace trace, _P base, Duration from, Duration to) {
  var sum = 0.0, last = base.yaw;
  for (final s in trace.poses) {
    if (!s.hasPose || s.t <= from || s.t > to) continue;
    sum += _wrap(s.yaw! - last);
    last = s.yaw!;
  }
  return sum * 180 / math.pi;
}

/// Yön kriterinin metni: miktar yazılmaz.
String _moveText(double? v, String positive, String negative, double min) => v == null
    ? 'ölçülemedi'
    : v.abs() < min
        ? 'hareket yok'
        : v > 0
            ? positive
            : negative;

/// Hareketin en geç bitmesi gereken an.
Duration _settleLimit(CommandSample command, CommandSample stop) {
  final a = command.t + Thresholds.commandMotionMax, b = stop.t + Thresholds.maxReaction;
  return a > b ? a : b;
}

/// Robotun son konumuna yerleştiği an: bundan sonra [end]'den uzaklaşmadı
/// (tek karelik sıçrama sayılmaz). Komuttan sonra poz yoksa null.
Duration? _settledAt(TestTrace trace, _P end, Duration from) {
  Duration? settled;
  var prevAway = false;
  for (final s in trace.poses) {
    if (!s.hasPose || s.t <= from) continue;
    settled ??= s.t;
    final away = _dist(_P(s.x!, s.y!, s.yaw!), end) > Thresholds.stopMaxSpreadM ||
        _wrap(s.yaw! - end.yaw).abs() * 180 / math.pi > Thresholds.stopMaxYawSpreadDeg;
    if (away && prevAway) settled = s.t;
    prevAway = away;
  }
  return settled;
}

String _cmdLabel(int code) => switch (code) {
      0x00 => 'DUR',
      0x01 => 'İLERİ',
      0x02 => 'GERİ',
      0x03 => 'SOLA DÖN',
      0x04 => 'SAĞA DÖN',
      _ => '0x${code.toRadixString(16)}',
    };

String _sourceLabel(String s) => switch (s) {
      'glove' => 'Eldiven',
      'phone' => 'Telefon',
      _ => 'Bilinmiyor',
    };

/// Bütün hareket komutları ve ölçülen tepki süreleri (rapor için).
List<Map<String, Object?>> _reactions(TestTrace trace) => [
      for (final c in trace.commands)
        if (c.applied)
          () {
            final r = c.isMotion ? reactionTime(trace, c.t) : null;
            return {
              't': secondsOf(c.t),
              'command': c.label,
              'source': c.source,
              'glove_latency_ms': c.gloveLatencyMs,
              'reaction_s': r == null ? null : secondsOf(r),
              'end_to_end_s': r == null || c.gloveLatencyMs == null ? null : secondsOf(r) + c.gloveLatencyMs! / 1000,
            };
          }(),
    ];

double _along(_P start, double dx, double dy) => dx * -math.sin(start.yaw) + dy * math.cos(start.yaw);

String _spreadText(double? spread) => spread == null
    ? 'ölçülemedi'
    : spread.isInfinite
        ? 'robot dönüyor'
        : 'oynama ${_f(spread * 100, 1)} cm';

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
// Ö3: istasyon ışığı

/// Doğrulanmış ışık durumları, sırayla (ardışık iki durum hep farklı renktedir).
List<LightSample> chargePhases(TestTrace trace) {
  final out = <LightSample>[];
  LightSample? since;
  var last = Duration.zero;
  for (final s in trace.lights) {
    if (s.light == ChargeLight.none) continue;
    if (since == null || s.light != since.light || s.t - last > Thresholds.lightMaxGap) since = s;
    last = s.t;
    if (s.t - since.t >= Thresholds.lightConfirm && (out.isEmpty || out.last.light != s.light)) out.add(since);
  }
  return out;
}

/// Son durum kırmızıysa ne zamandır sürdüğü (son görülen kareye kadar).
Duration _chargeHeld(TestTrace trace, List<LightSample> phases) =>
    phases.isEmpty || phases.last.light != ChargeLight.red ? Duration.zero : trace.lights.last.t - phases.last.t;

Criterion _holdCriterion(TestTrace trace, List<LightSample> phases) {
  final held = _chargeHeld(trace, phases);
  return Criterion(
    id: 'charge_hold',
    label: 'Şarj sürüyor',
    measured: '${_f(secondsOf(held), 1)} s',
    threshold: '≥ ${_f(secondsOf(Thresholds.chargeHold), 0)} s',
    pass: held >= Thresholds.chargeHold,
    value: secondsOf(held),
  );
}

/// Robotu istasyona kimin ya da neyin getirdiğini kamera ışıktan anlayamaz.
const _autonomousDocking = Criterion.notMeasured(
  id: 'autonomous_docking',
  label: 'Otonom yerleşme',
  measured: 'ölçülmedi',
  threshold: 'insan müdahalesi olmadan',
);

String _atText(Duration? t, String none) => t == null ? none : '${_f(secondsOf(t), 1)}. saniyede';

Evaluation evaluateChargeStart(TestTrace trace, Duration duration) {
  final phases = chargePhases(trace);
  final idle = phases.isNotEmpty && phases.first.light == ChargeLight.blue;
  final start = idle && phases.length > 1 ? phases[1].t : null;
  final criteria = [
    Criterion(
      id: 'idle_first',
      label: 'Başta şarj yok (mavi)',
      measured: phases.isEmpty ? 'ışık görülmedi' : (idle ? 'mavi' : 'kırmızı'),
      threshold: 'mavi',
      pass: idle,
    ),
    Criterion(
      id: 'charge_start',
      label: 'Şarj başladı (kırmızı)',
      measured: _atText(start, 'başlamadı'),
      threshold: 'mavi → kırmızı',
      pass: start != null,
      value: start == null ? null : secondsOf(start),
    ),
    _holdCriterion(trace, phases),
    const Criterion.notMeasured(
      id: 'dock_to_charge',
      label: 'Yerleşme → şarj süresi',
      measured: 'ölçülmedi',
      threshold: '≤ 5 s',
    ),
    _autonomousDocking,
  ];
  return Evaluation(pass: !criteria.any((c) => c.failed), criteria: criteria);
}

Evaluation evaluateReconnect(TestTrace trace, Duration duration) {
  final phases = chargePhases(trace);
  final charged = phases.isNotEmpty && phases.first.light == ChargeLight.red;
  final off = charged && phases.length > 1 ? phases[1].t : null;
  final on = charged && phases.length > 2 ? phases[2].t : null;
  final criteria = [
    Criterion(
      id: 'charging_first',
      label: 'Başta şarj oluyor (kırmızı)',
      measured: phases.isEmpty ? 'ışık görülmedi' : (charged ? 'kırmızı' : 'mavi'),
      threshold: 'kırmızı',
      pass: charged,
    ),
    Criterion(
      id: 'light_off',
      label: 'Çekilince söndü',
      measured: _atText(off, 'sönmedi'),
      threshold: 'kırmızı → mavi',
      pass: off != null,
      value: off == null ? null : secondsOf(off),
    ),
    Criterion(
      id: 'light_on',
      label: 'Yeniden yandı',
      measured: _atText(on, 'yanmadı'),
      threshold: 'mavi → kırmızı',
      pass: on != null,
      value: on == null ? null : secondsOf(on),
    ),
    _holdCriterion(trace, phases),
    const Criterion.notMeasured(
      id: 'light_times',
      label: 'Sönme ve yanma süresi',
      measured: 'ölçülmedi',
      threshold: '≤ 2 s / ≤ 5 s',
    ),
  ];
  return Evaluation(pass: !criteria.any((c) => c.failed), criteria: criteria);
}

EndReason? _autoEndCharge(TestTrace trace, Duration now) {
  final phases = chargePhases(trace);
  final want = trace.task == SubTest.o3Reconnect ? 3 : 2;
  if (phases.length >= want && _chargeHeld(trace, phases) >= Thresholds.chargeHold) return EndReason.chargeConfirmed;
  return now >= Thresholds.chargeTestTimeout ? EndReason.timeout : null;
}

// =============================================================================
// Ö5: bütünleşik görev

/// Görevin [now] anına kadarki ilerleyişi.
///
/// Hedefte bekleme komutlardan bulunur: bir eldiven hareketinin bitmiş
/// sayılmasından sonra, yeni hareket komutu ya da şarj gelene kadar geçen süre.
({List<CommandSample> glove, bool phone, Duration wait, Duration? charge}) missionProgress(
  TestTrace trace,
  Duration now,
) {
  final moves = [for (final c in trace.commands) if (c.applied && c.isMotion) c];
  final glove = [for (final c in moves) if (c.source == 'glove') c];
  Duration? charge;
  if (glove.isNotEmpty) {
    for (final p in chargePhases(trace)) {
      if (p.light == ChargeLight.red && p.t > glove.first.t) {
        charge = p.t;
        break;
      }
    }
  }
  var wait = Duration.zero;
  for (final c in glove) {
    var end = charge ?? now;
    for (final m in moves) {
      if (m.t > c.t && m.t < end) end = m.t;
    }
    final w = end - c.t - Thresholds.missionMoveTime;
    if (w > wait) wait = w;
  }
  return (glove: glove, phone: moves.length != glove.length, wait: wait, charge: charge);
}

Evaluation evaluateMission(TestTrace trace, Duration duration) {
  final p = missionProgress(trace, duration);
  final phases = chargePhases(trace);
  final criteria = [
    Criterion(
      id: 'glove_moves',
      label: 'Eldivenle yönlendirme',
      measured: p.phone ? 'telefondan da komut geldi' : '${p.glove.length} komut',
      threshold: 'yalnız eldiven, en az 1 komut',
      pass: p.glove.isNotEmpty && !p.phone,
      value: p.glove.length,
    ),
    Criterion(
      id: 'target_wait',
      label: 'Hedefte bekleme',
      measured: '${_f(secondsOf(p.wait), 1)} s',
      threshold: '≥ ${_f(secondsOf(Thresholds.missionWait), 0)} s',
      pass: p.wait >= Thresholds.missionWait,
      value: secondsOf(p.wait),
    ),
    Criterion(
      id: 'charge_start',
      label: 'Şarj başladı (kırmızı)',
      measured: _atText(p.charge, 'başlamadı'),
      threshold: 'görev sonunda kırmızı',
      pass: p.charge != null,
      value: p.charge == null ? null : secondsOf(p.charge!),
    ),
    _holdCriterion(trace, phases),
    _boxCriterion(trace, duration),
    _tiltCriterion(trace, Thresholds.fallTiltDeg, id: 'no_fall', label: 'Denge korundu (|eğim|)'),
    _autonomousDocking,
  ];
  return Evaluation(
    pass: !criteria.any((c) => c.failed),
    criteria: criteria,
    measurements: {'glove_commands': p.glove.length},
  );
}

EndReason? _autoEndMission(TestTrace trace, Duration now) {
  final fail = _commonFailure(trace, now, markerLossEnds: false);
  if (fail != null) return fail;
  if (missionProgress(trace, now).charge != null &&
      _chargeHeld(trace, chargePhases(trace)) >= Thresholds.chargeHold) {
    return EndReason.chargeConfirmed;
  }
  return now >= Thresholds.missionTimeout ? EndReason.timeout : null;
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

/// [lenientLoss]: kutu marker'ının kısa kayıpları sayılmaz (Ö1.4'te robot elle
/// eğilirken el marker'ı örtebilir); yalnız kayma ve testin sonunda kutunun
/// görünmesi aranır.
Criterion _boxCriterion(TestTrace trace, Duration duration, {bool lenientLoss = false}) {
  final box = _BoxCheck(trace);
  final base = box.baseline;
  if (base == null) {
    // Kutu marker'ı zorunlu değil. Uygulama kutuyu göremiyorsa "geçti" demez.
    return const Criterion.notMeasured(
      id: 'box_on_robot',
      label: 'Kutu robot üzerinde',
      measured: 'ölçülmedi',
      threshold: 'kutu düşmemeli',
    );
  }
  var maxShift = 0.0;
  for (final s in trace.poses) {
    if (!s.hasBox || s.t > duration) continue;
    final m = box.medianAt(s.t);
    if (m != null) maxShift = math.max(maxShift, m.distanceTo(base));
  }
  final loss = lenientLoss ? box.lossStreak(duration) : box.longestLoss(duration);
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
double? _stopSpread(TestTrace trace, Duration end) =>
    _windowSpread(trace, end - Thresholds.guidanceFinalStop, end, minFrames: 4);

/// [lo, end] penceresinde robotun medyandan en büyük uzaklığı (m); dönüyorsa sonsuz.
double? _windowSpread(TestTrace trace, Duration lo, Duration end, {int minFrames = 3}) {
  if (lo < Duration.zero) return null;
  final w = _posesIn(trace, lo, end);
  if (w.length < minFrames) return null;
  // Pencerenin başı ve sonu kapsanmalı (kayıp kare durma sayılmaz).
  const slack = Duration(milliseconds: 400);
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
