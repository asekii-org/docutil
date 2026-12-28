..
   ---
   title: Building trees
   description: Write a builder that turns parsed documents into widgets, HTML or any other nodes.
   tags: [builder, tree, streaming, testing]
   ---

Building trees
==============

docutil parses Markdown, reStructuredText, man pages (man and mdoc) and
AsciiDoc into a tree it does not own.
It never makes a node itself: it asks a builder you write, which returns
nodes of any type ``N``, and it adds, removes and changes them only
through that builder. A builder can make widgets, HTML elements, an AST
of your own, or count blocks.

.. code-block:: crystal

   require "docutil"

   root = MyNode.new
   parser = DocUtil::Markdown::Parser.new(MyBuilder.new, root)
   parser.feed(File.read("README.md"))

Feeding text
------------

``Parser#feed(chunk)`` takes the text that follows what was fed so far.
Chunks may split lines anywhere, as text from a network stream or a
language model arrives.

Each complete line is read as it arrives. The text after the last line
break is parsed as if it were a line, so a reader sees it at once, and
taken back when the next chunk arrives: the nodes made for it are removed and
destroyed, the changes made to older nodes are undone, and the parser
reads the line again with the new text. Streamed and whole input give the
same tree.

.. code-block:: crystal

   parser.feed("# Title\n\nSome *te")
   # root: heading "Title", paragraph "Some *te"
   parser.feed("xt*.\n")
   # root: heading "Title", paragraph "Some " + italic "text" + "."

There is no ``finish``: what was fed is always shown. To start again, make
a new parser on an empty root.

The base builder
----------------

``DocUtil::Builder(N)`` holds what every language needs:

- ``add(parent, child)`` puts *child* at the end of *parent*.
- ``remove(parent, child)`` takes *child*, a node the parser added, out
  of *parent*.
- ``destroy(node)`` is called on each node taken back after ``remove``.
  It does nothing by default; free what the node holds here, or count
  calls in a test.

Each language adds the methods that make its blocks:
``DocUtil::Markdown::Builder(N)`` (see ``markdown.rst``, also for front
matter) changes blocks as lines arrive; the others make whole blocks through
``DocUtil::BlockBuilder(N)``. A builder is a plain object; it may keep a
reference to whatever makes your nodes.

Whole blocks
------------

``DocUtil::BlockBuilder(N)`` is the base of
``DocUtil::RestructuredText::Builder(N)`` (see ``restructured_text.rst``),
``DocUtil::Man::Builder(N)`` (see ``man.rst``) and
``DocUtil::AsciiDoc::Builder(N)`` (see ``asciidoc.rst``). Each method gets
the children of the block it makes and returns a new node:

- ``heading(level, spans)``: *level* is 1 for the outermost section.
- ``text(spans)``: a paragraph, a term, a label.
- ``rule``: a horizontal rule.
- ``code(text, language)``: *language* is ``""`` when there is none.
- ``column(children, gap)``: blocks in a sequence, *gap* blank rows
  between them.
- ``quote(children, attribution)``: a block quote or indented block;
  *attribution* is a text node starting with ``—``, or nil.
- ``list(items, tight, ordered, start, enumerator, delimiter)``: each item
  one node; ``DocUtil::Enumerator`` and ``DocUtil::Delimiter`` say how an
  ordered list numbers its items.
- ``definitions(entries)``: pairs of a term and its definition's nodes.
- ``table(columns, header, rows)``: each row lists only the cells that
  start in it, as ``DocUtil::Cell(N)`` (``node``, ``colspan``,
  ``rowspan``, ``align``).

Three have defaults: ``meta(entries)`` gets a document's metadata as name
and value pairs and shows nothing; ``admonition(kind, children)`` makes a
quote led by the kind in bold; ``titled(spans, node)`` makes a column of
the title and the node.

A class has one superclass, so a builder for several languages is one
class per language. Write the block methods once in a module and include
it in each; the language's own methods stay in its class:

.. code-block:: crystal

   module Blocks
     def add(parent : Element, child : Element) : Nil
       parent.children << child
     end

     # remove, heading, text, rule, code, column, quote, list,
     # definitions, table, …
   end

   class RstHtml < DocUtil::RestructuredText::Builder(Element)
     include Blocks

     # text(node, spans), fields, directive
   end

   class ManHtml < DocUtil::Man::Builder(Element)
     include Blocks
   end

   class AsciiDocHtml < DocUtil::AsciiDoc::Builder(Element)
     include Blocks
   end

Inline markup
-------------

Paragraphs, headings and table cells reach the builder as
``Array(DocUtil::Span)``. A ``Span`` is text and its ``DocUtil::Mark``
flags:

- ``Bold``, ``Italic``, ``Struck`` (Markdown ``~~text~~``).
- ``Code``: code spans, inline literals and roles such as ``:kbd:``.
- ``Link``: link and reference text, autolinks and bare URLs. Only the
  text arrives, not the target.
- ``Note``: footnote and citation references, as ``[1]``.
- ``Highlight``, ``Super``, ``Sub``: AsciiDoc ``#text#``, ``^text^`` and
  ``~text~``.

Marks combine: ``**`a`**`` is one span marked ``Bold | Code``. Neighbors
with the same marks are joined, so each span is one run of one style;
map the marks to a style once per combination and cache it.

.. code-block:: crystal

   def style(marks : DocUtil::Mark) : Style
     @styles[marks.value] ||= Style.new(
       bold: marks.bold?, italic: marks.italic?, struck: marks.struck?,
       code: marks.code?, link: marks.link? || marks.note?)
   end

Markdown turns the line breaks inside a paragraph into spaces, except
hard breaks (two spaces or a backslash before the break), which stay as
``"\n"``. reStructuredText keeps every line break of a paragraph as
``"\n"``. See ``man.rst`` and ``asciidoc.rst`` for theirs.

``DocUtil::Markdown::Inline.spans(raw)``,
``DocUtil::RestructuredText::Inline.spans(text, subs)``,
``DocUtil::Man::Inline.spans(raw, strings)`` and
``DocUtil::AsciiDoc::Inline.spans(raw, attributes)`` parse inline markup
alone, for a title or a label outside a document.

Testing a builder
-----------------

Feed the same source whole and one character at a time into two roots,
and compare the trees. ``spec/spec_helper.cr`` has a complete builder of
each language over a small ``Node`` class, the block methods shared in a
``BlockTree`` module, which also counts
``destroy`` calls; its trees print as
``h1("Title"), text("Some text."), ul[item[text("a")]]``.
