..
   ---
   title: Markdown
   description: Read CommonMark with GitHub tables and strikethrough, and build it through a builder of your own.
   tags: [markdown, commonmark, parser, builder]
   ---

Markdown
========

``DocUtil::Markdown::Parser`` reads CommonMark blocks and the GitHub
tables and strikethrough, and builds them through a
``DocUtil::Markdown::Builder(N)``.

.. code-block:: crystal

   parser = DocUtil::Markdown::Parser.new(builder, root)
   parser.feed(text)

``Parser(N).new(builder, root)`` infers ``N`` from the builder; *root* is
the node the top-level blocks go into.

What it reads
-------------

- ATX headings (``#`` to ``######``) and setext headings (a ``===`` or
  ``---`` line under a paragraph).
- Paragraphs, thematic breaks, block quotes, bullet and ordered lists
  (loose or tight), fenced and indented code blocks.
- GFM tables: a header row, a delimiter row (``:--``, ``:-:``, ``--:``
  give the alignment) and body rows.
- Inline: emphasis, strong emphasis, ``~~strikethrough~~``, code spans,
  links and images (their text, marked ``Link``, images also ``Image``, with the
  destination as the span's ``target``), autolinks (``mailto:`` added to
  an email address), backslash escapes, entities, hard breaks.

- YAML front matter, see below.

HTML blocks, link reference definitions and footnotes are not read; their
lines show as paragraphs.

Front matter
------------

A document can start with metadata between two lines of ``---`` (the
second can be ``...``):

.. code-block:: text

   ---
   title: Pen
   tags: [colors, attributes]
   ---

   # Pen

It shows nothing by default. To use it, override ``front_matter``, which
gets the text between the delimiters as written; docutil does not read the
YAML. Return a node to show, or nil. This keeps the text, to be parsed once
the document is read:

.. code-block:: crystal

   getter metadata = ""

   def front_matter(text : String) : Element?
     @metadata = text
     nil
   end

- The first ``---`` must be the first line, with no blank line after it.
- Every line up to the second must read as YAML: ``key: value``, a list
  item, a comment, an indented or a blank line, and at least one must be
  a key. Other documents that start with a ``---`` line keep it as a
  thematic break.
- Two ``---`` lines with nothing between them are an empty block, for which
  ``front_matter`` gets ``""``. CommonMark reads them as two breaks.
- Until the closing line arrives, the lines show as Markdown. They are then
  taken back with ``remove`` and ``destroy``.
- ``front_matter`` can be called more than once when the closing line comes
  in pieces, so replace what you kept before. Rely on it only once that line
  is complete: ``---`` can still grow into ``----``, which closes nothing.

How blocks are built
--------------------

The parser makes a node when a block opens and adds it to its parent at
once, so a reader sees a block before it is complete. It then changes
that node as more lines arrive:

- A paragraph is ``text``, an empty node, added and then filled with
  ``text(node, spans)``. The spans are set again after each ``feed`` in
  which the paragraph grew, not after every line.
- A code block is ``code(language)``: the fence's first info word, or nil
  for an indented block or a fence without one. Each line arrives with
  ``append(block, text)``, after the first with a leading ``"\n"``. To
  take back a partial line the parser reads ``bytesize(block)`` before it
  appends, and calls ``truncate(block, size)``.
- A quote (``quote``), a list (``list(ordered, start)``) and an item
  (``item(tight)``) are containers: their blocks arrive with ``add``.
- A list starts tight. When a blank line turns out to separate items, or
  blocks in an item, the parser calls ``tight(list, items, false)`` once,
  with every item made so far; a new item then gets ``item(false)``.
- A paragraph followed by ``===``/``---``, or by a delimiter row, becomes
  a heading or a table: the parser calls ``remove`` on the paragraph's
  node and ``add`` with the new one. The paragraph is not destroyed.
- A table is ``table(aligns)``, one ``Align`` per column, filled with
  ``add_row(table, cells)``, the header first; ``rows`` and
  ``truncate_rows`` take back a partial row.
- ``heading(level, spans)`` and ``rule`` arrive complete.

An HTML builder
---------------

A whole builder, writing HTML. ``Element`` holds a tag, its children and
either spans or code.

.. code-block:: crystal

   require "docutil"
   require "html"

   class Element
     getter tag : String
     getter attrs : String
     getter children = [] of Element
     property spans = [] of DocUtil::Span
     property code = ""

     def initialize(@tag : String, @attrs = "")
     end

     def to_html(io : IO) : Nil
       io << '<' << tag << attrs << '>' unless tag.empty?
       io << HTML.escape(code)
       spans.each do |s|
         text = HTML.escape(s.text)
         text = "<code>#{text}</code>" if s.marks.code?
         text = "<em>#{text}</em>" if s.marks.italic?
         text = "<strong>#{text}</strong>" if s.marks.bold?
         text = "<del>#{text}</del>" if s.marks.struck?
         io << text
       end
       children.each &.to_html(io)
       io << "</" << tag << '>' unless tag.empty? || tag == "hr"
     end
   end

   class HtmlBuilder < DocUtil::Markdown::Builder(Element)
     def add(parent : Element, child : Element) : Nil
       parent.children << child
     end

     def remove(parent : Element, child : Element) : Nil
       parent.children.delete(child)
     end

     def code(language : String?) : Element
       Element.new("pre", language ? %( class="language-#{language}") : "")
     end

     def append(block : Element, text : String) : Nil
       block.code += text
     end

     def bytesize(block : Element) : Int32
       block.code.bytesize
     end

     def truncate(block : Element, size : Int32) : Nil
       block.code = block.code.byte_slice(0, size)
     end

     def quote : Element
       Element.new("blockquote")
     end

     def heading(level : Int32, spans : Array(DocUtil::Span)) : Element
       Element.new("h#{level}").tap(&.spans = spans)
     end

     def rule : Element
       Element.new("hr")
     end

     def text : Element
       Element.new("p")
     end

     def text(node : Element, spans : Array(DocUtil::Span)) : Nil
       node.spans = spans
     end

     def list(ordered : Bool, start : Int32) : Element
       ordered ? Element.new("ol", start == 1 ? "" : %( start="#{start}")) : Element.new("ul")
     end

     def item(tight : Bool) : Element
       Element.new("li")
     end

     def tight(list : Element, items : Array(Element), tight : Bool) : Nil
     end

     def table(aligns : Array(DocUtil::Align)) : Element
       Element.new("table")
     end

     def add_row(table : Element, cells : Array(Array(DocUtil::Span))) : Nil
       cell = table.children.empty? ? "th" : "td"
       row = Element.new("tr")
       cells.each { |spans| row.children << Element.new(cell).tap(&.spans = spans) }
       table.children << row
     end

     def rows(table : Element) : Int32
       table.children.size
     end

     def truncate_rows(table : Element, rows : Int32) : Nil
       table.children.pop(table.children.size - rows)
     end
   end

   root = Element.new("")
   parser = DocUtil::Markdown::Parser.new(HtmlBuilder.new, root)
   parser.feed("# Hello\n\nSome *em* and **strong**.\n")
   puts String.build { |io| root.to_html(io) }
   # <h1>Hello</h1><p>Some <em>em</em> and <strong>strong</strong>.</p>

``tight`` does nothing here: HTML puts no space between items either way.
A builder for a screen would set the gap between the item's blocks.
