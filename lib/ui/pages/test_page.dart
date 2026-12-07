import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../ble/robot_link.dart';
import '../../test_engine/evaluators.dart';
import '../../test_engine/test_runner.dart';
import '../../test_engine/test_trace.dart';
import '../../test_engine/thresholds.dart';
import '../../vision/camera_session.dart';
import '../../vision/motion_analyzer.dart';
import '../../vision/vision_config.dart';
import '../theme.dart';
import '../widgets/camera_view.dart';
import '../widgets/result_view.dart';
import '../widgets/section_card.dart';
import '../widgets/status_bar.dart' show formatSigned;

/// 2. sekme: ölçüt (Ö1, Ö2) ve alt test seçimi, ön kontrol, kamera, sayaç,
/// Testi Başlat/Bitir ve sonuç (uygulama.md 5. bölüm, şartname 8. bölüm).
///
/// Bir oturum, bir ölçütün dört alt testidir; her alt test bir kez koşulur ve
/// geçti = 5 / kaldı = 0 olarak kaydedilir. Sonucu değiştiren kontrol yoktur.
class TestPage extends StatefulWidget {
  const TestPage({super.key, required this.runner, required this.camera, required this.link});

  final TestRunner runner;
  final CameraSession camera;
  final RobotLink link;

  @override
  State<TestPage> createState() => _TestPageState();
}

class _TestPageState extends State<TestPage> {
  TestGroup _group = TestGroup.o1;
  SubTest? _picked;

  TestRunner get _runner => widget.runner;

  /// Ö1.1 → Ö1.3 otomatik sırası: sonuç ekranından sonra geri sayım.
  static const _autoDelay = 5;
  Timer? _autoTimer;
  int _countdown = 0;
  SubTest? _autoNext;
  String? _countedFor;

  @override
  void initState() {
    super.initState();
    _runner.addListener(_onRunner);
  }

  @override
  void dispose() {
    _runner.removeListener(_onRunner);
    _autoTimer?.cancel();
    super.dispose();
  }

