# docutil

Streaming Markdown, reStructuredText, man page and AsciiDoc parsers for
Crystal that build the nodes of any tree. Feed text in chunks as it arrives; the parser builds
blocks through a `Builder` you write, and takes back the nodes of the
partial last line when more text comes, so streamed and whole input give
the same tree.

- Markdown: CommonMark blocks, GFM tables and strikethrough, YAML front
  matter (skipped, or handed to your builder as text); inline
  emphasis, code, links, autolinks, escapes, entities and hard breaks.
- reStructuredText: the Docutils blocks (sections, lists, field, option
  and definition lists, literal and doctest blocks, line blocks, quotes,
  grid and simple tables, footnotes, citations, substitutions, comments)
  and directives, which your builder shows.
- Man pages: man(7) and mdoc(7) with the roff requests pages use
  (strings, conditionals, `.so`, fill modes) and tbl tables.
- AsciiDoc: the Asciidoctor document header, attributes, sections,
  delimited blocks, admonitions, lists, tables, block macros, includes
  and conditionals; block macros and styled blocks your builder shows.

No dependencies.

## Installation

```yaml
dependencies:
  docutil:
    github: asekii-org/docutil
```

## Usage

```crystal
require "docutil"

class MyBuilder < DocUtil::Markdown::Builder(MyNode)
  # add, remove, heading, text, list, table, … (see below)
end

parser = DocUtil::Markdown::Parser.new(MyBuilder.new, root)
parser.feed("# Title\n\nSome *text")
parser.feed("* and more.\n") # the partial paragraph is rebuilt
```

A builder is generic in the node type `N`. Every builder implements
`add(parent, child)` and `remove(parent, child)`; `destroy(node)` is
called on nodes taken back and does nothing by default.

- `DocUtil::Markdown::Builder(N)` makes code blocks (appended to as lines
  arrive), quotes, headings, rules, text, lists and tables.
- `DocUtil::BlockBuilder(N)` makes whole blocks: headings, text, code,
  columns, quotes, lists, definitions, tables, and by default metadata,
  admonitions and titled blocks. Its subclasses add what each language
  needs:
  - `DocUtil::RestructuredText::Builder(N)`: fields and directives.
  - `DocUtil::Man::Builder(N)`: `macro(m)` for macros the parser does
    not know (nil by default).
  - `DocUtil::AsciiDoc::Builder(N)`: `block(b)` for block macros and
    styled blocks.

Inline markup reaches the builder as `Array(DocUtil::Span)`: text with
`DocUtil::Mark` flags (`Bold`, `Italic`, `Struck`, `Code`, `Link`,
`Note`, `Highlight`, `Super`, `Sub`). `DocUtil::Markdown::Inline.spans(raw)`,
`DocUtil::RestructuredText::Inline.spans(text, subs)`,
`DocUtil::Man::Inline.spans(raw, strings)` and
`DocUtil::AsciiDoc::Inline.spans(raw, attributes)` parse inline markup
alone.

reStructuredText directives reach `Builder#directive(d)`, which returns a
node or nil; the default shows the standard admonitions with
`admonition` and any other directive as written (`d.raw`), and so does
one that raises. A `Directive` parses its content with `#nodes`,
`#parse` and `#text`, resolves files with `#path` (relative to the
parser's `dir`), and builds the standard `#quote`, `#list_table` and
`#csv_table`.

AsciiDoc block macros (`name::target[attributes]`) and styled delimited
blocks reach `Builder#block(b)` the same way: a `Block` has its `name`,
`target`, `attributes`, `content`, and parses with `#nodes`, `#parse`
and `#text`. The man and AsciiDoc parsers take the same `dir` as the
reStructuredText one, for `.so` and `include::`.

`spec/spec_helper.cr` has a complete builder of each kind.

## Guides

- [Building trees](guides/builders.rst): feeding text, the base builder,
  inline marks, testing a builder
- [Markdown](guides/markdown.rst): what the parser reads and how it
  builds, with an HTML builder
- [reStructuredText](guides/restructured_text.rst): blocks, directives,
  substitutions, with an HTML builder
- [Man pages](guides/man.rst): man and mdoc, roff requests, tbl
- [AsciiDoc](guides/asciidoc.rst): blocks, attributes, the `block` hook
- [Writing parsers](guides/parsers.rst): a parser of your own on
  `DocUtil::Stream`: lines, undo, `sync`, two strategies, an example

## Contributing

1. Fork it (<https://github.com/asekii-org/docutil/fork>)
2. Create your feature branch (`git checkout -b my-new-feature`)
3. Commit your changes (`git commit -am 'Add some feature'`)
4. Push to the branch (`git push origin my-new-feature`)
5. Create a new Pull Request

## License

MIT
