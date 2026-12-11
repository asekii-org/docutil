module DocUtil
  # How an enumerated list counts its items.
  enum Enumerator
    # 1, 2, 3
    Arabic
    # a, b, c
    LowerAlpha
    # A, B, C
    UpperAlpha
    # i, ii, iii
    LowerRoman
    # I, II, III
    UpperRoman
  end

  # What follows or surrounds the number of an enumerated list item.
  enum Delimiter
    # `1.`
    Period
    # `1)`
    Paren
    # `(1)`
    Parens
  end

  # Returns a table cell: its *node*, the columns and rows it spans and the
  # alignment of its content.
  record Cell(N), node : N, colspan : Int32 = 1, rowspan : Int32 = 1, align : Align = Align::Start

  # Makes whole blocks of nodes for the parsers that build them at once:
  # `RestructuredText::Parser`, `Man::Parser` and `AsciiDoc::Parser`. Each
  # method returns a new block made of nodes made before; the parser adds
  # the top-level blocks to its root with `#add`.
  #
  # The block methods are the same for every language, so one module can
  # implement them for the builders of several.
  abstract class BlockBuilder(N) < Builder(N)
    # Returns a new section title of *level* (1 for the outermost) showing
    # *spans*.
    abstract def heading(level : Int32, spans : Array(Span)) : N

    # Returns a new text node showing *spans*: a paragraph, a term, a label.
    abstract def text(spans : Array(Span)) : N

    # Returns a new horizontal rule.
    abstract def rule : N

    # Returns a new code block showing *text* in *language*, `""` when it
    # has none.
    abstract def code(text : String, language : String) : N

    # Returns a new column of *children*, *gap* blank rows between them.
    abstract def column(children : Array(N), gap : Int32) : N

    # Returns a new block quote or indented block of *children*, ending
    # with *attribution* (text starting with `—`) when there is one.
    abstract def quote(children : Array(N), attribution : N?) : N

    # Returns a new list of *items*, with no blank row between them when
    # *tight*. An *ordered* list numbers them from *start*, written with
    # *enumerator* and *delimiter*.
    abstract def list(items : Array(N), tight : Bool, ordered : Bool, start : Int32,
                      enumerator : Enumerator, delimiter : Delimiter) : N

    # Returns a new definition list: each entry is a term and the blocks of
    # its definition.
    abstract def definitions(entries : Array({N, Array(N)})) : N

    # Returns a new table of *columns* columns holding *rows*; its first
    # row is a header when *header*. A row lists only the cells that start
    # in it.
    abstract def table(columns : Int32, header : Bool, rows : Array(Array(Cell(N)))) : N

    # Returns the node showing the metadata of a document, such as the
    # name, section and date of a manual page, or nil to show nothing.
    # Each entry is a name and its value. Shows nothing by default.
    def meta(entries : Array({String, String})) : N?
    end

    # Returns a new admonition of *kind* (`"note"`, `"warning"`, …,
    # lowercase) holding *children*. By default, a quote led by the kind in
    # bold.
    def admonition(kind : String, children : Array(N)) : N
      quote([text([Span.new(kind.capitalize, Mark::Bold)])] + children, nil)
    end

    # Returns *node* under its title, *spans*. By default, a column of the
    # title's text and *node*.
    def titled(spans : Array(Span), node : N) : N
      column([text(spans), node], 0)
    end
  end
end