  /// Bir alt test bitince sıradaki otomatik alt testi geri sayımla başlatır.
  void _onRunner() {
    final rec = _runner.record;
    if (_runner.phase != RunPhase.done || rec == null || rec.testId == _countedFor) return;
    _countedFor = rec.testId;
    final last = _runner.trace?.task;
    if (!_runner.autoSequence || last == null || !last.autoSequence) return;
    final next = _runner.nextSubtest(last.group);
    if (next == null || !next.autoSequence) return;
    _autoNext = next;
    _countdown = _autoDelay;
    _autoTimer?.cancel();
    _autoTimer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) return t.cancel();
      setState(() => _countdown--);
      if (_countdown > 0) return;
      t.cancel();
      _autoTimer = null;
      _runner.dismissResult();
      final n = _autoNext!;
      _autoNext = null;
      if (_preflight().every((c) => c.$2)) {
        _start(n);
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Ön kontrol sağlanmadığı için ${n.code} otomatik başlatılmadı.')),
        );
      }
    });
    setState(() {});
  }

  void _cancelAuto() {
    _autoTimer?.cancel();
    _autoTimer = null;
    setState(() => _autoNext = null);
  }

  /// Seçili alt test: kullanıcı seçmediyse oturumdaki sıradaki.
  SubTest? get _selected {
    final p = _picked;
    if (p != null && p.group == _group && _runner.resultOf(_runner.sessionId(_group), p) == null) return p;
    return _runner.nextSubtest(_group);
  }

  /// Ön kontrol koşulları (5.2): (açıklama, sağlandı mı).
  List<(String, bool)> _preflight() {
    final v = widget.camera.vision;
    return [
      ('BLE bağlı ve son 2 s içinde telemetri geldi', widget.link.isConnected && !widget.link.isStale),
      ('Kamera açık ve robot marker\'ı (ID 0) görüntüde', widget.camera.isOpen && v.isVisible(VisionConfig.robotId)),
      ('İlaç kutusu marker\'ı (ID 1) görüntüde', v.isVisible(VisionConfig.boxId)),
      ('Kalibrasyon yapıldı', v.calibration != null),
      ('Zemin düzlemi kestirildi', v.tracker.plane.plane != null),
    ];
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([_runner, widget.camera, widget.camera.vision, widget.link]),
      builder: (context, _) {
        final phase = _runner.phase;
        final busy = _runner.running;
        final checks = _preflight();
        final ready = checks.every((c) => c.$2);
        final current = busy || phase == RunPhase.done ? _runner.trace?.task : _selected;
        if (current != null) _group = current.group;

        return ListView(
          padding: const EdgeInsets.all(16),
          children: [
            if (phase == RunPhase.done && _runner.result != null) ...[
              _ResultCard(runner: _runner),
              if (_autoNext != null) ...[
                const SizedBox(height: 8),
                Card(
                  color: YtuColors.goldLight,
                  child: ListTile(
                    leading: const Icon(Icons.timer_rounded, color: YtuColors.navy),
                    title: Text('$_countdown s sonra ${_autoNext!.code} · ${_autoNext!.title} başlıyor'),
                    trailing: TextButton(onPressed: _cancelAuto, child: const Text('Durdur')),
                  ),
                ),
              ],
              const SizedBox(height: 14),
            ],
            _groupCard(current, enabled: !busy && phase != RunPhase.done),
            const SizedBox(height: 14),
            CameraPreviewBox(
              camera: widget.camera,
              showReticle: !busy,
              topLeft: PreviewBadge(
                icon: Icons.fiber_manual_record,
                iconColor: widget.camera.recording ? Colors.redAccent : Colors.white38,
                text: widget.camera.recording ? 'REC' : 'Kayıt yok',
              ),
              bottom: _overlay(),
            ),
            const SizedBox(height: 14),
            _TimerCard(runner: _runner, task: current),
            if (busy && current == SubTest.o1TiltRecovery) ...[
              const SizedBox(height: 14),
              _TiltCard(runner: _runner, link: widget.link),
            ],
            if (busy && current != null && current != SubTest.o1Balance && current != SubTest.o1TiltRecovery) ...[
              const SizedBox(height: 14),
              _CommandsCard(runner: _runner),
            ],
            if (!busy && phase != RunPhase.done) ...[
              const SizedBox(height: 14),
              _PreflightCard(checks: checks),
            ],
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: busy ? null : () => showCalibrationDialog(context, widget.camera.vision),
                    icon: const Icon(Icons.tune_rounded),
                    label: const Text('Kalibrasyon'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: busy ? null : () => widget.camera.vision.tracker.reset(),
                    icon: const Icon(Icons.restart_alt_rounded),
                    label: const Text('Zemini Sıfırla'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: FilledButton.icon(
                    onPressed: !busy && phase != RunPhase.done && ready && current != null ? () => _start(current) : null,
                    icon: const Icon(Icons.play_arrow_rounded),
                    label: const Text('Testi Başlat'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: FilledButton.icon(
                    onPressed: phase == RunPhase.running ? () => _runner.finish() : null,
                    style: FilledButton.styleFrom(
                      backgroundColor: YtuColors.gold,
                      foregroundColor: YtuColors.navy,
                    ),
                    icon: const Icon(Icons.stop_rounded),
                    label: const Text('Testi Bitir'),
                  ),
                ),
              ],
            ),
            if (phase == RunPhase.starting || phase == RunPhase.saving) ...[
              const SizedBox(height: 12),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
                  const SizedBox(width: 10),
                  Text(phase == RunPhase.starting ? 'Video kaydı başlatılıyor…' : 'Değerlendiriliyor ve kaydediliyor…'),
                ],
              ),
            ],
          ],
        );
      },
    );
  }

  Future<void> _start(SubTest t) async {
    await _runner.start(task: t, link: widget.link, camera: widget.camera);
    final err = _runner.videoError;
    if (err != null && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('$err\nTest video olmadan sürüyor.')),
      );
    }
  }

  Future<void> _confirmNewSession() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('${_group.code} için yeni oturum'),
        content: const Text(
          'Dört alt test yeniden koşulabilir. Önceki oturumun kayıtları silinmez ve '
          'Kayıtlar sekmesinde olduğu gibi kalır.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Vazgeç')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Yeni Oturum')),
        ],
      ),
    );
    if (ok == true) {
      _runner.newSession(_group);
      setState(() => _picked = null);
    }
  }

  Widget _overlay() {
    final v = widget.camera.vision;
    final d = v.decision;
    final trace = _runner.trace;
    String dist = '—';
    if (_runner.running && trace != null) {
      final m = liveDistanceM(trace);
      if (m != null) dist = '${m.toStringAsFixed(2)} m';
    }
    return Wrap(
      spacing: 6,
      runSpacing: 6,
      children: [
        PreviewBadge(icon: Icons.directions_run_rounded, text: 'Durum: ${d.state.label}'),
        PreviewBadge(icon: Icons.explore_rounded, text: 'Yön: ${d.direction == MotionDirection.none ? '—' : d.direction.label}'),
        PreviewBadge(icon: Icons.straighten_rounded, text: dist),
      ],
    );
  }

  Widget _groupCard(SubTest? current, {required bool enabled}) {
    final session = _runner.sessionId(_group);
    var score = 0;
    var done = 0;
    for (final t in _group.subtests) {
      final r = _runner.resultOf(session, t);
      if (r != null) {
        done++;
        score += r.points;
      }
    }
    return SectionCard(
      title: 'Ölçüt ve Alt Test',
      icon: Icons.assignment_rounded,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final g in TestGroup.values)
                ChoiceChip(
                  selected: g == _group,
                  showCheckmark: false,
                  label: Text('${g.code} · ${g.title}${g.implemented ? '' : ' (yakında)'}'),
                  onSelected: enabled && g.implemented
                      ? (_) => setState(() {
                            _group = g;
                            _picked = null;
                          })
                      : null,
                ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: Text(
                  'Oturum $session\n$done/4 alt test · puan $score/${4 * pointsPerSubtest}',
                  style: const TextStyle(fontSize: 12, color: YtuColors.textMuted, fontFeatures: tabularFigures),
                ),
              ),
              TextButton.icon(
                onPressed: enabled ? _confirmNewSession : null,
                icon: const Icon(Icons.add_rounded, size: 18),
                label: const Text('Yeni Oturum'),
              ),
            ],
          ),
          const SizedBox(height: 4),
          for (final t in _group.subtests) _subtestRow(t, session, current, enabled),
          if (_group == TestGroup.o1)
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              value: _runner.autoSequence,
              onChanged: (v) => setState(() => _runner.autoSequence = v),
              title: const Text('Ö1.1 → Ö1.3 otomatik sırayla koşulsun'),
              subtitle: const Text('Ö1.2 ve Ö1.3\'te robotu uygulama sürer; Ö1.4 elle eğme gerektirir.'),
            ),
          if (current != null) ...[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(color: YtuColors.goldLight, borderRadius: BorderRadius.circular(12)),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(Icons.flag_rounded, size: 18, color: YtuColors.navy),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '${current.code} · ${current.criteria}\n${_instructions(current)}',
                      style: const TextStyle(fontSize: 13, color: YtuColors.navy, height: 1.35),
                    ),
                  ),
                ],
              ),
            ),
          ] else ...[
            const SizedBox(height: 10),
            const Text(
              'Bu oturumun dört alt testi tamamlandı. Tekrar denemek için Yeni Oturum açın.',
              style: TextStyle(fontSize: 13, color: YtuColors.textMuted),
            ),
          ],
        ],
      ),
    );
  }

  Widget _subtestRow(SubTest t, String session, SubTest? current, bool enabled) {
    final r = _runner.resultOf(session, t);
    final selected = t == current;
    return InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: enabled && r == null ? () => setState(() => _picked = t) : null,
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 2),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          color: selected ? YtuColors.navy.withValues(alpha: 0.08) : null,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: selected ? YtuColors.navy : Colors.transparent),
        ),
        child: Row(
          children: [
            SizedBox(
              width: 44,
              child: Text(t.code, style: const TextStyle(fontWeight: FontWeight.w800, color: YtuColors.navy)),
            ),
            Expanded(child: Text(t.title, style: const TextStyle(fontSize: 14))),
            if (r != null)
              Row(mainAxisSize: MainAxisSize.min, children: [
                ResultBanner(pass: r.pass, compact: true),
                const SizedBox(width: 6),
                Text('${r.points}/$pointsPerSubtest', style: const TextStyle(fontFeatures: tabularFigures)),
              ])
            else
              Text(selected ? 'sıradaki' : 'bekliyor',
                  style: TextStyle(fontSize: 12, color: selected ? YtuColors.navy : YtuColors.textMuted)),
          ],
        ),
      ),
    );
  }

  static String _instructions(SubTest t) => switch (t) {
        SubTest.o1Balance => 'Robotu dengede ve kutuyla bırakın, Testi Başlat\'a basın. 30 s dolunca test biter.',
        SubTest.o1Forward || SubTest.o1Backward =>
          'Robotun ${t == SubTest.o1Forward ? 'önünde' : 'arkasında'} ~1,5 m boş alan bırakın. Uygulama robotu kendisi '
              '${t == SubTest.o1Forward ? 'İLERİ' : 'GERİ'} sürer, ~1 m\'de DUR gönderir; robot 3 s durunca test biter.',
        SubTest.o1TiltRecovery => 'Testi başlatın. Robotu ~+10° eğip ~2 s tutun ve bırakın; toparlanınca '
            '~−10° eğip ~2 s tutun ve bırakın. İki yön ölçülünce test biter.',
        _ => 'Testi başlatın, eldivenden ${_cmdName(t)} verin, robot hareketini yapınca eldivenden DUR verin. '
            'Robot durunca test biter.',
      };

  static String _cmdName(SubTest t) => switch (t) {
        SubTest.o2Forward => 'İLERİ',
        SubTest.o2Backward => 'GERİ',
        SubTest.o2Left => 'SOLA DÖN',
        _ => 'SAĞA DÖN',
      };
}

