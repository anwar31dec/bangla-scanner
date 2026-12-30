import 'package:banglascanner/core/models/enums.dart';
import 'package:banglascanner/core/storage/app_database.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../test_app.dart';

Future<void> _insert(AppDatabase db, String id, String name, DateTime created) => db.upsertDocument(
      DocumentsCompanion(
        id: Value(id),
        name: Value(name),
        format: const Value(SaveFormat.pdf),
        dirPath: Value('library/$id'),
        pageCount: const Value(2),
        sizeBytes: const Value(150000),
        createdAt: Value(created),
        updatedAt: Value(created),
      ),
    );

void main() {
  testWidgets('recent list, search, delete with undo, and the trash', (tester) async {
    final (app, db, _) = await buildTestApp(prefs: {'settings.language': 'en'});
    addTearDown(db.close);
    // Tall enough for both recent documents below the home actions.
    tester.view.physicalSize = const Size(800, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.runAsync(() async {
      await _insert(db, 'a', 'Bank statement', DateTime(2026, 10, 1));
      await _insert(db, 'b', 'Birth certificate', DateTime(2026, 10, 5));
    });

    await tester.pumpWidget(app);
    await tester.pumpAndSettle();
    expect(find.text('Bank statement'), findsOneWidget);
    expect(find.text('Birth certificate'), findsOneWidget);

    // Open the library and search.
    await tester.tap(find.text('See all'));
    await tester.pumpAndSettle();
    expect(find.text('My documents'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'birth');
    await tester.pumpAndSettle();
    expect(find.text('Bank statement'), findsNothing);
    expect(find.text('Birth certificate'), findsOneWidget);
    expect(find.textContaining('2 pages'), findsOneWidget);

    // Taps [finder], then gives the database real time to answer.
    Future<void> tapAndWait(Finder finder) async {
      await tester.tap(finder);
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 200)));
      await tester.pumpAndSettle();
    }

    Future<void> deleteFromMenu() async {
      await tester.tap(find.byIcon(Icons.more_vert));
      await tester.pumpAndSettle();
      await tapAndWait(find.text('Delete'));
    }

    // Deleting asks nothing: the document goes to the trash, with an undo.
    await deleteFromMenu();
    expect(find.text('Delete document?'), findsNothing);
    expect(find.text('Birth certificate'), findsNothing);
    expect(find.text('No document found with this name or text.'), findsOneWidget);
    expect(find.text('Moved to trash'), findsOneWidget);
    expect((await tester.runAsync(() => db.getDocument('b')))!.deletedAt, isNotNull);

    await tapAndWait(find.text('Undo'));
    expect(find.text('Birth certificate'), findsOneWidget);
    expect((await tester.runAsync(() => db.getDocument('b')))!.deletedAt, isNull);

    // Delete it again; the message leaves by itself after a few seconds.
    await deleteFromMenu();
    expect(find.text('Moved to trash'), findsOneWidget);
    await tester.pump(const Duration(seconds: 7));
    await tester.pumpAndSettle();
    expect(find.text('Moved to trash'), findsNothing);
    expect(find.text('Undo'), findsNothing);

    // It is in the trash.
    await tester.tap(find.byTooltip('Trash'));
    await tester.pumpAndSettle();
    expect(find.text('Trash'), findsOneWidget);
    expect(find.text('Birth certificate'), findsOneWidget);
    expect(find.text('Bank statement'), findsNothing);
    expect(find.text('30 days left'), findsOneWidget);
    expect(find.textContaining('stay here for 30 days'), findsOneWidget);

    // Put it back: the trash is empty, the library has it again.
    await tapAndWait(find.byTooltip('Restore'));
    expect(find.text('The trash is empty'), findsOneWidget);
    expect(find.text('Empty trash'), findsNothing);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('Birth certificate'), findsOneWidget);

    // Third time: delete it for good from the trash, after a confirmation.
    await deleteFromMenu();
    await tester.tap(find.byTooltip('Trash'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Delete forever'));
    await tester.pumpAndSettle();
    expect(find.text('Delete document?'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.text('Birth certificate'), findsOneWidget);
    await tester.tap(find.byTooltip('Delete forever'));
    await tester.pumpAndSettle();
    await tapAndWait(find.widgetWithText(FilledButton, 'Delete forever'));
    expect(find.text('The trash is empty'), findsOneWidget);
    expect(await tester.runAsync(() => db.getDocument('b')), isNull);
    expect(await tester.runAsync(() => db.getDocument('a')), isNotNull);
    await unmountApp(tester);
  });

  testWidgets('search finds words inside a document and shows where', (tester) async {
    final (app, db, _) = await buildTestApp(prefs: {'settings.language': 'en'});
    addTearDown(db.close);
    tester.view.physicalSize = const Size(800, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.runAsync(() async {
      await _insert(db, 'a', 'Bank statement', DateTime(2026, 10, 1));
      await _insert(db, 'b', 'Scan 01-10-2026', DateTime(2026, 10, 5));
      await db.setPageTexts('b', [
        PageTextsCompanion.insert(
          documentId: 'b',
          pageIndex: 1,
          content: 'Electricity bill for September.\nAmount due: 1,250 Taka',
          words: const Value('[["Electricity",0.1,0.1,0.4,0.13]]'),
          language: OcrLanguage.english,
        ),
      ]);
    });

    await tester.pumpWidget(app);
    await tester.pumpAndSettle();
    await tester.tap(find.text('See all'));
    await tester.pumpAndSettle();
    // Only the recognized document is marked searchable.
    expect(find.byIcon(Icons.text_snippet_outlined), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'amount due');
    await tester.pumpAndSettle();
    expect(find.text('Bank statement'), findsNothing);
    expect(find.text('Scan 01-10-2026'), findsOneWidget);
    expect(find.textContaining('In text: '), findsOneWidget);
    expect(find.textContaining('Amount due: 1,250 Taka'), findsOneWidget);

    // A hit on the name shows no excerpt.
    await tester.enterText(find.byType(TextField), 'scan');
    await tester.pumpAndSettle();
    expect(find.text('Scan 01-10-2026'), findsOneWidget);
    expect(find.textContaining('In text: '), findsNothing);
    await unmountApp(tester);
  });
}
