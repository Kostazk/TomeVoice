// Settings > Translation: what is sent to DeepL is said, and a key that is
// none is known before anybody is asked.

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tomevoice_spike/deepl.dart';
import 'package:tomevoice_spike/deepl_screen.dart';
import 'package:tomevoice_spike/library_store.dart';

void main() {
  testWidgets('it asks for a key, hides it, and says when it is none', (tester) async {
    final tmp = Directory.systemTemp.createTempSync('tv_deepl_screen');
    addTearDown(() => tmp.deleteSync(recursive: true));
    await tester.pumpWidget(MaterialApp(home: DeepLScreen(store: LibraryStore(tmp), deepl: DeepL())));
    await tester.pump();
    expect(find.textContaining('are sent to DeepL'), findsOneWidget);
    expect(find.textContaining('not in backups'), findsOneWidget);
    final field = find.byKey(const Key('deepl-key'));
    expect(tester.widget<TextField>(field).obscureText, isTrue);
    await tester.enterText(field, 'nothing');
    await tester.tap(find.text('Connect'));
    await tester.pumpAndSettle();
    expect(find.textContaining('does not look like a DeepL key'), findsOneWidget);
    expect(find.text('Connect'), findsOneWidget);
  });
}
