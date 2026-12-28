require "./spec_helper"
require "file_utils"

private alias Kind = DocUtil::RegionKind

private def md_parser
  DocUtil::Markdown::Parser.new(MarkdownTree.new, Node.new("root"))
end

private def rst_parser(dir : String? = nil)
  Rst::Parser.new(RstTree.new, Node.new("root"), dir: dir)
end

private def adoc_parser(dir : String? = nil)
  Adoc::Parser.new(AsciiDocTree.new, Node.new("root"), dir: dir)
end

private def man_parser(dir : String? = nil)
  Man::Parser.new(ManTree.new, Node.new("root"), dir: dir)
end

# Returns the regions of *src* as tuples, fed whole to *parser*.
private def regions(parser, src : String) : Array({Kind, Int32, Int32})
  parser.feed(src)
  parser.regions.map { |r| {r.kind, r.first, r.last} }
end

# Expects the same regions from the parsers of the block however *src* is
# cut into pieces, with and without its final newline.
private def expect_steady(src : String, &) : Nil
  {src + "\n", src}.each do |s|
    whole = yield
    whole.feed(s)
    single = yield
    s.each_char { |c| single.feed(c.to_s) }
    single.regions.should eq(whole.regions)
    rng = Random.new(7)
    5.times do
      parser = yield
      chars = s.chars
      until chars.empty?
        parser.feed(chars.shift(rng.rand(1..40)).join)
      end
      parser.regions.should eq(whole.regions)
    end
  end
end

# Expects ordered regions that hold every line of *src* that is not blank.
private def expect_cover(regions : Array(DocUtil::Region), src : String) : Nil
  row = 0
  lines = src.lines
  regions.each do |r|
    r.first.should be >= row
    r.last.should be >= r.first
    lines[row...r.first].all?(&.blank?).should be_true
    lines[r.first].blank?.should be_false
    lines[r.last].blank?.should be_false
    row = r.last + 1
  end
  lines[row..].all?(&.blank?).should be_true
end

private RST = <<-'RST'
Title
=====

Some text
on two lines::

    literal

    more

- one

  1. nested
- two

.. a comment
   goes on

.. _target: https://example.org

.. |sub| replace:: text

.. note:: Mind

   the gap

.. [1] A footnote

::

  after a lone marker

=====  =====
a      b
=====  =====
1      2
=====  =====

+---+---+
| a | b |
+---+---+

term
  A definition

:field: value

-a  option

>>> 1 + 1
2

| line
| block

----

  A quote

  - with a list

__ https://example.org

Last words
RST

private ADOC = <<-'ADOC'
= Title

== Section

Some text
on two lines.

* one
** nested
* two

----
listing

more
----

term:: A definition

|===
|a |b
|===

____
A quote
____

[source]
puts 1

image::x.png[]