/// Test sırasında başlangıç konumundan anlık uzaklık (m).
double? liveDistanceM(TestTrace trace) {
  final poses = [for (final s in trace.poses) if (s.hasPose) s];
  if (poses.length < 2) return null;
  final a = poses.first, b = poses.last;
  return math.sqrt(math.pow(b.x! - a.x!, 2) + math.pow(b.y! - a.y!, 2));
}

String formatClock(Duration d) {
  final m = d.inMinutes.toString().padLeft(2, '0');
  final s = (d.inSeconds % 60).toString().padLeft(2, '0');
  final ds = (d.inMilliseconds % 1000) ~/ 100;
  return '$m:$s.$ds';
}

class _TimerCard extends StatelessWidget {
  const _TimerCard({required this.runner, required this.task});

  final TestRunner runner;
  final SubTest? task;

  @override
  Widget build(BuildContext context) {
    final elapsed = runner.elapsed;
    final running = runner.phase == RunPhase.running;
    String? hint;
    double? progress;
    if (running) {
      switch (task) {
        case SubTest.o1Balance:
          progress = (elapsed.inMilliseconds / Thresholds.balanceDuration.inMilliseconds).clamp(0, 1);
          hint = 'Hedef ${Thresholds.balanceDuration.inSeconds} s · süre dolunca test kendiliğinden biter';
        case SubTest.o1Forward || SubTest.o1Backward:
          hint = runner.autoDriveStatus ??
              'Robot yol alıp ${Thresholds.guidanceFinalStop.inSeconds} s durunca test kendiliğinden biter';
        case SubTest.o1TiltRecovery:
          hint = 'İki yönde de toparlanma ölçülünce test kendiliğinden biter';
        case null:
          break;
        default:
          hint = 'DUR\'dan sonra robot durunca test kendiliğinden biter';
      }
    }
    return Card(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 16),
        child: Column(
          children: [
            const Text(
              'TEST SÜRESİ',
              style: TextStyle(fontSize: 12, letterSpacing: 1.2, fontWeight: FontWeight.w700, color: YtuColors.textMuted),
            ),
            const SizedBox(height: 4),
            Text(
              formatClock(elapsed),
              style: const TextStyle(
                fontSize: 52,
                fontWeight: FontWeight.w800,
                color: YtuColors.navy,
                fontFeatures: tabularFigures,
              ),
            ),
            if (progress != null)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: LinearProgressIndicator(value: progress, color: YtuColors.gold, minHeight: 6),
              )
            else
              Container(
                height: 3,
                width: 64,
                decoration: BoxDecoration(color: YtuColors.gold, borderRadius: BorderRadius.circular(2)),
              ),
            if (hint != null) ...[
              const SizedBox(height: 6),
              Text(hint, textAlign: TextAlign.center, style: const TextStyle(fontSize: 12, color: YtuColors.textMuted)),
            ],
          ],
        ),
      ),
    );
  }
}

