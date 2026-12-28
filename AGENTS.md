# docutil for agents

- `require "docutil"`: `DocUtil::Markdown::Parser(N)`,
  `DocUtil::RestructuredText::Parser(N)`, `DocUtil::Man::Parser(N)` (man
  and mdoc, detected by `.Dd`) and `DocUtil::AsciiDoc::Parser(N)`, all
  `DocUtil::Stream(N)`
  (`#feed(chunk)`), building nodes of any type `N` through a builder.
- Construct: `Markdown::Parser.new(builder, root)`;
  `RestructuredText::Parser.new(builder, root, dir = nil)` or with a block
  `{ dir }` read at each relative path; `Man::Parser` and
  `AsciiDoc::Parser` the same (`.so`, `include::`).
- Streaming: the partial last line is parsed, then taken back on the next
  `feed` (`Builder#remove` then `#destroy` on its nodes; changes such as
  `append`/`truncate` and `tight` are undone through the builder too).
  Whole and chunked input give the same tree.
- `BlockStream(N) < Stream(N)`: shared base of the reStructuredText, man
  and AsciiDoc parsers; gives each its constructors, `builder` and `dir`
  (`macro inherited`), the line buffer and `commit(elements, keep)` for
  `sync`.
- `#regions : Array(Region)` on every parser gives the source lines of the
  top-level blocks read so far, the unsettled ones included.
- `Builder#locate(node, line)` (no-op by default) gives a top-level node's
  first source line before `add`, and again when an earlier line joins it.
  Blocks without a region are not located.
- `Region(kind : RegionKind, first, last)`: rows from 0, `last` inclusive,
  no blank lines at the ends. An `Element` passed to `commit` needs `kind`,
  `first` and `last`; `Stream#feed` counts `@row`, `BlockStream#push` keeps
  it per line. Parsers set the kind after nested parsing (`tag`), so the
  outermost block wins.
- `DocUtil::Builder(N)`: `add(parent, child)`, `remove(parent, child)`,
  `destroy(node)` (no-op by default).
- `Markdown::Builder(N)`: `code(language?)`, `append`, `bytesize`,
  `truncate`, `quote`, `heading(level, spans)`, `rule`, `text`,
  `text(node, spans)`, `list(ordered, start)`, `item(tight)`,
  `tight(list, items, tight)`, `table(aligns)`, `add_row(table, cells)`,
  `rows`, `truncate_rows`. Blocks are added to parents by the parser.
  `front_matter(text) : N?` (nil by default) gets the YAML of a leading
  `---` block unparsed; it shows as Markdown until its closing line, and
  has the region `FrontMatter`.
- `BlockBuilder(N)` returns whole blocks: `heading(level, spans)` (1 =
  outermost), `text(spans)`, `rule`, `code(text, language)` (`""` none),
  `column(children, gap)`, `quote(children, attribution?)`, `list(items,
  tight, ordered, start, enumerator, delimiter)` (`DocUtil::Enumerator`,
  `DocUtil::Delimiter`), `definitions(entries)`, `table(columns, header,
  rows)` (`DocUtil::Cell(N)` with `colspan`, `rowspan`, `align`);
  defaults `meta(entries) : N?` (nil), `admonition(kind, children)`,
  `titled(spans, node)`.
- `RestructuredText::Builder(N) < BlockBuilder(N)`: `text(node, spans)`
  (late substitutions), `fields(entries, kind)` (`FieldKind` `Field`,
  `Option`, `Footnote`), `directive(d) : N?` (default: admonitions, else
  `d.raw`); code languages `"python"` doctest, `"rst"` shown as written.
- `Man::Builder(N) < BlockBuilder(N)`: `macro(m : Man::Macro) : N?`
  (`name`, `arguments`) for unknown macros, nil by default.
- `AsciiDoc::Builder(N) < BlockBuilder(N)`: `block(b : AsciiDoc::Block(N))
  : N?` for block macros and styled blocks (`name`, `target`,
  `attributes`, `id`, `roles`, `content`, `source`, `nodes`, `parse`,
  `text`, `path`, `raw`); code language `"asciidoc"` shown as written.
- `Directive(N)`: `name` (lowercase), `arguments`, `options`, `content`,
  `body`, `source`, `builder`, `nodes`, `parse`, `text`, `path`, `raw`,
  `quote`, `list_table`, `csv_table`.
- Inline: `Span(text, marks, target)` (`target` the destination of a
  Markdown link, image or autolink, else nil; images are `Link | Image`), `Mark` flags `Bold Italic
  Struck Code Link Note Highlight Super Sub Image`, `Align` `Start Center End`;
  `Man::Inline.spans(raw, strings)`, `AsciiDoc::Inline.spans(raw,
  attributes)`.
- Example builders: `spec/spec_helper.cr`. Run `crystal spec`.
- Guides in `guides/`: `builders.rst`, `markdown.rst`,
  `restructured_text.rst`, `man.rst`, `asciidoc.rst`, `parsers.rst` (subclassing `Stream(N)`:
  `line`/`save`/`restore`, undo through `add`/`swap`/`log` while
  `live?`, `sync` once per feed). Every guide starts with a comment
  holding `title`, `description` and `tags` as YAML front matter.
