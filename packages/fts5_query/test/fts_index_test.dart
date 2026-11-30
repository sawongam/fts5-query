import 'package:fts5_query/fts5_query.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

void main() {
  late Database db;

  setUp(() => db = sqlite3.openInMemory());
  tearDown(() => db.close());

  Set<int> search(FtsFilter filter, String input, {String table = 'books'}) {
    final clause = filter.where(input, rowid: 'b.id');
    return {
      for (final row in db.select(
        'SELECT b.id FROM $table b'
        '${clause == null ? '' : ' WHERE ${clause.sql}'}',
        clause?.arguments ?? const [],
      ))
        row.columnAt(0) as int,
    };
  }

  group('external content', () {
    final index = FtsIndex(
      table: 'books_fts',
      columns: ['title', 'author'],
      content: 'books',
      contentRowid: 'id',
      tokenize: 'trigram remove_diacritics 1',
    );
    final filter = index.filter();

    setUp(() {
      db.execute(
        'CREATE TABLE books (id INTEGER PRIMARY KEY, title TEXT, author TEXT)',
      );
      index.create.forEach(db.execute);
    });

    test('creates the table and triggers', () {
      expect(index.createTable, '''
CREATE VIRTUAL TABLE IF NOT EXISTS books_fts USING fts5(
  title,
  author,
  content = 'books',
  content_rowid = 'id',
  tokenize = 'trigram remove_diacritics 1'
)''');
      final names = db
          .select(
            "SELECT name FROM sqlite_master WHERE type = 'trigger' "
            'ORDER BY name',
          )
          .map((row) => row['name']);
      expect(names, ['books_fts_ad', 'books_fts_ai', 'books_fts_au']);
    });

    test('is idempotent', () {
      index.create.forEach(db.execute);
    });

    test('keeps the index current on insert, update and delete', () {
      db.execute("INSERT INTO books VALUES (1, 'Harry Potter', 'Rowling')");
      db.execute("INSERT INTO books VALUES (2, 'Dune', 'Herbert')");
      expect(search(filter, 'potter'), {1});
      expect(search(filter, 'dune'), {2});

      db.execute("UPDATE books SET title = 'Dune Messiah' WHERE id = 1");
      expect(search(filter, 'potter'), isEmpty);
      expect(search(filter, 'dune'), {1, 2});

      db.execute('DELETE FROM books WHERE id = 2');
      expect(search(filter, 'dune'), {1});
      expect(
        db.select(
          "INSERT INTO books_fts (books_fts) VALUES ('integrity-check')",
        ),
        isEmpty,
      );
    });

    test('rebuild indexes rows that were there first', () {
      index.drop.forEach(db.execute);
      db.execute("INSERT INTO books VALUES (1, 'Harry Potter', 'Rowling')");
      index.create.forEach(db.execute);
      expect(search(filter, 'potter'), isEmpty);
      db.execute(index.rebuild);
      expect(search(filter, 'potter'), {1});
    });

    test('drop removes everything', () {
      index.drop.forEach(db.execute);
      expect(db.select('SELECT name FROM sqlite_master'), hasLength(1));
      index.drop.forEach(db.execute);
    });
  });

  test('a table storing its own text has no triggers', () {
    final index = FtsIndex(table: 'notes_fts', columns: ['body']);
    expect(index.triggers, isEmpty);
    expect(index.create, [index.createTable]);
    expect(index.drop, ['DROP TABLE IF EXISTS notes_fts']);
    index.create.forEach(db.execute);
    db.execute("INSERT INTO notes_fts (rowid, body) VALUES (7, 'hello pi')");
    expect(
      {
        for (final row in db.select(
          'SELECT rowid FROM notes_fts WHERE ${index.filter().condition('pi')!.sql}',
          index.filter().condition('pi')!.arguments,
        ))
          row.columnAt(0),
      },
      {7},
    );
  });

  test('schema-qualified and quoted names', () {
    db.execute("ATTACH ':memory:' AS aux");
    db.execute(
      'CREATE TABLE aux."my books" '
      '("book id" INTEGER PRIMARY KEY, "the title" TEXT)',
    );
    final index = FtsIndex(
      table: 'aux."my books fts"',
      columns: ['"the title"'],
      content: '"my books"',
      contentRowid: '"book id"',
      tokenize: "unicode61 tokenchars '-'",
    );
    index.create.forEach(db.execute);
    db.execute("INSERT INTO aux.\"my books\" VALUES (1, 'well-known story')");
    final clause = index.filter().condition('well-known')!;
    expect(
      db
          .select(
            'SELECT rowid FROM aux."my books fts" WHERE ${clause.sql}',
            clause.arguments,
          )
          .single
          .columnAt(0),
      1,
    );
    expect(
      db
          .select("SELECT name FROM aux.sqlite_master WHERE type = 'trigger'")
          .map((row) => row['name']),
      containsAll(['my books fts_ai', 'my books fts_ad', 'my books fts_au']),
    );
    index.drop.forEach(db.execute);
  });

  group('tokenizer', () {
    FtsTokenizer of(String tokenize) =>
        FtsIndex(table: 't', columns: ['c'], tokenize: tokenize).tokenizer;

    test('follows tokenize', () {
      expect(of('trigram'), const FtsTokenizer.trigram());
      expect(of('trigram remove_diacritics 1'), const FtsTokenizer.trigram());
      expect(
        of('trigram case_sensitive 1'),
        const FtsTokenizer.trigram(caseSensitive: true),
      );
      expect(
        of("'trigram' 'case_sensitive' '0'"),
        const FtsTokenizer.trigram(),
      );
      expect(of('porter unicode61'), const FtsTokenizer.words());
      expect(of('unicode61'), const FtsTokenizer.words());
    });

    test('can be overridden in filter', () {
      final index = FtsIndex(table: 't', columns: ['a', 'b']);
      final filter = index.filter(
        columns: ['a'],
        tokenizer: const FtsTokenizer.words(prefix: FtsPrefix.none),
      );
      expect(filter.columns, ['a']);
      expect(
        filter.tokenizer,
        const FtsTokenizer.words(prefix: FtsPrefix.none),
      );
    });
  });

  test('rejects malformed names', () {
    expect(
      () => FtsIndex(table: 'x; DROP', columns: ['a']),
      throwsArgumentError,
    );
    expect(() => FtsIndex(table: 't', columns: []), throwsArgumentError);
    expect(
      () => FtsIndex(table: 't', columns: ['a'], content: 'main.books'),
      throwsArgumentError,
    );
    expect(
      () => FtsIndex(table: 't', columns: ['a'], contentRowid: 'b.id'),
      throwsArgumentError,
    );
  });

  test('escapes quotes in tokenize', () {
    final index = FtsIndex(
      table: 't',
      columns: ['a'],
      tokenize: "unicode61 tokenchars '''-'",
    );
    expect(
      index.createTable,
      contains("tokenize = 'unicode61 tokenchars ''''''-'''"),
    );
  });
}