/// Ö1.4 sırasında canlı eğim ve iki yöndeki toparlanma durumu.
class _TiltCard extends StatelessWidget {
  const _TiltCard({required this.runner, required this.link});

  final TestRunner runner;
  final RobotLink link;

  @override
  Widget build(BuildContext context) {
    final trace = runner.trace;
    final attempts = trace == null ? const <int, TiltAttempt>{} : tiltAttempts(trace, runner.elapsed);
    Widget row(int sign) {
      final a = attempts[sign];
      final name = sign > 0 ? '+10°' : '−10°';
      final String text;
      final Color color;
      if (a == null) {
        text = 'bekleniyor';
        color = YtuColors.textMuted;
      } else if (a.pass) {
        text = 'toparlandı · ${(a.recovery!.inMilliseconds / 1000).toStringAsFixed(1)} s';
        color = YtuColors.ok;
      } else {
        text = a.fell ? 'düştü' : 'toparlanamadı';
        color = YtuColors.danger;
      }
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Row(children: [
          SizedBox(width: 50, child: Text(name, style: const TextStyle(fontWeight: FontWeight.w800))),
          Expanded(child: Text(text, style: TextStyle(color: color, fontWeight: FontWeight.w600))),
        ]),
      );
    }

    return SectionCard(
      title: 'Toparlanma',
      subtitle: 'Anlık eğim ${formatSigned(link.tiltDeg)}° (1 Hz telemetri)',
      icon: Icons.screen_rotation_alt_rounded,
      child: Column(children: [row(1), row(-1)]),
    );
  }
}

