require "./spec_helper"

private SAMPLE = <<-RST
=====
Title
=====

Section
-------

Some *em* and **strong** text with ``code``, a link_ and |sub|.

.. |sub| replace:: a substitution

- one
- two

  - deep

#. first
#. second

term
   Its definition.

:field: value

-a, --all  Shows everything.

| line one
| line two

A literal block follows::

    literal

>>> 1 + 1
2

.. note:: Take note.

+-----+-----+
| a   | b   |
+=====+=====+
| spans both|
+-----------+

=====  =====
x      y
=====  =====
1      2
=====  =====

.. unknown:: directive

.. [1] A footnote.

----

Text.

    Quoted text.

    -- Someone
RST

private def streamed(src : String, step : Int32) : Node
  root = Node.new("root")
  parser = Rst::Parser.new(RstTree.new, root)
  src.each_char.each_slice(step) { |cs| parser.feed(cs.join) }
  root
end

describe DocUtil::RestructuredText::Parser do
  it "builds each block" do
    rst(SAMPLE).children.map(&.to_s).should eq [
      %(h1("Title")),
      %(h2("Section")),
      %(text("Some em and strong text with code, a link and a substitution.")),
      %(ul[text("one"), column0[text("two"), ul[text("deep")]]]),
      %(ol:1:Arabic:Period[text("first"), text("second")]),
      %(definitions[term("term")[text("Its definition.")]]),
      %(field[field("field")[text("value")]]),
      %(option[field("-a, --all")[text("Shows everything.")]]),
      %(column0[text("line one"), text("line two")]),
      %(text("A literal block follows:")),
      %(code:("literal")),
      %(code:python(">>> 1 + 1\\n2")),
      %(note("Take note.")),
      %(table:2:header[row[cell:1x1[text("a")], cell:1x1[text("b")]], row[cell:2x1[text("spans both")]]]),
      %(table:2:header[row[cell:1x1[text("x")], cell:1x1[text("y")]], row[cell:1x1[text("1")], cell:1x1[text("2")]]]),
      %(code:rst(".. unknown:: directive")),
      %(footnote[field("[1]")[text("A footnote.")]]),
      %(rule),
      %(text("Text.")),
      %(quote[text("Quoted text."), text("— Someone")]),
    ]
  end

  it "builds streamed text as it builds the whole" do
    whole = rst(SAMPLE).to_s
    [1, 2, 5, 64].each { |step| streamed(SAMPLE, step).to_s.should eq whole }
  end

  it "keeps a list open whose next item the line after its first decides" do
    src = "term a\n   one\n\nterm b\n   two\n\n-a\n    first\n\n-b\n    second\n\n1. x\n   y\n\nAfter.\n"
    whole = rst(src).to_s
    rst(src).children.map(&.kind).should eq ["definitions", "option", "ol:1:Arabic:Period", "text"]
    [1, 3].each { |step| streamed(src, step).to_s.should eq whole }
    root = Node.new("root")
    parser = Rst::Parser.new(RstTree.new, root)
    src.each_line(chomp: false) { |l| parser.feed(l) }
    root.to_s.should eq whole
  end

  it "builds a partial line, and takes it back as the line goes on" do
    root = Node.new("root")
    tree = RstTree.new
    parser = Rst::Parser.new(tree, root)
    parser.feed("Hel")
    root.to_s.should eq %(root[text("Hel")])
    parser.feed("lo\n==")
    root.to_s.should eq %(root[text("Hello ==")])
    parser.feed("===\n\nNext.\n")
    root.to_s.should eq %(root[h1("Hello"), text("Next.")])
    tree.destroyed.should be > 0
  end

  it "restyles a substitution defined after its reference" do
    root = Node.new("root")
    parser = Rst::Parser.new(RstTree.new, root)
    parser.feed("Uses |name|.\n\nMore.\n\nAnd more.\n\n")
    root.children.first.text.should eq "Uses |name|."
    parser.feed(".. |name| replace:: the name\n\n")
    root.children.first.text.should eq "Uses the name."
  end

  it "shows the whole value of a substitution streamed after its reference" do
    src = "Uses |name|.\n\nMore.\n\n.. |name| replace:: the name\n"
    streamed(src, 1).children.first.text.should eq "Uses the name."
  end

  it "numbers sections by the order their adornments appear" do
    rst("A\n~\n\nB\n*\n\nC\n~\n").children.map(&.kind).should eq ["h1", "h2", "h1"]
  end

  it "reads enumerated lists in letters and roman numerals" do
    rst("(c) one\n(d) two\n\niv. four\nv. five\n").children.map(&.kind).should eq [
      "ol:3:LowerAlpha:Parens", "ol:4:LowerRoman:Period",
    ]
  end

  it "reads markup above a line of punctuation as that markup, not as a title" do
    rst("- b\n----").children.map(&.to_s).should eq [%(ul[text("b")]), "rule"]
    rst("| x\n----").children.map(&.to_s).should eq [%(column0[text("x")]), "rule"]
    rst(":f: v\n-----").children.map(&.to_s).should eq [%(field[field("f")[text("v")]]), "rule"]
    rst("1. x\n----").children.map(&.to_s).should eq [%(h1("1. x"))]
  end

  it "reads an enumerated item only where the next line fits one" do
    rst("1. x\ntext").children.map(&.to_s).should eq [%(text("1. x text"))]
    rst("a) x\nc) y").children.map(&.to_s).should eq [%{text("a) x c) y")}]
    rst("1. x\n2. y\ntext").children.map(&.to_s).should eq [
      %(ol:1:Arabic:Period[text("x")]), %(text("2. y text")),
    ]
    rst("1. x\n   more\n#. y").children.map(&.to_s).should eq [
      %(ol:1:Arabic:Period[text("x more"), text("y")]),
    ]
    rst("iv. x\nv. y").children.map(&.to_s).should eq [%(ol:4:LowerRoman:Period[text("x"), text("y")])]
  end

  it "makes a list loose when a blank line parts its items" do
    rst("- a\n- b\n").children.first.text.should eq ""
    rst("- a\n\n- b\n").children.first.text.should eq "loose"
  end

  it "builds list and CSV tables" do
    root = rst(<<-RST)
    .. list-table::
       :header-rows: 1

       * - a
         - b
       * - 1
         - 2

    .. csv-table::
       :header: "x", "y"

       "1, 2", 3
    RST
    root.children.map(&.to_s).should eq [
      %(table:2:header[row[cell:1x1[text("a")], cell:1x1[text("b")]], row[cell:1x1[text("1")], cell:1x1[text("2")]]]),
      %(table:2:header[row[cell:1x1[text("x")], cell:1x1[text("y")]], row[cell:1x1[text("1, 2")], cell:1x1[text("3")]]]),
    ]
  end

  it "hides directives the builder drops, and comments" do
    rst(".. contents::\n\n.. a comment\n   more\n\nText.\n").children.map(&.to_s).should eq [%(text("Text."))]
  end

  it "passes directives to the builder" do
    rst(".. box::\n\n   One.\n\n   Two.\n").children.first.to_s.should eq %(box[column1[text("One."), text("Two.")]])
    rst(".. say:: *hi*\n").children.first.spans.map(&.marks).should eq [DocUtil::Mark::Italic]
    rst(".. epigraph::\n\n   Words.\n\n   -- Someone\n").children.first.to_s.should eq %(quote[text("Words."), text("— Someone")])
  end

  it "shows the standard admonitions with the builder's admonition by default" do
    rst(".. warning:: Hot.\n\n   Very.\n").children.first.to_s.should eq %(admonition:warning[text("Hot."), text("Very.")])
  end

  it "shows a directive whose builder method raises as written" do
    rst(".. boom:: x\n").children.first.to_s.should eq %(code:rst(".. boom:: x"))
  end

  it "resolves paths from its directory" do
    rst(".. where:: a.csv\n", dir: "/docs").children.first.text.should eq "/docs/a.csv"
    rst(".. where:: /b.csv\n", dir: "/docs").children.first.text.should eq "/b.csv"
  end
