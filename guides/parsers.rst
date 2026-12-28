..
   ---
   title: Writing parsers
   description: Write a streaming parser for another markup language or line format.
   tags: [parser, streaming, undo, testing]
   ---

Writing parsers
===============

``DocUtil::Stream(N)`` is the base of every parser here. It takes chunks of
text, splits them into lines and takes back what the partial last line
built; a subclass reads one line at a time and builds through a
``Builder(N)``. Write one for another markup language, a variant of one
of these, or any line format that should show as it streams: logs,
transcripts, diffs.

The contract
------------

``Stream#feed(chunk)`` does, in order:

#. Takes back the partial line of the last feed, if there was one: runs
   the undo log in reverse, then calls ``restore``.
#. Calls ``line(text)`` for every complete line, without its line break
   (and without a ``\r`` before it).
#. Calls ``sync``.
#. If text is left after the last line break: calls ``save``, then
   ``line`` with that text, then ``sync`` again. ``live?`` is true from
   here until the next feed takes it back.

A subclass implements three methods:

- ``line(text)`` reads one line. It may change the tree and its own state.
- ``save`` keeps the parser state that ``line`` changes in place, before
  the partial line is read.
- ``restore`` brings that state back.

Its constructor passes the builder to ``super``; ``Stream`` uses it for
``add``, ``remove`` and ``destroy``.

Undo
----

Everything ``line`` changes while ``live?`` must be undone when the next
chunk arrives. There are three ways, by kind of change:

- New nodes: ``add(parent, child)`` adds *child* at the end of *parent*.
  Undone, it removes and destroys *child*.
- Replaced nodes: ``swap(parent, old, new)`` puts *new* in place of *old*,
  the last child of *parent*: a paragraph that turns out to be a heading.
  Undone, it drops *new* and adds *old* back.
- Anything else: wrap the change in ``log { ... }`` with a block that
  reverts it: text set on a node, a row appended to a table, an item
  pushed on an array shared with the saved state.
- Fields of the parser itself (the open block, a counter, a mode) need no
  log if ``save`` copies them and ``restore`` sets them back.

``log``, ``add`` and ``swap`` record undos only while ``live?``, so a
complete line costs nothing extra. Never call the builder's ``add`` or
``remove`` directly from ``line``: a node added that way stays when the
line is taken back.

``sync``
--------

``sync`` runs after the complete lines of a feed and again after the
partial line. Use it for work that should happen once per feed, not once
per line: setting a paragraph's spans after it grew by ten lines, or
re-reading the blocks that are not settled yet. It does nothing by
default.

Two strategies
--------------

The parsers here keep their state in one of two ways; pick the one
that fits the language.

- Open blocks (``Markdown::Parser``). The state is a stack of the blocks
  still open: a quote holding a list holding a paragraph. Each line walks
  the stack, closes what it does not continue and opens new blocks. A
  line touches only the open blocks, so a feed costs about its own size,
  plus the inline markup of the paragraphs it grew.
  ``save`` copies the stack (the blocks, not their nodes); ``restore``
  puts the copy back. Fits languages that CommonMark's two-phase
  algorithm fits: a block's kind is known from its first line, or changes
  only by a ``swap``.
- Unsettled tail (``RestructuredText::Parser``, ``Man::Parser``,
  ``AsciiDoc::Parser``). ``line`` only keeps the
  line. ``sync`` parses every line since the last settled block, removes
  the nodes it showed last time and shows the new ones. When it reads
  complete lines, it keeps every block but the last, which a later line
  may still change, and drops their lines; while the last block is one
  line, it keeps the block before it open too, since the line after can
  make that line the next item of its list (reStructuredText definition
  and option lists). ``save`` and ``restore`` do
  nothing; ``line`` logs the line it kept. Fits languages where a later
  line changes what an earlier one was: reStructuredText's underlines,
  table borders and indentation. A feed costs the size of the unsettled
  tail.

Source lines
------------

``regions`` of each parser tells which source lines each top-level block
takes, for programs that edit the source and not the nodes:

.. code-block:: crystal

   parser.feed("Title\n=====\n\nSome text\n")
   parser.regions.map { |r| {r.kind, r.first, r.last} }
   # => [{Heading, 0, 1}, {Paragraph, 3, 3}]