/// Test sırasında gelen komutlar ve ölçülen tepki süreleri.
class _CommandsCard extends StatelessWidget {
  const _CommandsCard({required this.runner});

  final TestRunner runner;

  @override
  Widget build(BuildContext context) {
    final trace = runner.trace;
    final cmds = trace == null ? const <CommandSample>[] : trace.commands;
    return SectionCard(
      title: 'Komutlar',
      subtitle: 'Komut geldikten sonra robot ${Thresholds.maxReaction.inSeconds} s içinde harekete geçmeli',
      icon: Icons.sensors_rounded,
      child: cmds.isEmpty
          ? const Padding(
              padding: EdgeInsets.symmetric(vertical: 6),
              child: Text('Henüz komut gelmedi. Eldivenden komut verin.',
                  style: TextStyle(color: YtuColors.textMuted)),
            )
          : Column(
              children: [
                for (final c in cmds.reversed.take(6))
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 3),
                    child: Row(
                      children: [
                        Text(formatClock(c.t), style: const TextStyle(fontFeatures: tabularFigures, fontSize: 13)),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            '${c.label} · ${c.source == 'glove' ? 'Eldiven' : c.source == 'phone' ? 'Telefon' : '?'}',
                            style: const TextStyle(fontWeight: FontWeight.w600),
                          ),
                        ),
                        _reaction(trace!, c),
                      ],
                    ),
                  ),
              ],
            ),
    );
  }

  Widget _reaction(TestTrace trace, CommandSample c) {
    if (!c.isMotion) return const SizedBox.shrink();
    final r = reactionTime(trace, c.t);
    final late = runner.elapsed - c.t > Thresholds.maxReaction;
    if (r == null) {
      return Text(late ? 'hareket yok' : 'bekleniyor…',
          style: TextStyle(fontSize: 13, color: late ? YtuColors.danger : YtuColors.textMuted));
    }
    final ok = r < Thresholds.maxReaction;
    return Text(
      '${(r.inMilliseconds / 1000).toStringAsFixed(2)} s',
      style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: ok ? YtuColors.ok : YtuColors.danger),
    );
  }
}

