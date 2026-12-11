module DocUtil::RestructuredText
  # What a field list holds.
  enum FieldKind
    # Fields, `:name: body`.
    Field
    # Options of a command, `-f FILE  body`.
    Option
    # Footnotes and citations, `.. [1] body`.
    Footnote
  end

  # Makes the nodes of reStructuredText blocks for a `Parser`: the blocks
  # of `DocUtil::BlockBuilder`, field lists and directives. Code blocks
  # have the language `""` for a literal block, `"python"` for a doctest
  # block and `"rst"` for markup shown as written.
  abstract class Builder(N) < DocUtil::BlockBuilder(N)
    # The directives shown as `#admonition` by default.
    private ADMONITIONS = {"attention", "caution", "danger", "error", "hint", "important", "note", "tip", "warning"}

    # Shows *spans* in *node*, a node `#text` or `#heading` made. The parser
    # calls it when a substitution defined after its use changes the text.
    abstract def text(node : N, spans : Array(Span)) : Nil

    # Returns a new field list of *kind*: each entry is a name and the
    # blocks of its body.
    abstract def fields(entries : Array({N, Array(N)}), kind : FieldKind) : N

    # Returns the node showing the directive *d*, or nil to show nothing.
    # By default, the standard admonitions (`note`, `warning`, …) show as
    # `#admonition` and other directives as written (`Directive#raw`). A
    # directive whose method raises shows as written too.
    def directive(d : Directive(N)) : N?
      ADMONITIONS.includes?(d.name) ? admonition(d.name, d.nodes(d.body)) : d.raw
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
