import 'dart:convert';
import 'dart:io';

import 'package:cdtp_robot_app/records/record_store.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory tmp;
  late RecordStore store;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('cdtp_records_');
    store = RecordStore(Directory('${tmp.path}/records'));
  });

  tearDown(() => tmp.delete(recursive: true));

  Map<String, Object?> report(bool pass) => {
        'task': 'static_balance',
        'task_module': 'A',
        'task_title': 'Statik Denge',
        'started_at': '2026-12-06T10:00:00.000Z',
        'duration_s': 30.0,
        'result': {
          'pass': pass,
          'criteria': [
            {'id': 'duration', 'label': 'Denge süresi', 'measured': '30,0 s', 'threshold': '≥ 30 s', 'pass': pass, 'value': 30.0},
          ],
        },
      };

  final events = [
    {'type': 'start', 't': 0.0},
    {'type': 'pose', 't': 0.066, 'robot': true, 'x': 0.01, 'y': 1.2, 'yaw': 0.3, 'box': true},
    {'type': 'end', 't': 30.0},
  ];

  test('kanonik JSON anahtar sırasından bağımsız', () {
    expect(canonicalJson({'b': 1, 'a': {'d': 2, 'c': [3, 1.5]}}), '{"a":{"c":[3,1.5],"d":2},"b":1}');
    expect(recordHashOf({'x': 1, 'y': 2}), recordHashOf({'y': 2, 'x': 1}));
  });

  test('yazılan kayıtlar zincir oluşturur ve doğrulanır', () async {
    final video = File('${tmp.path}/cap.mp4')..writeAsBytesSync(List.generate(1000, (i) => i % 256));
    final a = await store.write(report: report(true), events: events, video: video);
    final b = await store.write(report: report(false), events: events);

    expect(a.report!['prev_record_hash'], isNull);
    expect(b.report!['prev_record_hash'], a.report!['record_hash']);
    expect(a.report!['video_sha256'], isNotNull);
    expect(File('${a.dir.path}/video.mp4').existsSync(), isTrue);
    expect(video.existsSync(), isFalse); // kayıt klasörüne taşındı

    expect((await store.verify(a.testId)).ok, isTrue);
    expect((await store.verify(b.testId)).ok, isTrue);

    final list = await store.list();
    expect(list.map((r) => r.testId), [b.testId, a.testId]); // en yeni başta
    expect(list.first.pass, isFalse);
    expect(list.last.pass, isTrue);
  });

  test('aynı saniyede yazılan kayıtlar farklı klasöre gider (üzerine yazılmaz)', () async {
    final t = DateTime(2026, 12, 6, 10);
    final ids = <String>{};
    for (var i = 0; i < 5; i++) {
      ids.add((await store.write(report: report(true), events: events, now: t)).testId);
    }
    expect(ids, hasLength(5));
  });

  test('KALDI elle GEÇTİ yapılırsa doğrulama ✗ verir', () async {
    final r = await store.write(report: report(false), events: events);
    final f = File('${r.dir.path}/report.json');
    final j = jsonDecode(f.readAsStringSync()) as Map<String, dynamic>;
    j['result']['pass'] = true;
    f.writeAsStringSync(jsonEncode(j));

    final v = await store.verify(r.testId);
    expect(v.ok, isFalse);
    expect(v.problems.join(), contains('record_hash'));
  });

  test('hash de yeniden hesaplanıp yazılsa zincir bunu yakalar', () async {
    final a = await store.write(report: report(false), events: events);
    final b = await store.write(report: report(true), events: events);
    final f = File('${a.dir.path}/report.json');
    final j = jsonDecode(f.readAsStringSync()) as Map<String, dynamic>;
    j['result']['pass'] = true;
    j['record_hash'] = recordHashOf(j);
    f.writeAsStringSync(jsonEncode(j));

    final v = await store.verify(a.testId);
    expect(v.ok, isFalse);
    expect(v.problems.join(), contains('Zincir'));
    expect((await store.verify(b.testId)).ok, isTrue);
  });

  test('olay dosyası ya da video değiştirilirse doğrulama ✗ verir', () async {
    final video = File('${tmp.path}/cap.mp4')..writeAsBytesSync([1, 2, 3]);
    final r = await store.write(report: report(true), events: events, video: video);

    File('${r.dir.path}/events.jsonl').writeAsStringSync('{"type":"start","t":0}\n', mode: FileMode.append);
    var v = await store.verify(r.testId);
    expect(v.problems.join(), contains('Olay'));

    File('${r.dir.path}/video.mp4').writeAsBytesSync([9, 9, 9]);
    v = await store.verify(r.testId);
    expect(v.problems.join(), contains('Video'));
  });
}
