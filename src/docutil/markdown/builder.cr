module DocUtil::Markdown
  # Makes the nodes of Markdown blocks for a `Parser`. A paragraph and a
  # table cell are text nodes; the parser adds the blocks to their
  # parents with `#add`.
  abstract class Builder(N) < DocUtil::Builder(N)
    # Returns a new code block, fenced with *language* or indented (nil).
    abstract def code(language : String?) : N

    # Adds *text* to the end of the code in *block*.
    abstract def append(block : N, text : String) : Nil

    # Returns the size in bytes of the code in *block*.
    abstract def bytesize(block : N) : Int32

    # Cuts the code in *block* back to *size* bytes.
    abstract def truncate(block : N, size : Int32) : Nil

    # Returns a new block quote.
    abstract def quote : N

    # Returns a new heading of *level* (1 to 6) showing *spans*.
    abstract def heading(level : Int32, spans : Array(Span)) : N

    # Returns a new thematic break.
    abstract def rule : N

    # Returns a new text node, empty until `#text` sets it.
    abstract def text : N

    # Shows *spans* in *node*, a text node.
    abstract def text(node : N, spans : Array(Span)) : Nil

    # Returns a new list, numbered from *start* when *ordered*.
    abstract def list(ordered : Bool, start : Int32) : N

    # Returns a new list item, holding its blocks with no blank row
    # between them when *tight*.
    abstract def item(tight : Bool) : N

    # Makes *list* and its *items* tight or loose.
    abstract def tight(list : N, items : Array(N), tight : Bool) : Nil

    # Returns a new table with a column per entry of *aligns*.
    abstract def table(aligns : Array(Align)) : N

    # Adds a row of *cells* to *table*, each cell's spans; the first row
    # is the header.
    abstract def add_row(table : N, cells : Array(Array(Span))) : Nil

    # Returns the number of rows of *table*.
    abstract def rows(table : N) : Int32

    # Cuts *table* back to its first *rows* rows.
    abstract def truncate_rows(table : N, rows : Int32) : Nil

    # Returns a node showing *text*, the YAML between the delimiters of the
    # front matter the document starts with, or nil to show nothing. Returns
    # nil by default.
    #
    # Can be called again while the line of the closing delimiter is still
    # arriving, and is final only once that line is complete.
    def front_matter(text : String) : N?
    end
  end
end
