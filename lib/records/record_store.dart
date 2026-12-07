/// Test kayıtları: yazma, hash zinciri ve doğrulama (uygulama.md 8. bölüm).
///
/// Her test `records/<test_id>/` altında `report.json`, `events.jsonl` ve
/// (varsa) `video.mp4` olarak saklanır. Var olan bir kayıt asla üzerine
/// yazılmaz; düzenleme ve silme işlemi yoktur.
///
/// `record_hash = SHA-256(record_hash alanı hariç kanonik report.json)`.
/// Her rapor bir önceki kaydın hash'ini (`prev_record_hash`) içerir; zincir
/// `records/index.jsonl` dosyasında yalnızca sona ekleyerek tutulur.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';

/// Anahtarları sıralı, boşluksuz JSON (hash için).
String canonicalJson(Object? value) => jsonEncode(_canonical(value));

Object? _canonical(Object? v) {
  if (v is Map) {
    final keys = v.keys.map((k) => k.toString()).toList()..sort();
    return {for (final k in keys) k: _canonical(v[k])};
  }
  if (v is List) return [for (final e in v) _canonical(e)];
  return v;
}

/// Raporun hash'i (`record_hash` alanı hariç).
String recordHashOf(Map<String, Object?> report) {
  final copy = Map<String, Object?>.of(report)..remove('record_hash');
  return sha256.convert(utf8.encode(canonicalJson(copy))).toString();
}

Future<String> sha256OfFile(File f) async => (await sha256.bind(f.openRead()).first).toString();

/// Kayıtlar listesindeki bir satır.
class RecordSummary {
  const RecordSummary({required this.testId, required this.dir, this.report, this.error});

  final String testId;
  final Directory dir;

  /// Okunamadıysa null (bkz. [error]).
  final Map<String, dynamic>? report;
  final String? error;

  /// Ölçüt ("O1"), alt test kimliği ve numarası, oturum. Eski (v1) kayıtlarda null.
  String? get groupId => report?['group'] as String?;
  String? get subtestId => report?['subtest_id'] as String?;
  int? get subtestNo => report?['subtest'] as int?;
  String? get sessionId => report?['session_id'] as String?;

  String get title => report?['subtest_title'] as String? ?? report?['task_title'] as String? ?? '?';

  /// "Ö1.2" gibi kısa ad.
  String get code => report?['group_code'] != null
      ? '${report!['group_code']}.${report!['subtest']}'
      : report?['task_module'] as String? ?? '?';

  bool get pass => report?['result']?['pass'] == true;
  int get points => pass ? (report?['max_points'] as int? ?? 5) : 0;
  DateTime? get startedAt => DateTime.tryParse(report?['started_at'] as String? ?? '')?.toLocal();
  double? get durationS => (report?['duration_s'] as num?)?.toDouble();
  File? get video => report?['video_file'] == null ? null : File('${dir.path}/${report!['video_file']}');
}

/// Bütünlük doğrulamasının sonucu.
class RecordVerification {
  const RecordVerification(this.problems);

  /// Boşsa kayıt sağlam.
  final List<String> problems;
  bool get ok => problems.isEmpty;
}

class RecordStore {
  RecordStore(this.root);

  /// `records/` klasörü.
  final Directory root;

  File get _index => File('${root.path}/index.jsonl');

  Future<void> _lock = Future.value();

  static final _rng = Random.secure();

  /// Yeni kayıt yazar ve özetini döndürür. [report]: hash alanları hariç rapor.
  /// [video] verilirse kayıt klasörüne taşınır (taşınamazsa kopyalanır).
  Future<RecordSummary> write({
    required Map<String, Object?> report,
    required List<Map<String, Object?>> events,
    File? video,
    DateTime? now,
  }) {
    final result = _lock.then((_) => _write(report, events, video, now ?? DateTime.now()));
    _lock = result.then((_) {}, onError: (_) {});
    return result;
  }

