import 'package:material_ui/material_ui.dart';
import 'package:video_player/video_player.dart';

import '../../records/record_store.dart';
import '../../test_engine/test_runner.dart';
import '../../test_engine/test_trace.dart';
import '../theme.dart';
import '../widgets/result_view.dart';
import '../widgets/ytu_logo.dart';

/// 3. sekme: test kayıtları (uygulama.md 8.3). Üstte şartname 8.1'deki
/// değerlendirme kayıt formu (her ölçütün son oturumu), altında oturumlar ve
/// alt test kayıtları. Kayıtlar yalnızca okunur; düzenleme, yeniden
/// değerlendirme ya da silme yoktur.
class RecordsPage extends StatelessWidget {
  const RecordsPage({super.key, required this.runner});

  final TestRunner runner;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: runner,
      builder: (context, _) {
        final records = runner.records;
        if (records.isEmpty) return _Empty(error: runner.recordsError);

        // Oturumlara göre grupla (en yeni oturum başta).
        final sessions = <String, List<RecordSummary>>{};
        final legacy = <RecordSummary>[];
        for (final r in records) {
          final id = r.sessionId;
          if (id == null || r.groupId == null) {
            legacy.add(r);
          } else {
            (sessions[id] ??= []).add(r);
          }
        }
        // Her ölçütün en son oturumu formda gösterilir.
        final latest = <TestGroup, String>{};
        for (final e in sessions.entries) {
          final g = TestGroup.fromId(e.value.first.groupId);
          if (g != null) latest.putIfAbsent(g, () => e.key);
        }

        return RefreshIndicator(
          onRefresh: runner.reloadRecords,
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              _FormCard(latest: latest, sessions: sessions),
              const SizedBox(height: 14),
              for (final e in sessions.entries) ...[
                _SessionCard(runner: runner, sessionId: e.key, records: e.value),
                const SizedBox(height: 10),
              ],
              if (legacy.isNotEmpty) ...[
                const Padding(
                  padding: EdgeInsets.fromLTRB(4, 8, 4, 6),
                  child: Text('Eski kayıtlar (oturumsuz)',
                      style: TextStyle(fontWeight: FontWeight.w700, color: YtuColors.textMuted)),
                ),
                for (final r in legacy) _RecordTile(runner: runner, record: r),
              ],
            ],
          ),
        );
      },
    );
  }
}

/// Oturumdaki alt testin ilk kaydı.
RecordSummary? _first(List<RecordSummary> records, int no) {
  RecordSummary? found;
  for (final r in records) {
    if (r.subtestNo == no) found = r; // liste en yeni başta
  }
  return found;
}

/// Şartname 8.1 değerlendirme kayıt formu: her ölçütün son oturumu.
class _FormCard extends StatelessWidget {
  const _FormCard({required this.latest, required this.sessions});

  final Map<TestGroup, String> latest;
  final Map<String, List<RecordSummary>> sessions;

  @override
  Widget build(BuildContext context) {
    var total = 0;
    final rows = <TableRow>[
      const TableRow(children: [
        _Cell('Ölçüt', header: true),
        _Cell('1', header: true),
        _Cell('2', header: true),
        _Cell('3', header: true),
        _Cell('4', header: true),
        _Cell('Toplam', header: true),
      ]),
    ];
    for (final g in TestGroup.values) {
      final id = latest[g];
      final recs = id == null ? const <RecordSummary>[] : sessions[id]!;
      var sum = 0;
      final cells = <Widget>[_Cell('${g.code} ${g.title.split(' ').first}', bold: true)];
      for (var no = 1; no <= 4; no++) {
        final r = _first(recs, no);
        sum += r?.points ?? 0;
        cells.add(_Cell(
          r == null ? '—' : '${r.points}/5',
          color: r == null ? YtuColors.textMuted : (r.pass ? YtuColors.ok : YtuColors.danger),
          bold: r != null,
        ));
      }
      total += sum;
      cells.add(_Cell(id == null ? '__/20' : '$sum/20', bold: true));
      rows.add(TableRow(children: cells));
    }
    rows.add(TableRow(children: [
      const _Cell('GENEL', bold: true),
      const _Cell(''),
      const _Cell(''),
      const _Cell(''),
      const _Cell(''),
      _Cell('$total/100', bold: true),
    ]));

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Değerlendirme kayıt formu',
                style: TextStyle(fontWeight: FontWeight.w800, color: YtuColors.navy, fontSize: 16)),
            const Text('Her ölçütün son oturumu · geçti = 5, kaldı = 0',
                style: TextStyle(fontSize: 12, color: YtuColors.textMuted)),
            const SizedBox(height: 10),
            Table(
              columnWidths: const {0: FlexColumnWidth(2.2), 5: FlexColumnWidth(1.4)},
              border: TableBorder.symmetric(inside: BorderSide(color: YtuColors.navy.withValues(alpha: 0.1))),
              children: rows,
            ),
          ],
        ),
      ),
    );
  }
}

class _Cell extends StatelessWidget {
  const _Cell(this.text, {this.header = false, this.bold = false, this.color});

