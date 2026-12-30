import 'package:banglascanner/core/l10n/generated/app_localizations.dart';
import 'package:banglascanner/core/models/enums.dart';
import 'package:banglascanner/core/storage/app_database.dart';
import 'package:banglascanner/features/backup/presentation/backup_screen.dart';
import 'package:banglascanner/features/library/application/library_providers.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final doc = DocumentRow(
    id: 'a',
    name: 'Alpha',
    format: SaveFormat.pdf,
    dirPath: 'library/a',
    pageCount: 1,
    sizeBytes: 1000,
    createdAt: DateTime(2026),
    updatedAt: DateTime(2026),
    isFavorite: false,
    isProtected: false,
    hasText: false,
  );

  testWidgets('creating a backup asks about a password and checks it', (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [allDocumentsProvider.overrideWith((ref) => Stream.value([doc]))],
        child: const MaterialApp(
          locale: Locale('en'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: BackupScreen(),
        ),
      ),
    );
    await tester.pump();

    await tester.tap(find.text('Create backup'));
    await tester.pumpAndSettle();
    // Off by default, with a plain warning; no password fields yet.
    expect(find.text('Protect with a password'), findsOneWidget);
    expect(find.textContaining('anyone who gets this file'), findsOneWidget);
    expect(find.byType(TextField), findsNothing);

    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsNWidgets(2));
    expect(find.textContaining('Write it down'), findsOneWidget);

    final create = find.widgetWithText(FilledButton, 'Create backup');
    // "Next" on the keyboard goes on to the repeat field, not to a button.
    await tester.showKeyboard(find.byType(TextField).first);
    await tester.testTextInput.receiveAction(TextInputAction.next);
    await tester.pump();
    expect(tester.widget<TextField>(find.byType(TextField).last).focusNode!.hasFocus, isTrue);

    await tester.enterText(find.byType(TextField).first, 'short');
    await tester.enterText(find.byType(TextField).last, 'short');
    await tester.tap(create);
    await tester.pumpAndSettle();
    expect(find.text('Use at least 8 characters'), findsOneWidget);

    await tester.enterText(find.byType(TextField).first, 'long enough');
    await tester.enterText(find.byType(TextField).last, 'long enouhg');
    await tester.tap(create);
    await tester.pumpAndSettle();
    expect(find.text('Use at least 8 characters'), findsNothing);
    expect(find.text('The two passwords are not the same'), findsOneWidget);

    // Cancelling makes no backup and leaves the screen usable.
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text('Restore from backup'), findsOneWidget);
  });
}