end

describe DocUtil::RestructuredText::Inline do
  it "marks emphasis, strong emphasis, literals and roles" do
    marks(Rst::Inline.spans("*a* **b** ``c`` :strong:`d` `e`")).should eq [
      {"a", DocUtil::Mark::Italic}, {" ", DocUtil::Mark::None}, {"b", DocUtil::Mark::Bold},
      {" ", DocUtil::Mark::None}, {"c", DocUtil::Mark::Code}, {" ", DocUtil::Mark::None},
      {"d", DocUtil::Mark::Bold}, {" ", DocUtil::Mark::None}, {"e", DocUtil::Mark::Italic},
    ]
  end

  it "shows references by their text" do
    Rst::Inline.spans("see `the docs <https://x.org>`_ and word_ and [1]_").map(&.text).should eq [
      "see ", "the docs", " and ", "word", " and ", "[1]",
    ]
  end

  it "leaves markup that does not close, or sits in a word, as text" do
    Rst::Inline.spans("2*3*4 and *open").join(&.text).should eq "2*3*4 and *open"
  end

  it "leaves an underscore with no name before it as text" do
    marks(Rst::Inline.spans("foo _ bar")).should eq [{"foo _ bar", DocUtil::Mark::None}]
    marks(Rst::Inline.spans("a _ b name_ c")).should eq [
      {"a _ b ", DocUtil::Mark::None}, {"name", DocUtil::Mark::Link}, {" c", DocUtil::Mark::None},
    ]
  end

  it "reads escapes and substitutions" do
    Rst::Inline.spans("\\*x\\* |a|", {"a" => "A"}).join(&.text).should eq "*x* A"
  end
end