  Future<RecordSummary> _write(
    Map<String, Object?> report,
    List<Map<String, Object?>> events,
    File? video,
    DateTime now,
  ) async {
    await root.create(recursive: true);

    // Yeni, benzersiz test_id: zaman + rastgele ek. Var olan klasör kullanılmaz.
    String id;
    Directory dir;
    do {
      final suffix = List.generate(3, (_) => _rng.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
      id = '${_stamp(now)}-$suffix';
      dir = Directory('${root.path}/$id');
    } while (await dir.exists());
    await dir.create();

    final eventsFile = File('${dir.path}/events.jsonl');
    await eventsFile.writeAsString(events.map((e) => '${jsonEncode(e)}\n').join(), flush: true);

    String? videoHash;
    String? videoName;
    if (video != null && await video.exists()) {
      videoName = 'video.mp4';
      final target = File('${dir.path}/$videoName');
      try {
        await video.rename(target.path);
      } on FileSystemException {
        await video.copy(target.path);
        try {
          await video.delete();
        } catch (_) {}
      }
      videoHash = await sha256OfFile(target);
    }

    final prev = await _lastHash();
    final full = <String, Object?>{
      ...report,
      'test_id': id,
      'video_file': videoName,
      'video_sha256': videoHash,
      'events_sha256': await sha256OfFile(eventsFile),
      'prev_record_hash': prev,
    };
    full['record_hash'] = recordHashOf(full);

    await File('${dir.path}/report.json')
        .writeAsString(const JsonEncoder.withIndent('  ').convert(full), flush: true);
    await _index.writeAsString(
      '${jsonEncode({'test_id': id, 'record_hash': full['record_hash'], 'prev_record_hash': prev})}\n',
      mode: FileMode.append,
      flush: true,
    );
    return RecordSummary(testId: id, dir: dir, report: jsonDecode(jsonEncode(full)) as Map<String, dynamic>);
  }

  /// Zincirdeki kayıtlar, en yeni başta.
  Future<List<RecordSummary>> list() async {
    final out = <RecordSummary>[];
    for (final e in (await _readIndex()).reversed) {
      final id = e['test_id'] as String;
      final dir = Directory('${root.path}/$id');
      try {
        final report = jsonDecode(await File('${dir.path}/report.json').readAsString()) as Map<String, dynamic>;
        out.add(RecordSummary(testId: id, dir: dir, report: report));
      } catch (err) {
        out.add(RecordSummary(testId: id, dir: dir, error: 'report.json okunamadı'));
      }
    }
    return out;
  }

  /// Rapor hash'ini, olay ve video dosyalarını ve zincir bağlantısını doğrular.
  Future<RecordVerification> verify(String testId) async {
    final problems = <String>[];
    final dir = Directory('${root.path}/$testId');

    Map<String, dynamic>? report;
    try {
      report = jsonDecode(await File('${dir.path}/report.json').readAsString()) as Map<String, dynamic>;
    } catch (_) {
      return const RecordVerification(['report.json okunamadı']);
    }

    if (report['test_id'] != testId) problems.add('Rapordaki test kimliği klasörle uyuşmuyor');
    final stored = report['record_hash'];
    if (recordHashOf(report) != stored) problems.add('Rapor değiştirilmiş (record_hash uyuşmuyor)');

    try {
      final h = await sha256OfFile(File('${dir.path}/events.jsonl'));
      if (h != report['events_sha256']) problems.add('Olay dosyası değiştirilmiş');
    } catch (_) {
      problems.add('events.jsonl bulunamadı');
    }

    final videoName = report['video_file'];
    if (videoName is String) {
      try {
        final h = await sha256OfFile(File('${dir.path}/$videoName'));
        if (h != report['video_sha256']) problems.add('Video değiştirilmiş');
      } catch (_) {
        problems.add('Video bulunamadı');
      }
    }

    final index = await _readIndex();
    final i = index.indexWhere((e) => e['test_id'] == testId);
    if (i < 0) {
      problems.add('Kayıt zincirde yok');
    } else {
      final prev = i == 0 ? null : index[i - 1]['record_hash'];
      if (index[i]['record_hash'] != stored) problems.add('Zincirdeki hash raporla uyuşmuyor');
      if (report['prev_record_hash'] != prev || index[i]['prev_record_hash'] != prev) {
        problems.add('Zincir bağlantısı kopuk (önceki kayıt değiştirilmiş ya da silinmiş)');
      }
    }
    return RecordVerification(problems);
  }

  Future<String?> _lastHash() async {
    final idx = await _readIndex();
    return idx.isEmpty ? null : idx.last['record_hash'] as String?;
  }

  Future<List<Map<String, dynamic>>> _readIndex() async {
    if (!await _index.exists()) return [];
    final out = <Map<String, dynamic>>[];
    for (final line in await _index.readAsLines()) {
      if (line.trim().isEmpty) continue;
      try {
        out.add(jsonDecode(line) as Map<String, dynamic>);
      } catch (_) {}
    }
    return out;
  }

  static String _stamp(DateTime t) {
    String two(int v) => v.toString().padLeft(2, '0');
    return '${t.year}${two(t.month)}${two(t.day)}-${two(t.hour)}${two(t.minute)}${two(t.second)}';
  }
}
