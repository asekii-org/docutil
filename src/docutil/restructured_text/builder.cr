module DocUtil::RestructuredText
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

  # What a field list holds.
  enum FieldKind
    # Fields, `:name: body`.
    Field
    # Options of a command, `-f FILE  body`.
    Option
    # Footnotes and citations, `.. [1] body`.
    Footnote
  end

  # Returns a table cell: its *node* and the columns and rows it spans.
  record Cell(N), node : N, colspan : Int32 = 1, rowspan : Int32 = 1

  # Makes the nodes of reStructuredText blocks for a `Parser`. Each method
  # returns a whole block made of nodes the parser made before; the parser
  # adds the top-level blocks to its root with `#add`.
  abstract class Builder(N) < DocUtil::Builder(N)
    # Returns a new section title of *level* (1 for the outermost) showing
    # *spans*.
    abstract def heading(level : Int32, spans : Array(Span)) : N

    # Returns a new text node showing *spans*.
    abstract def text(spans : Array(Span)) : N

    # Shows *spans* in *node*, a node `#text` or `#heading` made. The parser
    # calls it when a substitution defined after its use changes the text.
    abstract def text(node : N, spans : Array(Span)) : Nil

    # Returns a new transition, a horizontal rule.
    abstract def rule : N

    # Returns a new code block showing *text* in *language*: `""` for a
    # literal block, `"python"` for a doctest block, `"rst"` for markup
    # shown as written.
    abstract def code(text : String, language : String) : N

    # Returns a new column of *children*, *gap* blank rows between them.
    abstract def column(children : Array(N), gap : Int32) : N

    # Returns a new block quote of *children*, ending with *attribution*
    # (text starting with `—`) when there is one.
    abstract def quote(children : Array(N), attribution : N?) : N

    # Returns a new list of *items*, with no blank row between them when
    # *tight*. An *ordered* list numbers them from *start*, written with
    # *enumerator* and *delimiter*.
    abstract def list(items : Array(N), tight : Bool, ordered : Bool, start : Int32,
                      enumerator : Enumerator, delimiter : Delimiter) : N

    # Returns a new field list of *kind*: each entry is a name and the
    # blocks of its body.
    abstract def fields(entries : Array({N, Array(N)}), kind : FieldKind) : N

    # Returns a new definition list: each entry is a term and the blocks of
    # its definition.
    abstract def definitions(entries : Array({N, Array(N)})) : N

    # Returns a new table of *columns* columns holding *rows*; its first
    # row is a header when *header*. A row lists only the cells that start
    # in it.
    abstract def table(columns : Int32, header : Bool, rows : Array(Array(Cell(N)))) : N

    # Returns the node showing the directive *d*, or nil to show nothing.
    # Shows it as written (`Directive#raw`) by default. A directive whose
    # method raises shows as written too.
    def directive(d : Directive(N)) : N?
      d.raw
    end
  end

  # Returns a directive, `.. name:: arguments`, as `Builder#directive` sees
  # it: its arguments, its options (the field list after the arguments)
  # and its content (the lines after them).
  class Directive(N)
    # Returns the name, in lowercase.
    getter name : String
    getter arguments : String
    getter options : Hash(String, String)
    getter content : Array(String)
    # Returns the arguments followed by the content: the body of a
    # directive whose first line is content, such as `note`.
    getter body : Array(String)
    # Returns the lines of the directive as written, its marker included.
    getter source : Array(String)

    # :nodoc:
    def initialize(@parser : Parser(N), @name : String, @arguments : String, @options : Hash(String, String),
                   @content : Array(String), @body : Array(String), @source : Array(String))
    end

    # Returns the builder making the nodes.
    def builder : Builder(N)
      @parser.builder
    end

    # Returns *lines* parsed as reStructuredText blocks.
    def nodes(lines : Array(String) = content) : Array(N)
      @parser.nodes(lines)
    end

    # Returns *lines* parsed as one node: their only block, or a column of
    # their blocks.
    def parse(lines : Array(String) = content) : N
      @parser.group(@parser.nodes(lines))
    end

    # Returns *raw*, inline reStructuredText, as a text node.
    def text(raw : String) : N
      @parser.text(raw)
    end

    # Returns the file *uri* names: relative to the parser's
    # `Parser#dir`, else to the current directory.
    def path(uri : String) : String
      @parser.path(uri)
    end

    # Returns the directive shown as written, in a code block of language
    # `"rst"`.
    def raw : N
      @parser.raw(source)
    end

    # Returns *lines* as a block quote, with the attribution a last
    # paragraph starting with `--` or `—` gives.
    def quote(lines : Array(String) = body) : N
      @parser.block_quote(lines)
    end

    # Returns the content, a two-level bullet list, as a table: one row per
    # item, one cell per subitem. The option `header-rows` counts the
    # header rows.
    def list_table : N
      @parser.list_table(self)
    end

    # Returns the content, or the file of the option `file`, read as CSV
    # into a table. Options: `delim` (`tab`, `space` or a character),
    # `header` (CSV rows put first) and `header-rows`.
    def csv_table : N
      @parser.csv_table(self)
    end
  end
end