Lines count from 0 and ``last`` belongs to the block. Blank lines around a
block are in no region. The list holds the settled blocks and those that
more input can still change, so read it again after each ``feed``.

- Only top-level blocks have a region; a list is one region, whatever its
  items hold.
- reStructuredText comments, targets, substitution definitions and a lone
  ``::`` have a region although they make no node.
- Markdown front matter has a region, ``FrontMatter``, also when the builder
  makes no node for it.
- An AsciiDoc region starts at the comments, attribute entries and block
  attributes before its block. Blocks from an included file all have the
  line of the include, so regions can share a line.
- Man pages only tell ``Heading`` from ``Other``, and lines at the end that
  show nothing are in no region.
- A Markdown region starts where its block does, so a table right under a
  paragraph has its own region.

To know the line of a node instead, override ``Builder#locate``: it gets each
top-level node and its first source line before the node is added.

An example
----------

A parser for notes: ``# `` starts a heading, a line of ``=`` under a
paragraph turns it into a heading, blank lines separate paragraphs, and
other lines join the open paragraph. It uses open blocks: the state is the
open paragraph.

.. code-block:: crystal

   require "docutil"

   module Notes
     abstract class Builder(N) < DocUtil::Builder(N)
       # Returns a new heading showing *text*.
       abstract def heading(text : String) : N

       # Returns a new, empty paragraph.
       abstract def paragraph : N

       # Shows *text* in *node*, a paragraph.
       abstract def text(node : N, text : String) : Nil
     end

     class Parser(N) < DocUtil::Stream(N)
       # The open paragraph: its node and its text so far.
       private class Para(N)
         getter node : N
         property text = ""

         def initialize(@node : N)
         end
       end

       @para : Para(N)? = nil
       @saved : Para(N)? = nil

       def initialize(@notes : Builder(N), @root : N)
         super(@notes)
       end

       protected def line(text : String) : Nil
         para = @para
         if text.blank?
           @para = nil
         elsif text.starts_with?("# ")
           @para = nil
           add(@root, @notes.heading(text[2..]))
         elsif para && text.matches?(/^=+\s*$/)
           swap(@root, para.node, @notes.heading(para.text))
           @para = nil
         elsif para
           set(para, "#{para.text} #{text.strip}")
         else
           para = @para = Para(N).new(@notes.paragraph)
           add(@root, para.node)
           set(para, text.strip)
         end
       end

       protected def save : Nil
         @saved = @para
       end

       protected def restore : Nil
         @para = @saved
       end

       private def set(para : Para(N), text : String) : Nil
         old = para.text
         para.text = text
         @notes.text(para.node, text)
         log do
           para.text = old
           @notes.text(para.node, old)
         end
       end
     end
   end

``line`` sets ``@para`` without a log, so ``save`` and ``restore`` keep
it. The
paragraph's text changes on a node that already exists, so ``set`` logs
its old value. A new heading or paragraph goes through ``add``, and a
paragraph that turns into a heading through ``swap``.

With ``Tree``, a ``Notes::Builder(Node)`` over a small ``Node`` class like
the one in ``spec/spec_helper.cr``, it shows the partial line at once and
builds the same tree fed one character at a time as fed whole:

.. code-block:: crystal

   root = Node.new("root")
   parser = Notes::Parser.new(Tree.new, root)
   parser.feed("# Notes\n\nSome te")
   # heading("Notes"), para("Some te")
   parser.feed("xt.\n")
   # heading("Notes"), para("Some text.")

Testing
-------

Two tests catch most streaming bugs:

- Feed the same source whole and in slices of a few sizes (1, 2, 7, 64
  characters), and compare the trees. A difference is a change ``line`` made without
  ``add``, ``swap`` or ``log``, or state ``save`` does not keep.
- Count ``destroy`` calls in the test builder, and check that the nodes
  taken back are not in the tree.

The specs of each language in ``spec/`` do both
for every construct in a sample document. Give each list in the sample
two items or more, apart by a blank line: a list of one item hides a
list that splits where the tail settles.
