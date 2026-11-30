# fts5_query

[![fts5_query](https://img.shields.io/pub/v/fts5_query.svg?label=fts5_query&cacheSeconds=3600)](https://pub.dev/packages/fts5_query)
[![drift_fts5_query](https://img.shields.io/pub/v/drift_fts5_query.svg?label=drift_fts5_query&cacheSeconds=3600)](https://pub.dev/packages/drift_fts5_query)

**Safe SQLite full-text search for Dart, Flutter and drift.** Turn whatever a
user types into a search box into a bound, injection-proof FTS5 filter, with
no syntax errors, no surprises and no hand-written escaping.

```dart
final bookSearch = FtsFilter(table: 'books_fts', columns: ['title', 'author']);

final clause = bookSearch.where(searchBoxText, rowid: 'b.id');
db.select(
  'SELECT * FROM books b${clause == null ? '' : ' WHERE ${clause.sql}'}',
  clause?.arguments ?? const [],
);
```

## The problem

`WHERE books_fts MATCH ?` looks safe, since the text is bound. But FTS5 parses
that text as a query language, so ordinary search-box input breaks it:

| The user types | Plain `MATCH ?` | With `fts5_query` |
| --- | --- | --- |
| `c++` | syntax error | finds "C++ Primer" |
| `"unclosed` | `unterminated string` | a phrase still being typed |
| `rock AND` / `NEAR(` | syntax error, or a different query | searched as text |
| `pi` on a trigram table | matches **nothing** | found, through a `LIKE` fallback |
| `100%` in a `LIKE` search | `%` is a wildcard | matches a literal `%` |
| A pasted 10,000-word essay | a 10,000-term query | capped at 32 terms |

`fts5_query` quotes every term, escapes every pattern and binds every value,
so no input can break the query or change what it means.

## What you get

- **Search-box behaviour out of the box.** Every word must match, in any
  column, in any order. `"quoted words"` form a phrase.
- **Trigram tables that work.** Terms too short for the index (`pi`, `C#`)
  fall back to `LIKE` over the same columns, automatically.
- **Prefix matching** on word tokenizers (`unicode61`, `porter`), so
  `harry pot` finds "Harry Potter" as the user types.
- **Column search, opt-in.** `title:potter` or `author:"j k rowling"` limits a
  term to one column. Only the columns you list can be named.
- **Schema in one call.** `FtsIndex` writes the `CREATE VIRTUAL TABLE` and the
  insert, update and delete triggers that keep the index in sync.
- **Ranking and highlighting** with `rank`, `highlight()` and `snippet()`.
- **Works with any driver.** `sqlite3`, `sqflite`, drift, or any SQL string,
  with `?` or numbered placeholders.
- **Tested against real SQLite**, not just string comparisons.

## Packages

| Package | Use it with | |
| --- | --- | --- |
| [`fts5_query`](packages/fts5_query) | `sqlite3`, `sqflite`, `sqflite_common_ffi`, raw SQL | Pure Dart, zero dependencies |
| [`drift_fts5_query`](packages/drift_fts5_query) | [drift](https://pub.dev/packages/drift) | Typed `Expression`s for the query builder |

```yaml
dependencies:
  fts5_query: ^1.1.0
  # or, with drift:
  drift_fts5_query: ^1.0.0
```

With drift, the search is one line in the query builder:

```dart
final books = await (select(db.books)
      ..where((b) => bookSearch.matches(searchBoxText, rowid: b.id)))
    .get();
```

Full guides with setup, configuration and the edge cases worth knowing are in
each package's README.

## Development

A [pub workspace](https://dart.dev/tools/pub/workspaces); Dart 3.11 or later.

```sh
dart pub get
(cd packages/drift_fts5_query && dart run build_runner build)  # test database
dart format packages
dart analyze --fatal-infos packages
(cd packages/fts5_query && dart test)
(cd packages/drift_fts5_query && dart test)
```

The tests run against a real SQLite with FTS5, which the `sqlite3` package
builds for them.
