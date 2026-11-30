/// One unit of a search: a bare word, or a phrase the user wrapped in double
/// quotes, optionally limited to one column (`title:potter`).
///
/// Produced by [parseSearch]. A quoted term is matched as written: it is never
/// given a prefix wildcard (see `FtsPrefix`).
final class SearchTerm {
  /// Creates a term. [text] should be non-empty and free of NUL characters;
  /// [parseSearch] guarantees both.
  const SearchTerm(this.text, {this.quoted = false, this.column});

  /// The term's text, without the surrounding quotes or column prefix.
  final String text;

  /// Whether the user wrapped the term in double quotes.
  final bool quoted;

  /// The column the user limited the term to, spelled as it was passed to
  /// [parseSearch], or `null` to search every column.
  final String? column;

  /// The number of Unicode code points in [text] — what SQLite's `trigram`
  /// tokenizer counts, as opposed to UTF-16 code units (`String.length`).
  int get length => text.runes.length;

  @override
  bool operator ==(Object other) =>
      other is SearchTerm &&
      other.text == text &&
      other.quoted == quoted &&
      other.column == column;

  @override
  int get hashCode => Object.hash(text, quoted, column);

  @override
  String toString() {
    final body = quoted ? '"$text"' : text;
    return 'SearchTerm(${column == null ? '' : '$column:'}$body)';
  }
}

/// Splits search-box [input] into [SearchTerm]s.
///
/// - Terms are separated by any Unicode whitespace.
/// - With [quotedPhrases] (the default), `"harry potter"` is one term. An
///   unclosed quote runs to the end of the input, so a phrase that is still
///   being typed behaves like a finished one. Whitespace inside a phrase is
///   collapsed to single spaces.
/// - NUL characters are removed: SQLite's FTS5 query parser treats one as the
///   end of the string and rejects the query.
/// - Repeated terms are dropped, keeping the first.
/// - At most [maxTerms] terms are returned; the rest of the input is ignored.
///   This bounds the size of the generated SQL, whatever is pasted into the
///   box.
/// - With [columns], a term written `name:text` or `name:"some phrase"`,
///   where `name` is one of [columns] in any letter case, is limited to that
///   column. Any other `x:y` is searched as text, as it is without [columns].
///
/// Returns an empty list for blank input.
List<SearchTerm> parseSearch(
  String input, {
  bool quotedPhrases = true,
  int maxTerms = defaultMaxTerms,
  Iterable<String> columns = const [],
}) {
  if (maxTerms < 1) {
    throw ArgumentError.value(maxTerms, 'maxTerms', 'must be at least 1');
  }
  final cleaned = input.contains('\u0000')
      ? input.replaceAll('\u0000', '')
      : input;
  final byName = {for (final column in columns) column.toLowerCase(): column};

  final terms = <SearchTerm>{};
  // Adds [term] unless empty; returns whether the list is full.
  bool add(SearchTerm term) {
    if (term.text.isNotEmpty) terms.add(term);
    return terms.length == maxTerms;
  }

  SearchTerm phrase(String text, {String? column}) => SearchTerm(
    text.trim().replaceAll(_whitespace, ' '),
    quoted: true,
    column: column,
  );

  SearchTerm word(String text) {
    final colon = text.indexOf(':');
    if (colon > 0 && colon < text.length - 1) {
      final column = byName[text.substring(0, colon).toLowerCase()];
      if (column != null) {
        return SearchTerm(text.substring(colon + 1), column: column);
      }
    }
    return SearchTerm(text);
  }

  if (!quotedPhrases) {
    for (final match in _word.allMatches(cleaned)) {
      if (add(word(match.group(0)!))) break;
    }
    return List.unmodifiable(terms);
  }

  final withColumns = byName.isNotEmpty;
  final pattern = withColumns ? _wordOrColumnPhrase : _wordOrPhrase;
  for (final match in pattern.allMatches(cleaned)) {
    final text = match.group(withColumns ? 2 : 1);
    if (text == null) {
      if (add(word(match.group(0)!))) break;
      continue;
    }
    final prefix = withColumns ? match.group(1) : null;
    if (prefix == null) {
      if (add(phrase(text))) break;
      continue;
    }
    final column = byName[prefix.toLowerCase()];
    if (column != null) {
      if (add(phrase(text, column: column))) break;
    } else {
      // Not a column: the word before the quote is a term of its own, as it
      // would be without `columns`.
      if (add(SearchTerm('$prefix:')) || add(phrase(text))) break;
    }
  }
  return List.unmodifiable(terms);
}

/// The default cap on the number of terms [parseSearch] returns.
const int defaultMaxTerms = 32;

final RegExp _whitespace = RegExp(r'\s+', unicode: true);
final RegExp _word = RegExp(r'\S+', unicode: true);
final RegExp _wordOrPhrase = RegExp(r'"([^"]*)"?|[^\s"]+', unicode: true);
final RegExp _wordOrColumnPhrase = RegExp(
  r'(?:([^\s":]+):)?"([^"]*)"?|[^\s"]+',
  unicode: true,
);
