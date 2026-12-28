..
   ---
   title: Manual pages
   description: Read manual pages written in man or mdoc and build them through a builder of your own.
   tags: [man, mdoc, parser, builder]
   ---

Manual pages
============

``DocUtil::Man::Parser`` reads manual pages written in man(7) or mdoc(7)
and builds them through a ``DocUtil::Man::Builder(N)``. Macros it does
not know go to the builder, which decides what each shows.

.. code-block:: crystal

   parser = DocUtil::Man::Parser.new(builder, root, dir: "/usr/share/man")
   parser.feed(File.read("/usr/share/man/man1/ls.1"))

*dir* is where files read with ``.so`` start; nil means the current
directory. To follow a value that changes, pass a block instead:
``Parser.new(builder, root) { @dir }``.

What it reads
-------------

A page whose first macro is ``.Dd`` is read as mdoc(7), any other as
man(7), as mandoc does.

- Roff: comments, both control characters (``.`` and ``'``), strings
  (``.ds``, ``.as``), number registers (``.nr``), conditions (``.if``,
  ``.ie``, ``.el``, with ``\{`` … ``\}`` bodies) read as nroff reads
  them, ``.so`` files read in place, ``.ft`` and ``.br``. Macro
  definitions (``.de``) and ``.ig`` blocks are skipped, and so are the
  requests that only change the layout, such as ``.in``, ``.ad`` or
  ``.ne``. ``.sp`` ends a paragraph.
- Text lines fill one paragraph, joined with spaces; a line starting
  with a space starts a new line in it.
- man(7): ``.TH``, ``.SH`` and ``.SS``; ``.PP``, ``.LP``, ``.P`` and
  ``.HP``; ``.TP``, ``.TQ`` and ``.IP``; ``.RS`` and ``.RE``; ``.nf``
  and ``.fi``, ``.EX`` and ``.EE``; the font macros (``.B``, ``.I``,
  ``.BR``, …); ``.UR``, ``.MT``, ``.MR``; the synopsis macros ``.SY``,
  ``.OP`` and ``.YS``; and what pod2man writes: ``.Vb``, ``.Ve``,
  ``.Sp``, ``.Sh``, ``.IX``.
- mdoc(7): the page header (``.Dd``, ``.Dt``, ``.Os``), sections,
  paragraphs, lists (``.Bl``, ``.It``, ``.El``), displays (``.Bd``,
  ``.D1``, ``.Dl``), references (``.Rs``), the standard sentences of
  ``.Ex -std`` and ``.Rv -std``, ``.Bf``, ``.Sm``, and the macros called
  within a line, with mdoc's spacing around delimiters.
- tbl(7) tables, ``.TS`` to ``.TE``: options (``tab(x)``), format lines
  (``l c r n a s ^``, ``.T&``), ``T{`` … ``T}`` cells and rule lines.
- Inline: font escapes (``\fB``, ``\f(CW``, ``\f[BI]``, ``\fP``, …),
  special characters (``\(em``, ``\[rq]``, ``\[u00E9]``, …), strings
  (``\*x``, ``\*(xx``, ``\*[name]``), ``\c`` and the escapes that show
  a character or nothing. Size, motion and width escapes are dropped.

How blocks are built
--------------------

Like the reStructuredText builder, this one makes whole blocks: each
method gets the children of the block it makes and returns a new node.
Only the top-level blocks reach ``add``, to the root. On each ``feed``
the parser reads again the lines since the last block known to be
complete, removes and destroys the nodes it showed for them, and adds
new ones.

- ``meta(entries)``: the page header, as named values. man(7) gives
  ``title``, ``section``, ``date``, ``source`` and ``manual`` from
  ``.TH``; mdoc(7) gives ``date``, ``title``, ``section``, ``arch`` and
  ``os``. Only the values present are given.
- ``heading(level, spans)``: 1 for ``.SH`` and ``.Sh``, 2 for ``.SS``
  and ``.Ss``.
- ``text(spans)``: a paragraph, a term, a table cell. ``.br`` shows as
  ``"\n"`` in the spans.
- ``code(text, language)``: no-fill text (``.nf``, ``.EX``, ``.Vb``,
  ``.Bd -literal``, ``.Dl``), its escapes resolved; *language* is
  ``""``.
- ``column(children, gap)``: the blocks of a list item; several tags of
  one ``.TP`` entry, with a *gap* of 0.
- ``quote(children, nil)``: ``.RS``, an ``.IP`` without a tag, ``.D1``
  and the filled ``.Bd`` displays.
- ``list(items, tight, ordered, start, enumerator, delimiter)``: ``.IP``
  tagged with a bullet (``\(bu``, ``*``, ``-``, ``o``) or a number
  (``1.``, ``2)``); ``.Bl -bullet``, ``-dash``, ``-hyphen``, ``-item``
  and ``-enum``. An mdoc list is tight when it is ``-compact``.
- ``definitions(entries)``: consecutive ``.TP``, ``.TQ`` and tagged
  ``.IP`` entries, and ``.Bl -tag``, ``-hang``, ``-ohang``, ``-inset``
  and ``-diag``.
- ``table(columns, header, rows)``: tbl tables and ``.Bl -column``.
  Cells carry ``colspan`` (``s``), ``rowspan`` (``^``) and ``align``
  (``c`` is ``Center``, ``r`` and ``n`` are ``End``). *header* is true
  when a rule line follows the first row, or when the format of the
  first row makes every column bold.

Unknown macros
--------------

``Builder#macro(m)`` gets each macro the parser does not know, as a
``DocUtil::Man::Macro`` with its ``name`` and ``arguments`` (quotes
removed). It returns the node to show, or nil, the default, to show
nothing.

.. code-block:: crystal

   def macro(m : DocUtil::Man::Macro) : Element?
     text([DocUtil::Span.new(m.arguments.join(' '))]) if m.name == "Ds"
   end

Inline marks
------------

Bold, italic and constant-width fonts give ``Bold``, ``Italic`` and
``Code``; ``\f(BI`` gives both ``Bold`` and ``Italic``. The text of
``.UR``, ``.MT``, ``.MR``, ``Xr``, ``Lk`` and ``Mt`` is marked ``Link``.
In mdoc, ``Nm``, ``Fl``, ``Cm``, ``Sy`` and ``Ic`` are ``Bold``; ``Ar``,
``Em``, ``Va``, ``Pa``, ``Fa``, ``Ft`` and ``Vt`` are ``Italic``; ``Li``,
``Ql``, ``Dv``, ``Ev`` and ``Er`` are ``Code``. Enclosures such as
``Op`` and ``Dq`` show their brackets and quotes as plain text.

``DocUtil::Man::Inline.spans(raw, strings)`` reads one line of roff
text on its own, with *strings* adding to the predefined ones.

An HTML builder
---------------

A whole builder over the ``Element`` class of ``markdown.rst``:

.. code-block:: crystal

   class ManHtml < DocUtil::Man::Builder(Element)
     def add(parent : Element, child : Element) : Nil
       parent.children << child
     end

     def remove(parent : Element, child : Element) : Nil
       parent.children.delete(child)
     end

     def meta(entries : Array({String, String})) : Element?
       values = entries.to_h
       return nil unless title = values["title"]?
       Element.new("header").tap(&.spans = [DocUtil::Span.new("#{title}(#{values["section"]?})")])
     end

     def heading(level : Int32, spans : Array(DocUtil::Span)) : Element
       Element.new("h#{level + 1}").tap(&.spans = spans)
     end

     def text(spans : Array(DocUtil::Span)) : Element
       Element.new("p").tap(&.spans = spans)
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
              enumerator : DocUtil::Enumerator, delimiter : DocUtil::Delimiter) : Element
       wrap(ordered ? "ol" : "ul", items.map { |i| wrap("li", [i]) })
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

     private def wrap(tag : String, children : Array(Element), attrs = "") : Element
       Element.new(tag, attrs).tap(&.children.concat(children))
     end
   end

   root = Element.new("")
   parser = DocUtil::Man::Parser.new(ManHtml.new, root)
   parser.feed(".TH HI 1\n.SH NAME\nhi \\- says \\fBhello\\fR\n")
   puts String.build { |io| root.to_html(io) }
   # <header>HI(1)</header><h2>NAME</h2><p>hi - says <strong>hello</strong></p>
