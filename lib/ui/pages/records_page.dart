import 'package:material_ui/material_ui.dart';
import 'package:video_player/video_player.dart';

import '../../records/record_store.dart';
import '../../test_engine/test_runner.dart';
import '../../test_engine/test_trace.dart';
import '../theme.dart';
import '../widgets/result_view.dart';
import '../widgets/ytu_logo.dart';

/// 3. sekme: test kayıtları (uygulama.md 8.3). Kayıtlar yalnızca okunur;
/// düzenleme, yeniden değerlendirme ya da silme yoktur.
class RecordsPage extends StatefulWidget {
  const RecordsPage({super.key, required this.runner});

  final TestRunner runner;

  @override
  State<RecordsPage> createState() => _RecordsPageState();
}

class _RecordsPageState extends State<RecordsPage> {
  List<RecordSummary>? _records;
  String? _error;
  int _loadedVersion = -1;

  @override
  void initState() {
    super.initState();
    widget.runner.addListener(_maybeReload);
    _load();
  }

  @override
  void dispose() {
    widget.runner.removeListener(_maybeReload);
    super.dispose();
  }

  void _maybeReload() {
    if (widget.runner.recordsVersion != _loadedVersion) _load();
  }

  Future<void> _load() async {
    _loadedVersion = widget.runner.recordsVersion;
    try {
      final store = await widget.runner.store;
      final list = await store.list();
      if (mounted) setState(() => _records = list);
    } catch (e) {
      if (mounted) setState(() => _error = 'Kayıtlar okunamadı: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final records = _records;
    if (records == null || records.isEmpty) {
      return _Empty(error: _error);
    }
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView.separated(
        padding: const EdgeInsets.all(16),
        itemCount: records.length,
        separatorBuilder: (_, _) => const SizedBox(height: 8),
        itemBuilder: (context, i) {
          final r = records[i];
          return Card(
            child: ListTile(
              leading: CircleAvatar(
                backgroundColor: YtuColors.navy,
                child: Text(r.taskModule, style: const TextStyle(color: YtuColors.gold, fontWeight: FontWeight.w800)),
              ),
              title: Text(r.taskTitle, style: const TextStyle(fontWeight: FontWeight.w700)),
              subtitle: Text(
                r.error ?? '${_date(r.startedAt)} · ${r.durationS?.toStringAsFixed(1) ?? '?'} s',
                style: const TextStyle(fontFeatures: tabularFigures),
              ),
              trailing: r.report == null
                  ? const Icon(Icons.error_rounded, color: YtuColors.danger)
                  : ResultBanner(pass: r.pass, compact: true),
              onTap: () async {
                final store = await widget.runner.store;
                if (!context.mounted) return;
                Navigator.of(context).push(
                  MaterialPageRoute<void>(builder: (_) => RecordDetailPage(store: store, record: r)),
                );
              },
            ),
          );
        },
      ),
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
      appBar: AppBar(title: Text('${r.taskModule} · ${r.taskTitle}')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          _integrity(),
          const SizedBox(height: 12),
          if (_video != null) ...[_player(), const SizedBox(height: 12)],
          if (report != null) ...[
            ResultBanner(pass: r.pass),
            const SizedBox(height: 10),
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
