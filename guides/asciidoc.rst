..
   ---
   title: AsciiDoc
   description: Read AsciiDoc as Asciidoctor does and build it through a builder of your own.
   tags: [asciidoc, parser, builder]
   ---

AsciiDoc
========

``DocUtil::AsciiDoc::Parser`` reads AsciiDoc as Asciidoctor reads it and
builds it through a ``DocUtil::AsciiDoc::Builder(N)``. Delimited
example, sidebar, open and passthrough blocks and block macros go to the
builder, which decides what each shows.

.. code-block:: crystal

   parser = DocUtil::AsciiDoc::Parser.new(builder, root, dir: "docs")
   parser.feed(text)

*dir* is where relative paths start, for ``include::`` and
``Block#path``; nil means the current directory. To follow a value that
changes, pass a block instead: ``Parser.new(builder, root) { @dir }``.

What it reads
-------------

- The document header: ``= Title`` at the top, an author line
  (``Name <email>; Name``), a revision line (``v1.0, date: remark``) and
  attribute entries.
- Attribute entries (``:name: value``, ``:name!:``, ``:!name:``, values
  continued with `` \``) and references (``{name}``), resolved with the
  values set before them. ``:leveloffset:`` shifts section levels.
- Sections (``==`` to ``======``, or ``##`` to ``######``), titles
  underlined with ``=``, ``-``, ``~``, ``^`` or ``+`` (a line as long as
  the title, give or take one character), headings outside the sections
  (``[discrete]`` or ``[float]`` above a title), block
  titles (``.Title``), block attribute lines (``[style, a, key=value]``,
  ``[#id.role%option]``) and block anchors (``[[id]]``).
- Paragraphs, whose line breaks are spaces unless a line ends with
  `` +`` or the paragraph has ``[%hardbreaks]``; admonition paragraphs
  (``NOTE:``, ``TIP:``, ``IMPORTANT:``, ``CAUTION:``, ``WARNING:``);
  literal paragraphs (indented); Markdown quotes (``>``).
- Delimited blocks: listing ``----``, literal ``....``, fenced
  ```` ``` ````, quote and verse ``____``, example ``====``, sidebar
  ``****``, open ``--``, passthrough ``++++`` and comment ``////``.
  Styles change them: ``[source,lang]``, ``[listing]``, ``[literal]``,
  ``[quote, attribution, cite]``, ``[verse, …]``, ``[NOTE]`` and the
  other admonitions, ``[comment]``, on paragraphs too.
- Rules (``'''``, ``---``, ``***``, ``- - -``) and page breaks
  (``<<<``).
- Lists: unordered (``*`` to ``*****``, ``-``), ordered (``.`` to
  ``.....``, ``1.``, ``a.``, ``A.``, ``i)``, ``I)``, styles such as
  ``[loweralpha]``, ``start=``), checklists (``* [x]``, ``* [ ]``),
  callout lists (``<1>``, ``<.>``) and description lists (``term::``,
  ``:::``, ``::::``, ``;;``). An item holds its text, the blocks joined
  to it by a ``+`` line, an indented literal after a blank line, and the
  lists nested in it: those with another marker, even after blank lines.
  A ``//`` line ends a list.
- Tables (``|===``, ``!===`` nested, ``,===`` CSV, ``:===`` DSV,
  ``format=csv``, ``format=tsv``, ``separator=``): ``cols`` (count,
  ``n*``, alignment ``<^>``, styles ``a`` for AsciiDoc cells and ``l``
  for literal ones), a header row from ``%header`` or a first line
  followed by a blank line, and cell specs (``2+|``, ``.3+|``,
  ``2.3+|``, ``^|``, ``3*|``).
- Block macros (``image::a.png[Alt]``, ``video::``, ``toc::[]``, any
  ``name::target[attributes]``).
- The preprocessor: ``include::path[]`` with ``lines=``, ``tag=``,
  ``tags=`` and ``leveloffset=`` (a file that cannot be read stays as
  written, so it shows as an ``include`` block macro), ``ifdef::``,
  ``ifndef::`` (``a,b`` any, ``a+b`` all), ``ifeval::[a > b]`` with
  ``endif::[]``, and single lines ``ifdef::name[text]``. A backslash
  before a directive keeps it as text.
- Comments (``//``), which show nothing.

How blocks are built
--------------------

The builder makes whole blocks, as the reStructuredText one does (see
``restructured_text.rst``): each method gets the children of the block
it makes and returns a new node, and only the top-level blocks reach
``add``. On each ``feed`` the parser reads again the lines of the last
blocks, removes and destroys the nodes it showed for them, and adds new
ones.

- ``heading(level, spans)``: 1 for the document title and ``= Title``
  sections, 2 to 6 for ``==`` to ``======``.
- ``meta(entries)``: after the title, the header's ``author`` and
  ``email`` (once per author), ``revnumber``, ``revdate`` and
  ``revremark``, those that are present. It shows nothing by default.
- ``text(spans)``: a paragraph, a term, a cell.
- ``rule``: rules and page breaks.
- ``code(text, language)``: *language* is the one of
  ``[source,lang]``, ``[,lang]`` or a fence, else the ``source-language``
  attribute, else ``""`` (listing and literal blocks, literal
  paragraphs, ``l`` cells); ``"asciidoc"`` for a block shown as written.
  Callouts (``<1>``) stay in the text.
- ``column(children, 1)``: a list item or table cell of several blocks.
- ``quote(children, attribution)``: quotes and verses (one text whose
  lines end with line breaks); *attribution* is ``— attribution, cite``.
- ``list(items, tight, ordered, start, enumerator, delimiter)``:
  unordered, ordered and callout lists. A list is tight unless a block is
  joined to one of its items (``+``, an indented literal).
- ``definitions(entries)``: description lists, also ``[qanda]`` and
  ``[horizontal]``.
- ``table(columns, header, rows)``: cells with ``colspan``, ``rowspan``
  and ``align``.
- ``admonition(kind, children)``: *kind* is ``"note"``, ``"tip"``,
  ``"important"``, ``"caution"`` or ``"warning"``.
- ``titled(spans, node)``: a block with a ``.Title``.

Blocks for the builder
----------------------

``Builder#block(b)`` returns the node of a block the parser does not
build itself, or nil to show nothing. By default example, sidebar and
open blocks show their content and the others show as written,
``b.raw``; so does a block whose method raises.

``b`` is a ``DocUtil::AsciiDoc::Block(N)``:

- ``name``: ``"example"``, ``"sidebar"``, ``"pass"``, the style of an
  open block (``"open"`` without one, ``"abstract"``, …) or the name of
  a block macro (``"image"``, ``"toc"``, ``"include"``, …).
- ``target``: what follows ``name::`` in a block macro.
- ``attributes``: positional ones by position from ``"1"``, named ones by
  name; ``alt``, ``width`` and ``height`` of images, and
  ``name-option`` for each option.
- ``id``, ``roles``, ``content`` (the lines between the delimiters) and
  ``source`` (the lines as written).
- ``nodes(lines = content)``, ``parse(lines)``, ``text(raw)``,
  ``path(uri)``, ``raw`` and ``builder``, as for reStructuredText
  directives.

.. code-block:: crystal

   def block(b : DocUtil::AsciiDoc::Block(Element)) : Element?
     case b.name
     when "sidebar" then wrap("aside", b.nodes)
     when "image"   then Element.new("img", %( src="#{b.target}" alt="#{b.attributes["alt"]?}"))
     when "toc"     then nil
     else                super
     end
   end

Inline markup
-------------

``DocUtil::AsciiDoc::Inline.spans(raw, attributes)`` returns the spans
of a paragraph; ``attributes`` gives the values of ``{name}`` references
besides the built-in ones (``{nbsp}``, ``{plus}``, ``{startsb}`` …).

- ``Bold``: ``*b*``, ``**b**``, ``btn:[OK]``, ``menu:File[Save]``
  (shown ``File › Save``).
- ``Italic``: ``_i_``, ``__i__``.
- ``Code``: ```c```, ````c````, ```+c+``` (no markup inside),
  ``kbd:[Ctrl+T]``.
- ``Highlight``: ``#h#``, ``##h##``; ``Struck``:
  ``[.line-through]#s#`` (other roles show plain text);
  ``Super``: ``^s^``; ``Sub``: ``~s~``.
- ``Link``: URLs, ``url[text]``, ``link:``, ``mailto:``, ``<<id>>``,
  ``<<id,text>>``, ``xref:``, shown by their text, else their target.
- ``Note``: ``footnote:[text]``, ``footnote:id[text]``.
- Plain: ``+text+``, ``++text++``, ``+++text+++`` and ``pass:[text]`` as
  written; ``image:a.png[Alt]`` as its alt text; ``(C)``, ``(R)``,
  ``(TM)``, ``--``, ``...``, ``->``, ``=>``, ``<-``, ``<=``, an
  apostrophe in a word and ``&entity;`` as the characters they stand
  for; ``\`` before markup keeps it; `` +`` at the end of a line breaks
  it.

An HTML builder
---------------

The ``RstHtml`` builder of ``restructured_text.rst`` makes the shared
blocks; an AsciiDoc one adds ``block`` and, if it shows them,
``admonition``, ``titled`` and ``meta``:

.. code-block:: crystal

   class AdocHtml < DocUtil::AsciiDoc::Builder(Element)
     # add, remove, heading, text, rule, code, column, quote, list,
     # definitions and table as in RstHtml

     def admonition(kind : String, children : Array(Element)) : Element
       wrap("aside", children, %( class="#{kind}"))
     end

     def titled(spans : Array(DocUtil::Span), node : Element) : Element
       wrap("figure", [Element.new("figcaption").tap(&.spans = spans), node])
     end

     def block(b : DocUtil::AsciiDoc::Block(Element)) : Element?
       case b.name
       when "image" then Element.new("img", %( src="#{b.target}"))
       when "toc"   then nil
       else              super
       end
     end
   end

   root = Element.new("")
   parser = DocUtil::AsciiDoc::Parser.new(AdocHtml.new, root)
   parser.feed("= Title\n\n:name: docutil\n\nNOTE: Uses *{name}*.\n")
   puts String.build { |io| root.to_html(io) }
   # <h1>Title</h1><aside class="note"><p>Uses <strong>docutil</strong>.</p></aside>