  final String text;
  final bool header;
  final bool bold;
  final Color? color;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 7, horizontal: 4),
        child: Text(
          text,
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 12,
            fontWeight: header || bold ? FontWeight.w800 : FontWeight.w500,
            color: color ?? (header ? YtuColors.textMuted : YtuColors.navy),
            fontFeatures: tabularFigures,
          ),
        ),
      );
}

/// Bir oturumun dört alt testi ve puanı.
class _SessionCard extends StatelessWidget {
  const _SessionCard({required this.runner, required this.sessionId, required this.records});

  final TestRunner runner;
  final String sessionId;
  final List<RecordSummary> records;

  @override
  Widget build(BuildContext context) {
    final g = TestGroup.fromId(records.first.groupId);
    var sum = 0;
    for (var no = 1; no <= 4; no++) {
      sum += _first(records, no)?.points ?? 0;
    }
    final repeats = records.length - {for (final r in records) r.subtestNo}.length;
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(4, 10, 4, 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      '${g?.code ?? '?'} · ${g?.title ?? ''}',
                      style: const TextStyle(fontWeight: FontWeight.w800, color: YtuColors.navy),
                    ),
                  ),
                  Text('$sum/20',
                      style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 18, color: YtuColors.navy)),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Text(
                '$sessionId · ${_date(records.last.startedAt)}'
                '${repeats > 0 ? ' · $repeats tekrar (puana ilk deneme sayılır)' : ''}',
                style: const TextStyle(fontSize: 11, color: YtuColors.textMuted, fontFeatures: tabularFigures),
              ),
            ),
            for (final r in records.reversed) _RecordTile(runner: runner, record: r, dense: true),
          ],
        ),
      ),
    );
  }
}

class _RecordTile extends StatelessWidget {
  const _RecordTile({required this.runner, required this.record, this.dense = false});

  final TestRunner runner;
  final RecordSummary record;
  final bool dense;

  @override
  Widget build(BuildContext context) {
    final r = record;
    return ListTile(
      dense: dense,
      leading: CircleAvatar(
        radius: dense ? 18 : 20,
        backgroundColor: YtuColors.navy,
        child: Text(r.code,
            style: TextStyle(color: YtuColors.gold, fontWeight: FontWeight.w800, fontSize: dense ? 11 : 13)),
      ),
      title: Text(r.title, style: const TextStyle(fontWeight: FontWeight.w700)),
      subtitle: Text(
        r.error ?? '${_date(r.startedAt)} · ${r.durationS?.toStringAsFixed(1) ?? '?'} s',
        style: const TextStyle(fontFeatures: tabularFigures),
      ),
      trailing: r.report == null
          ? const Icon(Icons.error_rounded, color: YtuColors.danger)
          : Row(mainAxisSize: MainAxisSize.min, children: [
              ResultBanner(pass: r.pass, compact: true),
              const SizedBox(width: 6),
              Text('${r.points}/5', style: const TextStyle(fontWeight: FontWeight.w700)),
            ]),
      onTap: () async {
        final store = await runner.store;
        if (!context.mounted) return;
        Navigator.of(context).push(
          MaterialPageRoute<void>(builder: (_) => RecordDetailPage(store: store, record: r)),
        );
      },
    );
  }
}

String _date(DateTime? t) {
  if (t == null) return '?';
  String two(int v) => v.toString().padLeft(2, '0');
  return '${two(t.day)}.${two(t.month)}.${t.year} ${two(t.hour)}:${two(t.minute)}';
}

class _Empty extends StatelessWidget {
  const _Empty({this.error});

  final String? error;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Stack(
              alignment: Alignment.center,
              children: [
                const YtuLogo(size: 160, opacity: 0.12),
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: const BoxDecoration(color: YtuColors.navy, shape: BoxShape.circle),
                  child: const Icon(Icons.video_library_rounded, size: 36, color: YtuColors.gold),
                ),
              ],
            ),
            const SizedBox(height: 20),
            const Text(
              'Test yapılmadı',
              style: TextStyle(fontSize: 24, fontWeight: FontWeight.w800, color: YtuColors.navy),
            ),
            const SizedBox(height: 8),
            Text(
              error ??
                  'Tamamlanan testlerin videoları, ölçülen değerleri ve '
                      'GEÇTİ / KALDI sonuçları burada listelenecek.',
              textAlign: TextAlign.center,
              style: const TextStyle(color: YtuColors.textMuted, height: 1.4),
            ),
          ],
        ),
      ),
    );
  }
}

/// Bir kaydın ayrıntısı: video, sonuç, kriterler ve bütünlük doğrulaması.
class RecordDetailPage extends StatefulWidget {
  const RecordDetailPage({super.key, required this.store, required this.record});

  final RecordStore store;
  final RecordSummary record;

  @override
  State<RecordDetailPage> createState() => _RecordDetailPageState();
}

class _RecordDetailPageState extends State<RecordDetailPage> {
  RecordVerification? _verification;
  VideoPlayerController? _video;
  String? _videoError;

