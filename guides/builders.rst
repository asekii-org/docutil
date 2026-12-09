Building trees
==============

docutil parses Markdown and reStructuredText into a tree it does not own.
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

``DocUtil::Builder(N)`` holds what both languages need:

- ``add(parent, child)`` puts *child* at the end of *parent*.
- ``remove(parent, child)`` takes *child*, a node the parser added, out
  of *parent*.
- ``destroy(node)`` is called on each node taken back after ``remove``.
  It does nothing by default; free what the node holds here, or count
  calls in a test.

Each language adds the methods that make its blocks:
``DocUtil::Markdown::Builder(N)`` (see ``markdown.rst``) and
``DocUtil::RestructuredText::Builder(N)`` (see
``restructured_text.rst``). A builder is a plain object; it may keep a
reference to whatever makes your nodes.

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
``"\n"``.

``DocUtil::Markdown::Inline.spans(raw)`` and
``DocUtil::RestructuredText::Inline.spans(text, subs)`` parse inline
markup alone, for a title or a label outside a document.

Testing a builder
-----------------

Feed the same source whole and one character at a time into two roots,
and compare the trees. ``spec/spec_helper.cr`` has a complete builder of
each language over a small ``Node`` class, which also counts
``destroy`` calls; its trees print as
``h1("Title"), text("Some text."), ul[item[text("a")]]``.
