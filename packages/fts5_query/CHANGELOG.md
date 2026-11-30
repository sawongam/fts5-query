## 1.1.0

- `FtsIndex`: the `CREATE VIRTUAL TABLE` statement and, for an
  external-content table, the insert, delete and update triggers that keep it
  in sync; plus `rebuild`, `drop`, and `filter()` with the tokenizer inferred
  from `tokenize`.
- `FtsFilter(columnSearch: true)`: `title:potter` and `title:"a phrase"`
  limit a term to one of the filter's columns, through the index and the
  `LIKE` fallback alike. Off by default.
- `parseSearch(columns: ...)` and `SearchTerm.column`.

## 1.0.0

- Initial release.
- `FtsFilter`: turns search-box text into a `WHERE` condition (`where`), a
  rowid subquery (`subquery`) or a bare condition over the FTS5 table
  (`condition`), with every value bound as an argument.
- Trigram tables: terms shorter than the index can hold fall back to `LIKE`,
  or to `GLOB` on `case_sensitive 1` tables.
- Word tables (`unicode61`, `porter`, `ascii`): prefix matching with
  `FtsPrefix.none`, `last` or `all`.
- `FtsCombine.all` / `any`, quoted phrases, a cap on the number of terms.
- Identifiers are validated; malformed ones throw `ArgumentError`.
- `FtsClause.render` for numbered placeholders, `writeTo` for query builders,
  `canRank` for relevance ordering.
- `parseSearch` and `Fts5Syntax` as standalone building blocks.
