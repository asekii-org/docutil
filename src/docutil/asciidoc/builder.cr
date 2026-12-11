module DocUtil::AsciiDoc
  # Makes the nodes of AsciiDoc blocks for a `Parser`: the blocks of
  # `DocUtil::BlockBuilder` and the blocks `#block` shows. Code blocks have
  # the language of `[source,language]`, or `""`; `#meta` gets the
  # document header (author, email, revision).
  abstract class Builder(N) < DocUtil::BlockBuilder(N)
    # Returns the node showing *b*, a block the parser leaves to the
    # builder, or nil to show nothing. By default example, sidebar and open
    # blocks show their content (`Block#parse`), and other blocks as
    # written (`Block#raw`). A block whose method raises shows as written
    # too.
    def block(b : Block(N)) : N?
      case b.name
      when "example", "sidebar", "open" then b.parse
      else                                   b.raw
      end
    end
  end

  # Returns a block the parser leaves to `Builder#block`: a delimited
  # example (`====`), sidebar (`****`), open (`--`) or passthrough (`++++`)
  # block, or a block macro (`name::target[attributes]`).
  class Block(N)
    # Returns the name: `"example"`, `"sidebar"`, `"pass"`, the style of an
    # open block (`"open"` without one), or the name of a block macro
    # (`"image"`, `"toc"`, …).
    getter name : String
    # Returns the target of a block macro, `""` for a delimited block.
    getter target : String
    # Returns the attributes: named ones by name, positional ones by their
    # position from `"1"`.
    getter attributes : Hash(String, String)
    getter id : String?
    getter roles : Array(String)
    # Returns the lines between the delimiters, empty for a block macro.
    getter content : Array(String)
    # Returns the lines of the block as written, its attribute lines
    # included.
    getter source : Array(String)

    # :nodoc:
    def initialize(@parser : Parser(N), @name : String, @target : String, @attributes : Hash(String, String),
                   @id : String?, @roles : Array(String), @content : Array(String), @source : Array(String))
    end

    # Returns the builder making the nodes.
    def builder : Builder(N)
      @parser.builder
    end

    # Returns *lines* parsed as AsciiDoc blocks.
    def nodes(lines : Array(String) = content) : Array(N)
      @parser.nodes(lines)
    end

    # Returns *lines* parsed as one node: their only block, or a column of
    # their blocks.
    def parse(lines : Array(String) = content) : N
      @parser.group(@parser.nodes(lines))
    end

    # Returns *raw*, inline AsciiDoc, as a text node.
    def text(raw : String) : N
      @parser.text(raw)
    end

    # Returns the file *uri* names: relative to the parser's
    # `Parser#dir`, else to the current directory.
    def path(uri : String) : String
      @parser.path(uri)
    end

    # Returns the block shown as written, in a code block of language
    # `"asciidoc"`.
    def raw : N
      @parser.raw(source)
    end
  end
end
