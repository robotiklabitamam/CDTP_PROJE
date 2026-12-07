import 'dart:io';

import 'package:cdtp_robot_app/records/record_store.dart';
import 'package:cdtp_robot_app/test_engine/test_runner.dart';
import 'package:cdtp_robot_app/ui/pages/records_page.dart';
import 'package:cdtp_robot_app/ui/theme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('Kayıtlar: oturum puanı ve değerlendirme formu (ilk deneme sayılır)', (tester) async {
    tester.view.physicalSize = const Size(1170, 2532);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);

    final tmp = await tester.runAsync(() => Directory.systemTemp.createTemp('cdtp_page_'));
    addTearDown(() => tmp!.delete(recursive: true));
    final store = RecordStore(Directory('${tmp!.path}/records'));

    Map<String, Object?> rec(int no, bool pass, {String session = 'O1-S1', String group = 'O1'}) => {
          'group': group,
          'group_code': group == 'O1' ? 'Ö1' : 'Ö2',
          'group_title': 'x',
          'subtest': no,
          'subtest_id': '${group.toLowerCase()}_$no',
          'subtest_title': 'Alt test $no',
          'session_id': session,
          'points': pass ? 5 : 0,
          'max_points': 5,
          'started_at': '2026-12-07T10:00:00.000Z',
          'duration_s': 30.0,
          'result': {'pass': pass, 'criteria': <Object>[]},
        };

    await tester.runAsync(() async {
      // Ö1: 1 geçti, 2 kaldı, 2 tekrar geçti (sayılmaz), 3 geçti, 4 geçti → 15/20.
      for (final (no, pass) in [(1, true), (2, false), (2, true), (3, true), (4, true)]) {
        await store.write(report: rec(no, pass), events: const []);
      }
      // Ö2: yalnız 1. alt test geçti → 5/20.
      await store.write(report: rec(1, true, session: 'O2-S1', group: 'O2'), events: const []);
    });

    final runner = TestRunner(store: () async => store);
    addTearDown(runner.dispose);
    await tester.runAsync(runner.reloadRecords);

    await tester.pumpWidget(MaterialApp(
      theme: buildYtuTheme(),
      home: Scaffold(body: RecordsPage(runner: runner)),
    ));
    await tester.pump();

    expect(find.text('Değerlendirme kayıt formu'), findsOneWidget);
    expect(find.text('15/20'), findsNWidgets(2)); // form satırı + oturum kartı
    expect(find.text('5/20'), findsNWidgets(2));
    expect(find.text('20/100'), findsOneWidget);
    expect(find.textContaining('1 tekrar (puana ilk deneme sayılır)'), findsOneWidget);
  });
}
