import 'package:fts5_query/fts5_query.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

void main() {
  group('parseSearch with columns', () {
    List<SearchTerm> parse(String input, {bool quotedPhrases = true}) =>
        parseSearch(
          input,
          columns: ['title', 'author'],
          quotedPhrases: quotedPhrases,
        );

    test('limits a word to a column, in any letter case', () {
      expect(parse('title:potter Author:rowling'), [
        const SearchTerm('potter', column: 'title'),
        const SearchTerm('rowling', column: 'author'),
      ]);
    });

    test('limits a quoted phrase to a column', () {
      expect(parse('title:"harry  potter" x'), [
        const SearchTerm('harry potter', quoted: true, column: 'title'),
        const SearchTerm('x'),
      ]);
      expect(parse('title:"half typed'), [
        const SearchTerm('half typed', quoted: true, column: 'title'),
      ]);
    });

    test('anything else with a colon stays text', () {
      expect(parse('isbn:123 10:30 title: :x c++:'), [
        const SearchTerm('isbn:123'),
        const SearchTerm('10:30'),
        const SearchTerm('title:'),
        const SearchTerm(':x'),
        const SearchTerm('c++:'),
      ]);
      expect(parse('isbn:"12 3"'), [
        const SearchTerm('isbn:'),
        const SearchTerm('12 3', quoted: true),
      ]);
      expect(parse('title:""'), isEmpty);
    });

    test('splits only on the first colon', () {
      expect(parse('title:a:b'), [const SearchTerm('a:b', column: 'title')]);
    });

    test('works without quoted phrases', () {
      expect(parse('title:"x"', quotedPhrases: false), [
        const SearchTerm('"x"', column: 'title'),
      ]);
    });

    test('without columns, nothing changes', () {
      expect(parseSearch('title:potter title:"a b"'), [
        const SearchTerm('title:potter'),
        const SearchTerm('title:'),
        const SearchTerm('a b', quoted: true),
      ]);
    });

    test('counts toward maxTerms', () {
      expect(parseSearch('isbn:"x" y', columns: ['title'], maxTerms: 1), [
        const SearchTerm('isbn:'),
      ]);
    });
  });

  group('FtsFilter.columnSearch', () {
    late Database db;

    setUp(() {
      db = sqlite3.openInMemory();
      db.execute('''
        CREATE TABLE books (id INTEGER PRIMARY KEY, title TEXT, author TEXT);
        CREATE VIRTUAL TABLE books_fts USING fts5(
          title, author, content='books', content_rowid='id',
          tokenize = 'trigram'
        );
        CREATE TRIGGER books_ai AFTER INSERT ON books BEGIN
          INSERT INTO books_fts (rowid, title, author)
          VALUES (new.id, new.title, new.author);
        END;
      ''');
      final insert = db.prepare('INSERT INTO books VALUES (?, ?, ?)');
      for (final row in [
        [1, 'Harry Potter', 'J. K. Rowling'],
        [2, 'Potter Biography', 'Ann Smith'],
        [3, 'Pi', 'Yann Martel'],
        [4, 'Life', 'Pi Potter'],
        [5, '10:30 Train', 'Anon'],
      ]) {
        insert.execute(row);
      }
      insert.close();
    });
    tearDown(() => db.close());

    Set<int> search(FtsFilter filter, String input) {
      final clause = filter.where(input, rowid: 'b.id');
      return {
        for (final row in db.select(
          'SELECT b.id FROM books b'
          '${clause == null ? '' : ' WHERE ${clause.sql}'}',
          clause?.arguments ?? const [],
        ))
          row.columnAt(0) as int,
      };
    }

    final filter = FtsFilter(
      table: 'books_fts',
      columns: ['title', 'author'],
      columnSearch: true,
    );

    test('a column term searches that column only', () {
      expect(search(filter, 'potter'), {1, 2, 4});
      expect(search(filter, 'title:potter'), {1, 2});
      expect(search(filter, 'AUTHOR:potter'), {4});
      expect(search(filter, 'author:"pi potter"'), {4});
    });

    test('mixes with ordinary terms', () {
      expect(search(filter, 'title:potter rowling'), {1});
      expect(search(filter, 'author:smith potter'), {2});
    });

    test('short terms use LIKE on that column only', () {
      expect(search(filter, 'pi'), {3, 4});
      expect(search(filter, 'title:pi'), {3});
      expect(search(filter, 'author:pi'), {4});
      expect(search(filter, 'author:pi life'), {4});
    });

    test('combine any', () {
      final any = FtsFilter(
        table: 'books_fts',
        columns: ['title', 'author'],
        columnSearch: true,
        combine: FtsCombine.any,
      );
      expect(search(any, 'title:life author:martel'), {3, 4});
      expect(search(any, 'title:pi author:smith'), {2, 3});
    });

    test('word tables complete the last term within its column', () {
      db.execute('''
        CREATE VIRTUAL TABLE words_fts USING fts5(
          title, author, content='books', content_rowid='id'
        );
        INSERT INTO words_fts (words_fts) VALUES ('rebuild');
      ''');
      final words = FtsFilter(
        table: 'words_fts',
        columns: ['title', 'author'],
        tokenizer: const FtsTokenizer.words(),
        columnSearch: true,
      );
      expect(search(words, 'title:pott'), {1, 2});
      expect(search(words, 'author:pott'), {4});
    });

    test('off by default: the prefix is searched as text', () {
      final plain = FtsFilter(table: 'books_fts', columns: ['title', 'author']);
      expect(search(plain, 'title:potter'), isEmpty);
      expect(search(plain, '10:30'), {5});
      expect(search(filter, '10:30'), {5});
    });

    test('only searched columns can be named', () {
      final titles = FtsFilter(
        table: 'books_fts',
        columns: ['title'],
        columnSearch: true,
      );
      expect(titles.terms('author:potter'), [
        const SearchTerm('author:potter'),
      ]);
    });

    test('the clause for a column term', () {
      final clause = filter.condition('title:potter rowling')!;
      expect(clause.sql, 'books_fts MATCH ?');
      expect(clause.arguments, [
        '{"title"} : ("potter") AND {"title" "author"} : ("rowling")',
      ]);
      expect(clause.canRank, isTrue);
    });
  });
}