'''

 literal

Last words
ADOC

private MAN = <<-'MAN'
.TH X 1
.SH NAME
x \- a thing
.SH DESCRIPTION
Some text.
.PP
More text.
.TP
.B \-a
An option.
MAN

private MD = <<-'MD'
# Title

Setext
======

Some text
on two lines
| a | b |
|---|---|
| 1 | 2 |

| c |
|---|
| 3 |

- one

  lazy

  - nested
- two

```crystal
puts 1

puts 2
```

    indented

    more

***

> a quote
goes on

Last words
MD

describe DocUtil::Markdown::Parser do
  describe "#regions" do
    it "gives the kind and lines of the blocks" do
      regions(md_parser, MD).should eq([
        {Kind::Heading, 0, 0}, {Kind::Heading, 2, 3}, {Kind::Paragraph, 5, 6},
        {Kind::Table, 7, 9}, {Kind::Table, 11, 13}, {Kind::List, 15, 20},
        {Kind::Literal, 22, 26}, {Kind::Literal, 28, 30}, {Kind::Rule, 32, 32},
        {Kind::Quote, 34, 35}, {Kind::Paragraph, 37, 37},
      ])
    end

    it "does not depend on how the source is cut" do
      expect_steady(MD) { md_parser }
      expect_steady("a\n---\nb\n| x |\n|---|\n\n1. a\n\n\n   b\nc") { md_parser }
    end

    it "puts every line that is not blank in one region" do
      parser = md_parser
      parser.feed(MD)
      expect_cover(parser.regions, MD)
    end

    it "gives front matter a region, and the lines after it theirs" do
      src = "---\na: 1\n\nb: 2\n---\n\n# T\ntext"
      regions(md_parser, src).should eq([
        {Kind::FrontMatter, 0, 4}, {Kind::Heading, 6, 6}, {Kind::Paragraph, 7, 7},
      ])
      expect_steady(src) { md_parser }
      expect_steady("---\na: 1\nb") { md_parser }
    end

    it "is empty without blocks" do
      regions(md_parser, "\n\n").should be_empty
    end
  end
end

# Returns the kind and first line of the top-level nodes of *root*.
private def located(root : Node) : Array({String, Int32?})
  root.children.map { |n| {n.kind, n.line} }
end

describe DocUtil::Builder do
  describe "#locate" do
    it "gives the first line of Markdown blocks" do
      src = "one\n\nTitle\n=====\n\ntext\na | b\n--|--\n1 | 2\n\n- x\n\n  y\n"
      located(markdown(src)).should eq([{"text", 0}, {"h1", 2}, {"text", 5}, {"table:Start,Start", 6}, {"ul", 10}])
    end

    it "gives the first line of a table that starts its block" do
      located(markdown("a\n\nb | c\n--|--\n")).should eq([{"text", 0}, {"table:Start,Start", 2}])
    end

    it "gives the same lines however the source is cut" do
      whole = located(markdown(MD))
      root = Node.new("root")
      parser = DocUtil::Markdown::Parser.new(MarkdownTree.new, root)
      MD.each_char { |c| parser.feed(c.to_s) }
      located(root).should eq(whole)
    end

    it "gives the first line of reStructuredText, man and AsciiDoc blocks" do
      located(rst("Title\n=====\n\none\n\n* x\n")).should eq([{"h1", 0}, {"text", 3}, {"ul", 5}])
      located(man(".SH NAME\nfoo\n.SH TEXT\nbar\n")).compact_map(&.[1]).should eq([0, 1, 2, 3])
      located(adoc("one\n\n* x\n")).should eq([{"text", 0}, {"ul", 2}])
    end
  end
end

describe DocUtil::BlockStream do
  describe "#regions" do
    it "gives the kind and lines of reStructuredText blocks" do
      regions(rst_parser, RST).should eq([
        {Kind::Heading, 0, 1}, {Kind::Paragraph, 3, 4}, {Kind::Literal, 6, 8},
        {Kind::List, 10, 13}, {Kind::Comment, 15, 16}, {Kind::Target, 18, 18},
        {Kind::Substitution, 20, 20}, {Kind::Directive, 22, 24}, {Kind::Footnote, 26, 26},
        {Kind::Paragraph, 28, 28}, {Kind::Literal, 30, 30}, {Kind::Table, 32, 36},
        {Kind::Table, 38, 40}, {Kind::Definitions, 42, 43}, {Kind::Fields, 45, 45},
        {Kind::Options, 47, 47}, {Kind::Doctest, 49, 50}, {Kind::LineBlock, 52, 53},
        {Kind::Rule, 55, 55}, {Kind::Quote, 57, 59}, {Kind::Target, 61, 61},
        {Kind::Paragraph, 63, 63},
      ])
    end

    it "gives the kind and lines of AsciiDoc blocks" do
      regions(adoc_parser, ADOC).should eq([
        {Kind::Heading, 0, 0}, {Kind::Heading, 2, 2}, {Kind::Paragraph, 4, 5},
        {Kind::List, 7, 9}, {Kind::Literal, 11, 15}, {Kind::Definitions, 17, 17},
        {Kind::Table, 19, 21}, {Kind::Quote, 23, 25}, {Kind::Other, 27, 28},
        {Kind::Directive, 30, 30}, {Kind::Rule, 32, 32}, {Kind::Literal, 34, 34},
        {Kind::Paragraph, 36, 36},
      ])
    end

    it "gives ordered regions for man pages" do
      found = regions(man_parser, MAN)
      found.count(&.[0].heading?).should eq(2)
      found.each_cons_pair { |a, b| b[1].should be >= a[1] }
      found.last[2].should eq(9)
    end

    it "does not depend on how the source is cut" do
      expect_steady(RST) { rst_parser }
      expect_steady(ADOC) { adoc_parser }
      expect_steady(MAN) { man_parser }
    end

    it "puts every line of a reStructuredText document in one region" do
      paths = Dir.glob(File.join(__DIR__, "..", "guides", "*.rst"))
      paths.should_not be_empty
      (paths.map { |path| File.read(path) } << RST).each do |src|
        parser = rst_parser
        parser.feed(src)
        expect_cover(parser.regions, src)
      end
    end

    it "counts lines that end in CRLF and lines with tabs" do
      regions(rst_parser, "A\r\n=\r\n\r\n\tquote\r\n\r\ntext\r\n").should eq([
        {Kind::Heading, 0, 1}, {Kind::Quote, 3, 3}, {Kind::Paragraph, 5, 5},
      ])
    end

    it "takes a malformed grid table for a paragraph" do
      regions(rst_parser, "+---+\ntext\n").should eq([{Kind::Paragraph, 0, 1}])
    end

    it "does not depend on how titles, items and escaped directives are cut" do
      ["- b\n----\n\n| x\n----\n\n1. x\ntext\n\n1. x\n2. y\ntext\n\niv. x\nv. y",
       "1. x\n----\n\ntext"].each { |src| expect_steady(src) { rst_parser } }
      ["Title\n=====\nAn Author\n\nOne\n---\ntext\n\n* a\n---\n\n\\include::x[]\n\ninclude::x[]",
       "[discrete]\n= Title\n****\nx\n****\n\n[float]\nTwo\n~~~\ntext"].each do |src|
        expect_steady(src) { adoc_parser }
      end
    end

    it "is empty without blocks" do
      regions(rst_parser, "\n\n").should be_empty
      regions(adoc_parser, "").should be_empty
    end

    it "counts the source lines around skipped and included AsciiDoc lines" do
      dir = File.tempname("docutil")
      Dir.mkdir(dir)
      File.write(File.join(dir, "part.adoc"), "one\n\ntwo\n")
      src = "ifdef::nope[]\nhidden\nendif::[]\ntext\n\ninclude::part.adoc[]\n\nlast\n"
      regions(adoc_parser(dir), src).should eq([
        {Kind::Paragraph, 3, 3}, {Kind::Paragraph, 5, 5}, {Kind::Paragraph, 5, 5},
        {Kind::Paragraph, 7, 7},
      ])
    ensure
      FileUtils.rm_rf(dir) if dir
    end
  end
end
