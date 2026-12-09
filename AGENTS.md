# docutil for agents

- `require "docutil"`: `DocUtil::Markdown::Parser(N)` and
  `DocUtil::RestructuredText::Parser(N)`, both `DocUtil::Stream(N)`
  (`#feed(chunk)`), building nodes of any type `N` through a builder.
- Construct: `Markdown::Parser.new(builder, root)`;
  `RestructuredText::Parser.new(builder, root, dir = nil)` or with a block
  `{ dir }` read at each relative path.
- Streaming: the partial last line is parsed, then taken back on the next
  `feed` (`Builder#remove` then `#destroy` on its nodes; changes such as
  `append`/`truncate` and `tight` are undone through the builder too).
  Whole and chunked input give the same tree.
- `DocUtil::Builder(N)`: `add(parent, child)`, `remove(parent, child)`,
  `destroy(node)` (no-op by default).
- `Markdown::Builder(N)`: `code(language?)`, `append`, `bytesize`,
  `truncate`, `quote`, `heading(level, spans)`, `rule`, `text`,
  `text(node, spans)`, `list(ordered, start)`, `item(tight)`,
  `tight(list, items, tight)`, `table(aligns)`, `add_row(table, cells)`,
  `rows`, `truncate_rows`. Blocks are added to parents by the parser.
- `RestructuredText::Builder(N)` returns whole blocks: `heading(level,
  spans)` (1 = outermost), `text(spans)`, `text(node, spans)` (late
  substitutions), `rule`, `code(text, language)` (`""` literal,
  `"python"` doctest, `"rst"` shown as written), `column(children, gap)`,
  `quote(children, attribution?)`, `list(items, tight, ordered, start,
  enumerator, delimiter)`, `fields(entries, kind)` (`FieldKind` `Field`,
  `Option`, `Footnote`), `definitions(entries)`, `table(columns, header,
  rows)` (`Cell(N)` with `colspan`, `rowspan`), `directive(d) : N?`.
- `Directive(N)`: `name` (lowercase), `arguments`, `options`, `content`,
  `body`, `source`, `builder`, `nodes`, `parse`, `text`, `path`, `raw`,
  `quote`, `list_table`, `csv_table`.
- Inline: `Span(text, marks)`, `Mark` flags `Bold Italic Struck Code Link
  Note`, `Align` `Start Center End`.
- Example builders: `spec/spec_helper.cr`. Run `crystal spec`.
- Guides in `guides/`: `builders.rst`, `markdown.rst`,
  `restructured_text.rst`, `parsers.rst` (subclassing `Stream(N)`:
  `line`/`save`/`restore`, undo through `add`/`swap`/`log` while
  `live?`, `sync` once per feed).