  @override
  void initState() {
    super.initState();
    widget.store.verify(widget.record.testId).then((v) {
      if (mounted) setState(() => _verification = v);
    });
    final f = widget.record.video;
    if (f != null) {
      final c = VideoPlayerController.file(f);
      _video = c;
      c.initialize().then((_) {
        if (mounted) setState(() {});
      }, onError: (Object e) {
        if (mounted) setState(() => _videoError = 'Video açılamadı: $e');
      });
    }
  }

  @override
  void dispose() {
    _video?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final r = widget.record;
    final report = r.report;
    final criteria = [
      for (final c in (report?['result']?['criteria'] as List? ?? const []))
        Criterion.fromJson((c as Map).cast<String, dynamic>()),
    ];
    final reactions = (report?['measurements']?['reactions'] as List?) ?? const [];
    final outages = (report?['ble_outages'] as List?) ?? const [];

    return Scaffold(
      appBar: AppBar(title: Text('${r.code} · ${r.title}')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          _integrity(),
          const SizedBox(height: 12),
          if (_video != null) ...[_player(), const SizedBox(height: 12)],
          if (report != null) ...[
            ResultBanner(pass: r.pass),
            const SizedBox(height: 6),
            Text(
              'Puan ${r.points}/5${r.sessionId == null ? '' : ' · oturum ${r.sessionId}'}',
              textAlign: TextAlign.center,
              style: const TextStyle(fontWeight: FontWeight.w800, color: YtuColors.navy),
            ),
            const SizedBox(height: 6),
            Text(
              '${_date(r.startedAt)} · ${r.durationS?.toStringAsFixed(1)} s · ${report['end_reason_label']}',
              style: const TextStyle(color: YtuColors.textMuted),
            ),
            const SizedBox(height: 10),
            Card(child: Padding(padding: const EdgeInsets.all(12), child: CriteriaTable(criteria: criteria))),
            if (reactions.isNotEmpty) ...[
              const SizedBox(height: 10),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('Komutlar ve tepki süreleri',
                          style: TextStyle(fontWeight: FontWeight.w700, color: YtuColors.navy)),
                      const SizedBox(height: 6),
                      for (final x in reactions.cast<Map>())
                        Text(
                          '${(x['t'] as num).toStringAsFixed(1)} s · ${x['command']} (${x['source']}) → '
                          '${x['reaction_s'] == null ? 'hareket yok' : '${(x['reaction_s'] as num).toStringAsFixed(2)} s'}'
                          '${x['glove_latency_ms'] == null ? '' : ' · eldiven ${x['glove_latency_ms']} ms'}',
                          style: const TextStyle(fontSize: 13, fontFeatures: tabularFigures),
                        ),
                    ],
                  ),
                ),
              ),
            ],
            const SizedBox(height: 10),
            Text(
              'BLE kopması: ${outages.length} · telefondan komut: '
              '${report['manual_command_used'] == true ? 'kullanıldı' : 'yok'}'
              '${report['link']?['simulated'] == true ? ' · SİMÜLASYON' : ''}',
              style: const TextStyle(fontSize: 12, color: YtuColors.textMuted),
            ),
            const SizedBox(height: 6),
            SelectableText(
              'Kayıt: ${r.testId}\nrecord_hash: ${report['record_hash']}',
              style: const TextStyle(fontSize: 11, color: YtuColors.textMuted, fontFeatures: tabularFigures),
            ),
          ],
        ],
      ),
    );
  }

  Widget _integrity() {
    final v = _verification;
    if (v == null) {
      return const Row(children: [
        SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
        SizedBox(width: 8),
        Text('Bütünlük doğrulanıyor…'),
      ]);
    }
    final color = v.ok ? YtuColors.ok : YtuColors.danger;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            v.ok ? '✓ bütünlük doğrulandı' : '✗ kayıt değiştirilmiş',
            style: TextStyle(color: color, fontWeight: FontWeight.w800, fontSize: 16),
          ),
          for (final p in v.problems) Text('• $p', style: TextStyle(color: color, fontSize: 13)),
        ],
      ),
    );
  }

  Widget _player() {
    final c = _video!;
    if (_videoError != null) return Text(_videoError!, style: const TextStyle(color: YtuColors.danger));
    if (!c.value.isInitialized) {
      return const AspectRatio(aspectRatio: 16 / 9, child: Center(child: CircularProgressIndicator()));
    }
    return Column(
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(14),
          child: AspectRatio(aspectRatio: c.value.aspectRatio, child: VideoPlayer(c)),
        ),
        VideoProgressIndicator(c, allowScrubbing: true, colors: const VideoProgressColors(playedColor: YtuColors.gold)),
        ValueListenableBuilder(
          valueListenable: c,
          builder: (context, value, _) => Row(
            children: [
              IconButton(
                onPressed: () => value.isPlaying ? c.pause() : c.play(),
                icon: Icon(value.isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded),
              ),
              Text(
                '${(value.position.inMilliseconds / 1000).toStringAsFixed(1)} / '
                '${(value.duration.inMilliseconds / 1000).toStringAsFixed(1)} s',
                style: const TextStyle(fontFeatures: tabularFigures),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
