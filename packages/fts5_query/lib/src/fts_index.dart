import 'fts_filter.dart';
import 'fts_tokenizer.dart';
import 'search_terms.dart';
import 'sql_identifier.dart';

/// The SQL that creates an FTS5 table and, for an external-content table, the
/// triggers that keep it in step with its content table.
///
/// ```dart
/// final booksIndex = FtsIndex(
///   table: 'books_fts',
///   columns: ['title', 'author'],
///   content: 'books',
///   contentRowid: 'id',
///   tokenize: 'trigram remove_diacritics 1',
/// );
///
/// for (final statement in booksIndex.create) {
///   db.execute(statement);
/// }
/// db.execute(booksIndex.rebuild); // index rows that already exist
///
/// final bookSearch = booksIndex.filter();
/// ```
///
/// Like `FtsFilter`, every name is a **trusted identifier** written into the
/// SQL, checked to be a plain or double-quoted identifier.
final class FtsIndex {
  /// Describes the FTS5 [table] over [columns].
  ///
  /// With [content], the table is an external-content table over that table
  /// in the same schema, whose columns of the same names are indexed and
  /// whose [contentRowid] (its `rowid` or `INTEGER PRIMARY KEY`) is the FTS
  /// rowid. Without it, the FTS5 table stores its own copy of the text.
  ///
  /// [tokenize] is the table's `tokenize` option, such as `'trigram'`,
  /// `'trigram remove_diacritics 1'` or `'porter unicode61'`.
  ///
  /// Throws an [ArgumentError] if an identifier is malformed or [columns] is
  /// empty.
  FtsIndex({
    required String table,
    required Iterable<String> columns,
    String? content,
    String contentRowid = 'rowid',
    this.tokenize = 'trigram',
  }) : table = checkIdentifier(table, 'table', maxParts: 2),
       columns = List.unmodifiable([
         for (final column in columns) checkIdentifier(column, 'columns'),
       ]),
       content = content == null ? null : checkIdentifier(content, 'content'),
       contentRowid = checkIdentifier(contentRowid, 'contentRowid') {
    if (this.columns.isEmpty) {
      throw ArgumentError.value(columns, 'columns', 'must not be empty');
    }
  }

  /// The FTS5 table, as written into the SQL; may be schema-qualified.
  final String table;

  /// The indexed columns, as written into the SQL.
  final List<String> columns;

  /// The content table, or `null` when the FTS5 table stores its own text.
  final String? content;

  /// The content table's rowid column.
  final String contentRowid;

  /// The table's `tokenize` option.
  final String tokenize;

  /// `CREATE VIRTUAL TABLE IF NOT EXISTS ... USING fts5(...)`.
  String get createTable {
    final options = [
      ...columns,
      if (content case final content?) ...[
        'content = ${_literal(unquote(content))}',
        if (contentRowid != 'rowid')
          'content_rowid = ${_literal(unquote(contentRowid))}',
      ],
      'tokenize = ${_literal(tokenize)}',
    ];
    return 'CREATE VIRTUAL TABLE IF NOT EXISTS $table USING fts5(\n'
        '  ${options.join(',\n  ')}\n'
        ')';
  }

  /// The `AFTER INSERT`, `AFTER DELETE` and `AFTER UPDATE` triggers that copy
  /// changes to [content] into the index, or nothing without [content].
  List<String> get triggers {
    final content = this.content;
    if (content == null) return const [];
    // Statements inside a trigger cannot name a schema, so the body uses the
    // bare table name, and the trigger is created in the table's schema.
    final name = lastPart(table);
    String values(String row) => [
      for (final column in [contentRowid, ...columns]) '$row.$column',
    ].join(', ');
    final insert =
        'INSERT INTO $name (rowid, ${columns.join(', ')}) '
        'VALUES (${values('new')});';
    final delete =
        "INSERT INTO $name ($name, rowid, ${columns.join(', ')}) "
        "VALUES ('delete', ${values('old')});";
    return [
      'CREATE TRIGGER IF NOT EXISTS ${_trigger('ai')} '
          'AFTER INSERT ON $content BEGIN\n  $insert\nEND',
      'CREATE TRIGGER IF NOT EXISTS ${_trigger('ad')} '
          'AFTER DELETE ON $content BEGIN\n  $delete\nEND',
      'CREATE TRIGGER IF NOT EXISTS ${_trigger('au')} '
          'AFTER UPDATE ON $content BEGIN\n  $delete\n  $insert\nEND',
    ];
  }

  /// [createTable] followed by [triggers]: everything to run, in order, to
  /// set the index up. Each statement is idempotent.
  List<String> get create => [createTable, ...triggers];

  /// Rebuilds the index from [content]: run it once after [create] when the
  /// content table already has rows.
  String get rebuild {
    final name = lastPart(table);
    return "INSERT INTO $table ($name) VALUES ('rebuild')";
  }

  /// Drops the triggers and the table, if they exist.
  List<String> get drop => [
    if (content != null)
      for (final suffix in ['ai', 'ad', 'au'])
        'DROP TRIGGER IF EXISTS ${_trigger(suffix)}',
    'DROP TABLE IF EXISTS $table',
  ];

  /// The [FtsTokenizer] that matches [tokenize]: `trigram`, case-sensitive
  /// when it has `case_sensitive 1`, or a word tokenizer otherwise.
  FtsTokenizer get tokenizer {
    final words = tokenize
        .toLowerCase()
        .replaceAll(RegExp('["\'`]'), '')
        .split(RegExp(r'\s+'))
        .where((word) => word.isNotEmpty)
        .toList();
    if (words.firstOrNull != 'trigram') return const FtsTokenizer.words();
    var caseSensitive = false;
    for (var i = 1; i + 1 < words.length; i++) {
      if (words[i] == 'case_sensitive') caseSensitive = words[i + 1] == '1';
    }
    return FtsTokenizer.trigram(caseSensitive: caseSensitive);
  }

  /// An [FtsFilter] over this index, searching [columns] (all of them by
  /// default) with the [tokenizer] that matches [tokenize] unless one is
  /// given.
  FtsFilter filter({
    Iterable<String>? columns,
    FtsTokenizer? tokenizer,
    FtsCombine combine = FtsCombine.all,
    bool quotedPhrases = true,
    int maxTerms = defaultMaxTerms,
    bool columnSearch = false,
  }) => FtsFilter(
    table: table,
    columns: columns ?? this.columns,
    tokenizer: tokenizer ?? this.tokenizer,
    combine: combine,
    quotedPhrases: quotedPhrases,
    maxTerms: maxTerms,
    columnSearch: columnSearch,
  );

  /// `<schema>.<table>_<suffix>`, quoted if the table name is.
  String _trigger(String suffix) {
    final parts = table == lastPart(table)
        ? const <String>[]
        : [table.substring(0, table.length - lastPart(table).length - 1)];
    final name = lastPart(table);
    final trigger = name.startsWith('"')
        ? '"${unquote(name).replaceAll('"', '""')}_$suffix"'
        : '${name}_$suffix';
    return [...parts, trigger].join('.');
  }

  @override
  String toString() =>
      'FtsIndex(table: $table, columns: $columns, content: $content, '
      'tokenize: $tokenize)';
}

String _literal(String value) => "'${value.replaceAll("'", "''")}'";
