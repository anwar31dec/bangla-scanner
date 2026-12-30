import 'dart:io';

import 'package:banglascanner/core/models/enums.dart';
import 'package:banglascanner/core/storage/app_database.dart';
import 'package:banglascanner/core/storage/app_paths.dart';
import 'package:banglascanner/features/library/data/document_repository.dart';
import 'package:drift/drift.dart' show Value, driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory root;
  late AppDatabase db;
  late AppPaths paths;
  late DocumentRepository repo;

  setUpAll(() => driftRuntimeOptions.dontWarnAboutMultipleDatabases = true);

  setUp(() async {
    root = await Directory.systemTemp.createTemp('bs_trash');
    paths = AppPaths(Directory(p.join(root.path, 'docs'))..createSync(), Directory(p.join(root.path, 'tmp'))..createSync());
    db = AppDatabase(NativeDatabase.memory());
    repo = DocumentRepository(db, paths);
  });

  tearDown(() async {
    await db.close();
    await root.delete(recursive: true);
  });

  /// A document row with a folder of files on disk.
  Future<DocumentRow> add(String id, {String? folderId, bool favorite = false}) async {
    final dir = Directory(p.join(paths.libraryDir.path, id, DocumentRepository.pagesFolder))..createSync(recursive: true);
    File(p.join(dir.path, 'page_001.jpg')).writeAsBytesSync([1, 2, 3]);
    await db.upsertDocument(
      DocumentsCompanion(
        id: Value(id),
        name: Value('Doc $id'),
        format: const Value(SaveFormat.jpeg),
        dirPath: Value(paths.relative(dir.parent.path)),
        pageCount: const Value(1),
        sizeBytes: const Value(3),
        createdAt: Value(DateTime(2026, 10, 1)),
        updatedAt: Value(DateTime(2026, 10, 1)),
        folderId: Value(folderId),
        isFavorite: Value(favorite),
      ),
    );
    await db.setPageTexts(id, [
      PageTextsCompanion.insert(documentId: id, pageIndex: 0, content: 'electricity $id', language: OcrLanguage.english),
    ]);
    return (await repo.get(id))!;
  }

  test('a trashed document leaves the library, search, favourites and folder counts, but keeps its files', () async {
    await db.insertFolder(FolderRow(id: 'f', name: 'Bills', createdAt: DateTime(2026)));
    final a = await add('a', folderId: 'f', favorite: true);
    await add('b', folderId: 'f');

    await repo.moveToTrash([a], now: DateTime(2026, 11, 1));

    expect((await repo.watchAll().first).map((d) => d.id), ['b']);
    expect((await repo.watchAll(search: 'electricity a').first), isEmpty);
    expect((await repo.watchAll(filter: LibraryFilter.favorites).first), isEmpty);
    expect((await repo.watchAll(filter: const LibraryFilter.folder('f')).first).map((d) => d.id), ['b']);
    expect(await repo.watchFolderCounts().first, {'f': 1});
    expect((await db.allDocuments()).map((d) => d.id), ['b']);
    expect((await db.allDocuments(includeTrashed: true)).length, 2);

    final trashed = (await repo.watchTrash().first).single;
    expect(trashed.id, 'a');
    expect(trashed.deletedAt, DateTime(2026, 11, 1));
    expect(await repo.isIntact(trashed), isTrue);
    expect(await db.pageTextsOf('a'), isNotEmpty);
  });

  test('restoring brings a document back exactly as it was', () async {
    await db.insertFolder(FolderRow(id: 'f', name: 'Bills', createdAt: DateTime(2026)));
    final a = await add('a', folderId: 'f', favorite: true);
    await repo.moveToTrash([a]);
    await repo.restoreFromTrash(['a']);

    final back = (await repo.watchAll(search: 'electricity').first).single;
    expect(back.deletedAt, isNull);
    expect((back.folderId, back.isFavorite, back.hasText), ('f', true, true));
    expect(await repo.watchTrash().first, isEmpty);
  });

  test('trashing twice keeps the first date; the trash lists the last deleted first', () async {
    final a = await add('a');
    final b = await add('b');
    await repo.moveToTrash([a], now: DateTime(2026, 11, 1));
    await repo.moveToTrash([a, b], now: DateTime(2026, 11, 5));
    final trash = await repo.watchTrash().first;
    expect(trash.map((d) => d.id), ['b', 'a']);
    expect(trash.last.deletedAt, DateTime(2026, 11, 1));
  });

  test('counts the days a document has left', () {
    DocumentRow at(DateTime? deleted) => DocumentRow(
          id: 'x',
          name: 'x',
          format: SaveFormat.pdf,
          dirPath: 'x',
          pageCount: 1,
          sizeBytes: 1,
          createdAt: DateTime(2026),
          updatedAt: DateTime(2026),
          isFavorite: false,
          isProtected: false,
          hasText: false,
          deletedAt: deleted,
        );
    final now = DateTime(2026, 11, 30, 12);
    expect(DocumentRepository.daysLeftInTrash(at(now), now: now), 30);
    expect(DocumentRepository.daysLeftInTrash(at(DateTime(2026, 11, 29, 12)), now: now), 29);
    expect(DocumentRepository.daysLeftInTrash(at(DateTime(2026, 11, 1, 11)), now: now), 1);
    expect(DocumentRepository.daysLeftInTrash(at(DateTime(2026, 10, 1)), now: now), 0);
  });

  test('after 30 days a trashed document is deleted for good, files and text included', () async {
    final a = await add('a');
    final b = await add('b');
    await add('c');
    await repo.moveToTrash([a], now: DateTime(2026, 10, 1));
    await repo.moveToTrash([b], now: DateTime(2026, 10, 20));
    final dirA = repo.dirOf(a), dirB = repo.dirOf(b);

    expect(await repo.purgeExpiredTrash(now: DateTime(2026, 10, 30)), 0);
    expect(await repo.purgeExpiredTrash(now: DateTime(2026, 11, 1)), 1);
    expect(await repo.get('a'), isNull);
    expect(dirA.existsSync(), isFalse);
    expect(await db.pageTextsOf('a'), isEmpty);
    // Not yet due, and never anything outside the trash.
    expect(dirB.existsSync(), isTrue);
    expect((await repo.watchTrash().first).map((d) => d.id), ['b']);
    expect((await repo.watchAll().first).map((d) => d.id), ['c']);
  });

  test('emptying the trash deletes only what is in it', () async {
    final a = await add('a');
    final b = await add('b');
    await repo.moveToTrash([a]);
    await repo.emptyTrash();
    expect(await repo.get('a'), isNull);
    expect(repo.dirOf(a).existsSync(), isFalse);
    expect(await repo.get('b'), isNotNull);
    expect(repo.dirOf(b).existsSync(), isTrue);
  });

  test('upgrading a version 3 database adds the trash column and keeps the documents', () async {
    final file = File(p.join(root.path, 'old.sqlite'));
    final fresh = AppDatabase(NativeDatabase(file));
    await fresh.customStatement(
      'INSERT INTO documents (id, name, format, dir_path, page_count, size_bytes, created_at, updated_at) '
      "VALUES ('old', 'Old doc', 'pdf', 'library/old', 1, 10, 0, 0)",
    );
    await fresh.close();

    // Turn the file into what version 3 left behind, before drift looks at it.
    final upgraded = AppDatabase(
      NativeDatabase(
        file,
        setup: (raw) {
          raw.execute('ALTER TABLE documents DROP COLUMN deleted_at');
          raw.execute('PRAGMA user_version = 3');
        },
      ),
    );
    addTearDown(upgraded.close);
    final doc = (await upgraded.allDocuments()).single;
    expect((doc.id, doc.deletedAt), ('old', null));
    await upgraded.moveToTrash(['old'], DateTime(2026, 11, 1));
    expect((await upgraded.watchTrash().first).single.id, 'old');
  });
}