class _PreflightCard extends StatelessWidget {
  const _PreflightCard({required this.checks});

  final List<(String, bool)> checks;

  @override
  Widget build(BuildContext context) {
    return SectionCard(
      title: 'Ön Kontrol',
      subtitle: 'Tüm koşullar sağlanınca test başlatılabilir',
      icon: Icons.checklist_rounded,
      child: Column(
        children: [
          for (final (text, ok) in checks)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(
                children: [
                  Icon(
                    ok ? Icons.check_circle_rounded : Icons.cancel_rounded,
                    size: 20,
                    color: ok ? YtuColors.ok : YtuColors.danger,
                  ),
                  const SizedBox(width: 10),
                  Expanded(child: Text(text, style: const TextStyle(fontSize: 14))),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// Test bitince gösterilen sonuç. Sonucu değiştiren hiçbir kontrol yoktur.
class _ResultCard extends StatelessWidget {
  const _ResultCard({required this.runner});

  final TestRunner runner;

  @override
  Widget build(BuildContext context) {
    final r = runner.result!;
    final t = runner.trace?.task;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ResultBanner(pass: r.pass),
            const SizedBox(height: 6),
            Text(
              '${t?.code} · ${t?.title} · puan ${r.pass ? pointsPerSubtest : 0}/$pointsPerSubtest',
              textAlign: TextAlign.center,
              style: const TextStyle(fontWeight: FontWeight.w800, color: YtuColors.navy),
            ),
            Text(
              '${(runner.elapsed.inMilliseconds / 1000).toStringAsFixed(1)} s · ${runner.endReason?.label ?? ''}',
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 13, color: YtuColors.textMuted),
            ),
            const SizedBox(height: 10),
            CriteriaTable(criteria: r.criteria),
            const SizedBox(height: 10),
            if (runner.record != null)
              Text(
                'Kayıt: ${runner.record!.testId}\nSonuç kalıcı olarak kaydedildi ve değiştirilemez.',
                style: const TextStyle(fontSize: 12, color: YtuColors.textMuted, fontFeatures: tabularFigures),
              ),
            if (runner.error != null)
              Text(runner.error!, style: const TextStyle(fontSize: 12, color: YtuColors.danger)),
            if (runner.videoError != null)
              Text(runner.videoError!, style: const TextStyle(fontSize: 12, color: YtuColors.warning)),
            const SizedBox(height: 10),
            FilledButton.icon(
              onPressed: runner.dismissResult,
              icon: const Icon(Icons.skip_next_rounded),
              label: const Text('Sonraki Alt Test'),
            ),
          ],
        ),
      ),
    );
  }
}
