..
   ---
   title: reStructuredText
   description: Read reStructuredText and build it through a builder that decides what directives show.
   tags: [restructuredtext, directives, parser, builder]
   ---

reStructuredText
================

``DocUtil::RestructuredText::Parser`` reads the Docutils blocks and
builds them through a ``DocUtil::RestructuredText::Builder(N)``, a
``DocUtil::BlockBuilder(N)`` with field lists and directives added.
Directives go to the builder, which decides what each shows.

.. code-block:: crystal

   parser = DocUtil::RestructuredText::Parser.new(builder, root, dir: "docs")
   parser.feed(text)

*dir* is where relative paths start (``Directive#path``); nil means the
current directory. To follow a value that changes, pass a block instead:
``Parser.new(builder, root) { @dir }``.

What it reads
-------------

- Sections: a title with an underline, or an over- and underline. Levels
  follow the order in which adornment styles first appear.
- Paragraphs, transitions, block quotes with an attribution (a last
  paragraph starting with ``--`` or ``—``), line blocks.
- Bullet and enumerated lists (arabic, letters, roman numerals, ``#``;
  ``1.``, ``1)`` and ``(1)``), definition lists, field lists, option
  lists. An enumerated item with other text right below it, not
  indented, is a paragraph.
- Literal blocks (``::``), doctest blocks (``>>>``).
- Grid tables, with cells spanning columns and rows, and simple tables.
- Footnotes and citations (``.. [1]``, ``.. [#]``, ``.. [*]``,
  ``.. [label]``), numbered as Docutils numbers them.
- Substitutions: ``replace``, ``unicode``, ``date`` and ``image`` (its
  ``alt``), also those defined after the text that uses them.
- Comments and hyperlink targets, which show nothing.
- Every other ``.. name::`` goes to ``Builder#directive``.
- Inline: emphasis, strong emphasis, literals, interpreted text with
  roles, references, footnote and citation references, substitution
  references, inline targets, standalone links, escapes.

How blocks are built
--------------------

Unlike the Markdown builder, this one makes whole blocks, the methods of
``DocUtil::BlockBuilder(N)`` that the man page and AsciiDoc builders share
(see ``builders.rst``): each method
gets the children of the block it makes and returns a new node. Only the
top-level blocks reach ``add``, to the root.

A block is final only once the next one starts, since an underline, an
indented line or a blank line can change what came before. So on each
``feed`` the parser reads again the lines since the last final block,
removes and destroys the nodes it showed for them, and adds new ones.
Building must be cheap and must not depend on being called once per
block; a builder that keeps state per node should drop it in
``destroy``.

- ``heading(level, spans)``: *level* is 1 for the outermost section.
- ``text(spans)``: a paragraph, a term, a field name, a line of a line
  block. ``text(node, spans)`` sets its text again when a substitution it
  uses is defined later.
- ``rule``: a transition.
- ``code(text, language)``: *language* is ``""`` for a literal block,
  ``"python"`` for a doctest block, and ``"rst"`` for a directive shown
  as written.
- ``column(children, gap)``: blocks in a sequence, *gap* blank lines
  between them (0 in a line block and a tight list item, else 1).
- ``quote(children, attribution)``: *attribution* is a text node
  starting with ``—``, or nil.
- ``list(items, tight, ordered, start, enumerator, delimiter)``: each
  item one node, a ``column`` when it holds several blocks. A tight list
  had no blank lines between its items.
- ``fields(entries, kind)``: pairs of a name node and its body nodes.
  ``FieldKind::Field`` is ``:name: body``, ``Option`` an option list
  (``-a, --all  body``) and ``Footnote`` the footnotes and citations, the
  name shown as ``[1]``.
- ``definitions(entries)``: pairs of a term and its definition's nodes.
- ``table(columns, header, rows)``: each row lists only the cells that
  start in it, as ``DocUtil::Cell(N)`` (``node``, ``colspan``,
  ``rowspan``, ``align``, always ``Start`` here); *header* is true when
  the first row is a header.
- ``admonition(kind, children)``: the standard admonitions (``note``,
  ``warning``, ``tip``, …) when ``directive`` keeps its default.
  *kind* is the directive name.

Directives
----------

``Builder#directive(d)`` returns the node a directive shows, or nil to
show nothing. The default shows the standard admonitions with
``admonition`` and every other directive as written, ``d.raw``; call
``super`` for the directives you do not handle. A directive whose method
raises shows as written too, so an unknown directive is never lost.

``d`` is a ``DocUtil::RestructuredText::Directive(N)``:

- ``name`` (lowercase), ``arguments`` (the text after ``::``),
  ``options`` (the field list after it, names lowercased), ``content``
  (the lines after the options), ``body`` (the arguments followed by the
  content, for directives such as ``note`` whose first line is content)
  and ``source`` (the lines as written).
- ``nodes(lines = content)`` parses lines as blocks; ``parse(lines)``
  returns their only block, or a ``column`` of them; ``text(raw)`` parses
  inline markup into one ``text`` node.
- ``path(uri)`` resolves a file relative to the parser's ``dir``.
- ``raw``, ``quote(lines = body)``, ``list_table`` and ``csv_table``
  build what Docutils builds for the directive as written, a block quote
  (``epigraph``, ``highlights``, ``pull-quote``), a ``list-table`` and a
  ``csv-table`` (options ``file``, ``delim``, ``header``,
  ``header-rows``).
- ``builder`` returns your builder.

.. code-block:: crystal

   def directive(d : DocUtil::RestructuredText::Directive(Element)) : Element?
     case d.name
     when "note", "warning"
       wrap("aside", d.nodes(d.body), %( class="#{d.name}"))
     when "code-block"
       code(d.content.join('\n'), d.arguments)
     when "epigraph"   then d.quote
     when "list-table" then d.list_table
     when "contents"   then nil
     else                   super
     end
   end

An HTML builder
---------------

A whole builder over the ``Element`` class of ``markdown.rst``:

.. code-block:: crystal

   class RstHtml < DocUtil::RestructuredText::Builder(Element)
     def add(parent : Element, child : Element) : Nil
       parent.children << child
     end

     def remove(parent : Element, child : Element) : Nil
       parent.children.delete(child)
     end

     def heading(level : Int32, spans : Array(DocUtil::Span)) : Element
       Element.new("h#{level.clamp(1, 6)}").tap(&.spans = spans)
     end

     def text(spans : Array(DocUtil::Span)) : Element
       Element.new("p").tap(&.spans = spans)
     end

     def text(node : Element, spans : Array(DocUtil::Span)) : Nil
       node.spans = spans
     end

     def rule : Element
       Element.new("hr")
     end

     def code(text : String, language : String) : Element
       Element.new("pre").tap(&.code = text)
     end

     def column(children : Array(Element), gap : Int32) : Element
       wrap("div", children)
     end

     def quote(children : Array(Element), attribution : Element?) : Element
       wrap("blockquote", attribution ? children + [attribution] : children)
     end

     def list(items : Array(Element), tight : Bool, ordered : Bool, start : Int32,
              enumerator : DocUtil::Enumerator,
              delimiter : DocUtil::Delimiter) : Element
       wrap(ordered ? "ol" : "ul", items.map { |i| wrap("li", [i]) })
     end

     def fields(entries : Array({Element, Array(Element)}), kind : DocUtil::RestructuredText::FieldKind) : Element
       definitions(entries)
     end

     def definitions(entries : Array({Element, Array(Element)})) : Element
       dl = Element.new("dl")
       entries.each do |(term, body)|
         dl.children << wrap("dt", [term]) << wrap("dd", body)
       end
       dl
     end

     def table(columns : Int32, header : Bool, rows : Array(Array(DocUtil::Cell(Element)))) : Element
       wrap("table", rows.map_with_index do |row, r|
         tag = header && r == 0 ? "th" : "td"
         wrap("tr", row.map { |c| wrap(tag, [c.node], %( colspan="#{c.colspan}" rowspan="#{c.rowspan}")) })
       end)
     end

     def directive(d : DocUtil::RestructuredText::Directive(Element)) : Element?
       case d.name
       when "note", "warning"
         wrap("aside", d.nodes(d.body), %( class="#{d.name}"))
       when "code-block"
         code(d.content.join('\n'), d.arguments)
       when "contents"
         nil
       else
         super
       end
     end

     private def wrap(tag : String, children : Array(Element), attrs = "") : Element
       Element.new(tag, attrs).tap(&.children.concat(children))
     end
   end

   root = Element.new("")
   parser = DocUtil::RestructuredText::Parser.new(RstHtml.new, root)
   parser.feed("Title\n=====\n\nUses |name|.\n\n.. |name| replace:: docutil\n")
   puts String.build { |io| root.to_html(io) }
   # <h1>Title</h1><p>Uses docutil.</p>
