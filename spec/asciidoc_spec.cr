require "./spec_helper"
require "file_utils"

private SAMPLE = <<-'ADOC'
// A comment before the header
= The Title
Jane Doe <jane@example.org>; John Roe
v2.1, 2024-05-06: First draft
:product: Widget
:long: one \
two

== Introduction to {product}

The *{product}* is _small_
and `fast`. +
New line.

[[anchor]]
=== Notes {long}

NOTE: Mind the gap.

[WARNING]
====
Hot surface.
====

.Example
====
Inside an example.
====

[source,crystal]
.hello.cr
----
puts "hi" # <1>
----
<1> Prints.

//

[,ruby]
----
p 1
----

```js
let x = 1
```

....
literal  text
....

  indented literal

[quote, Ada Lovelace, Notes]
____
The engine *weaves*.
____

[verse, Poet]
____
Roses are red,
violets are blue.
____

> Markdown quote
> continues

* one
** nested
* [x] done
* [ ] todo
* two
+
Attached paragraph.
+
----
attached code
----

//

[loweralpha, start=3]
. third
. fourth

//

1. first
2. second

//

CPU:: The brain.
RAM::
  Memory.
Disk::: nested term
Cache;; semi

'''

<<<

- - -

[cols="1,^2,>1a"]
|===
|Name |Size |Notes

|a |b |* item
2+|spans two |c
.2+|tall |d |e
|f |g
|===

image::logo.png[Logo, 100]

toc::[]

****
Sidebar text.
****

--
Open text.
--

[abstract]
--
An abstract.
--

++++
<b>raw</b>
++++

////
Hidden.
////

[%hardbreaks]
Line one
line two

[source]
puts 1

## Markdown heading

Last paragraph.
ADOC

private def streamed(src : String, step : Int32, tree = AsciiDocTree.new) : Node
  root = Node.new("root")
  parser = Adoc::Parser.new(tree, root)
  src.each_char.each_slice(step) { |cs| parser.feed(cs.join) }
  root
end

private def blocks(src : String, dir : String? = nil) : Array(String)
  adoc(src, dir).children.map(&.to_s)
end

# Raises for blocks named `boom`.
private class BoomTree < AsciiDocTree
  def block(b : Adoc::Block(Node)) : Node?
    raise "boom" if b.name == "boom"
    super
  end
end

# Keeps what each block it is given holds.
private class RecordingTree < AsciiDocTree
  getter seen = [] of {String, String, Hash(String, String), String?, Array(String), Array(String), Array(String)}

  def block(b : Adoc::Block(Node)) : Node?
    @seen << {b.name, b.target, b.attributes, b.id, b.roles, b.content, b.source}
    super
  end
end

describe DocUtil::AsciiDoc::Parser do
  it "builds each block" do
    blocks(SAMPLE).should eq [
      %(h1("The Title")),
      %(meta("author=Jane Doe;email=jane@example.org;author=John Roe;revnumber=2.1;revdate=2024-05-06;revremark=First draft")),
      %(h2("Introduction to Widget")),
      %(text("The Widget is small and fast.\\nNew line.")),
      %(h3("Notes one two")),
      %(admonition:note[text("Mind the gap.")]),
      %(admonition:warning[text("Hot surface.")]),
      %(titled("Example")[text("Inside an example.")]),
      %(titled("hello.cr")[code:crystal("puts \\"hi\\" # <1>")]),
      %(ol:1:Arabic:Period[text("Prints.")]),
      %(code:ruby("p 1")),
      %(code:js("let x = 1")),
      %(code:("literal  text")),
      %(code:("indented literal")),
      %(quote[text("The engine weaves."), text("— Ada Lovelace, Notes")]),
      %(quote[text("Roses are red,\\nviolets are blue."), text("— Poet")]),
      %(quote[text("Markdown quote continues")]),
      %(ul("loose")[column1[text("one"), ul[text("nested")]], text("✓ done"), text("❏ todo"), column1[text("two"), text("Attached paragraph."), code:("attached code")]]),
      %(ol:3:LowerAlpha:Period[text("third"), text("fourth")]),
      %(ol:1:Arabic:Period[text("first"), text("second")]),
      %(definitions[term("CPU")[text("The brain.")], term("RAM")[text("Memory."), definitions[term("Disk")[text("nested term"), definitions[term("Cache")[text("semi")]]]]]]),
      %(rule),
      %(rule),
      %(rule),
      %(table:3:header[row[cell:1x1[text("Name")], cell:1x1:Center[text("Size")], cell:1x1:End[text("Notes")]], row[cell:1x1[text("a")], cell:1x1:Center[text("b")], cell:1x1:End[ul[text("item")]]], row[cell:2x1[text("spans two")], cell:1x1:End[text("c")]], row[cell:1x2[text("tall")], cell:1x1:Center[text("d")], cell:1x1:End[text("e")]], row[cell:1x1:Center[text("f")], cell:1x1:End[text("g")]]]),
      %(image("logo.png")),
      %(sidebar[text("Sidebar text.")]),
      %(text("Open text.")),
      %(code:asciidoc("[abstract]\\n--\\nAn abstract.\\n--")),
      %(code:asciidoc("++++\\n<b>raw</b>\\n++++")),
      %(text("Line one\\nline two")),
      %(code:("puts 1")),
      %(h2("Markdown heading")),
      %(text("Last paragraph.")),
    ]
  end

  it "builds streamed text as it builds the whole" do
    whole = adoc(SAMPLE).to_s
    [1, 2, 7, 64].each { |step| streamed(SAMPLE, step).to_s.should eq whole }
  end

  it "takes back the nodes of a partial line, and destroys them" do
    tree = AsciiDocTree.new
    root = Node.new("root")
    parser = Adoc::Parser.new(tree, root)
    parser.feed("== Ti")
    root.to_s.should eq %(root[h2("Ti")])
    first = root.children.first
    parser.feed("tle\nSome *te")
    root.to_s.should eq %(root[h2("Title"), text("Some *te")])
    parser.feed("xt*\n\n* a\n")
    root.to_s.should eq %(root[h2("Title"), text("Some text"), ul[text("a")]])
    tree.destroyed.should eq 4
    root.children.should_not contain(first)
  end

  it "destroys as many nodes as it takes back, whatever the slices" do
    [1, 7].each do |step|
      tree = AsciiDocTree.new
      streamed(SAMPLE, step, tree)
      tree.destroyed.should be > 0
    end
    tree = AsciiDocTree.new
    streamed(SAMPLE + "\n", SAMPLE.size + 1, tree)
    tree.destroyed.should eq 0
  end

  it "reads attribute entries, unsets them and resolves references forward" do
    blocks("{a} then\n:a: 1").should eq [%(text("{a} then :a: 1"))]
    blocks("{a} then\n\n:a: 1\n\n{a} then\n\n:a: 2\n\n{a}\n\n:a!:\n\n{a} {nbsp}x").should eq [
      %(text("{a} then")), %(text("1 then")), %(text("2")), %(text("{a} \\u00A0x")),
    ]
    blocks(":!a:\n:b: {a}{empty}\n\n{b}").should eq [%(text("{a}"))]
  end

  it "reads the header only at the top of the document" do
    blocks("Text.\n\n= Late\nJane").should eq [%(text("Text.")), %(h1("Late")), %(text("Jane"))]
    blocks("= T\n:author: Ann Lee\n:email: ann@x.org\n:revnumber: 3\n\nBy {author} ({firstname}).").should eq [
      %(h1("T")), %(meta("author=Ann Lee;email=ann@x.org;revnumber=3")), %(text("By Ann Lee (Ann).")),
    ]
    blocks("= T\n\nNo meta.").should eq [%(h1("T")), %(text("No meta."))]
    blocks(":leveloffset: +1\n\n= One\n\n== Two").should eq [%(h2("One")), %(h3("Two"))]
  end

  it "includes files relative to its directory" do
    dir = File.tempname("adoc")
    Dir.mkdir_p(File.join(dir, "sub"))
    File.write(File.join(dir, "a.adoc"), "== Included\n\ninclude::sub/b.adoc[]\n")
    File.write(File.join(dir, "sub", "b.adoc"), "From b.\n\n// tag::part[]\nTagged.\n// end::part[]\n")
    File.write(File.join(dir, "c.adoc"), "one\ntwo\nthree\nfour\n")
    begin
      blocks("include::a.adoc[]\n\nAfter.", dir).should eq [
        %(h2("Included")), %(text("From b.")), %(text("Tagged.")), %(text("After.")),
      ]
      blocks("include::sub/b.adoc[tag=part]", dir).should eq [%(text("Tagged."))]
      blocks("include::c.adoc[lines=2..3]", dir).should eq [%(text("two three"))]
      blocks("include::a.adoc[leveloffset=+1]\n\n== Back", dir).first.should eq %(h3("Included"))
      blocks("include::a.adoc[leveloffset=+1]\n\n== Back", dir).last.should eq %(h2("Back"))
      blocks("include::missing.adoc[]", dir).should eq [%(code:asciidoc("include::missing.adoc[]"))]
      blocks("\\include::a.adoc[]", dir).should eq [%(text("include::a.adoc[]"))]
      root = Node.new("root")
      parser = Adoc::Parser.new(AsciiDocTree.new, root) { dir }
      "include::c.adoc[]\n".each_char { |c| parser.feed(c.to_s) }
      root.to_s.should eq %(root[text("one two three four")])
    ensure
      FileUtils.rm_rf(dir)
    end
  end

  it "shows escaped directives as text" do
    blocks("\\include::x[]").should eq [%(text("include::x[]"))]
    blocks("a\n\\ifdef::x[]\nb").should eq [%(text("a ifdef::x[] b"))]
    blocks("----\n\\include::x[]\n----").should eq [%(code:("include::x[]"))]
    blocks("ifdef::nope[]\n\\include::x[]\nendif::[]\ntext").should eq [%(text("text"))]
  end

  it "reads underlined titles" do
    blocks("Title\n=====\nAn Author\n\ntext").should eq [
      %(h1("Title")), %(meta("author=An Author")), %(text("text")),
    ]
    blocks("One\n---\n\nTwo\n~~~~\n\nThree\n^^^^\n\nFour\n++++").should eq [
      %(h2("One")), %(h3("Two")), %(h4("Three")), %(h5("Four")),
    ]
    blocks("* a\n---").should eq [%(h2("* a"))]
  end

  it "reads no title from an underline of another length or inside a paragraph" do
    blocks("Title\n===").should eq [%(text("Title ==="))]
    blocks("text\nTitle\n-----").first.should eq %(text("text Title"))
  end

  it "takes a discrete title for a heading, not for the document header" do
    blocks("[discrete]\n= Title\n****\nx\n****").should eq [%(h1("Title")), %(sidebar[text("x")])]
    blocks("[float]\nTitle\n=====\ntext").should eq [%(h1("Title")), %(text("text"))]
    blocks("[#id]\n= Title\n:a: b\n\n{a}").should eq [%(h1("Title")), %(text("b"))]
  end

  it "keeps the style of a block when a later attribute list has none" do
    blocks("[quote]\n[#id]\ntext").should eq blocks("[#id]\n[quote]\ntext")
    blocks("[discrete]\n[.role]\n= Title\ntext").should eq [%(h1("Title")), %(text("text"))]
    blocks("[quote]\n[,Bob]\ntext").should eq [%(text("text"))]
  end

  it "prefers lists and macros to an underlined title marked as discrete" do
    blocks("[discrete]\n* a\n----\ncode\n----").should eq [%(ul[text("a")]), %(code:("code"))]
    blocks("[float]\nterm::\n------\ncode\n------").last.should eq %(code:("code"))
    blocks("* a\n---").should eq [%(h2("* a"))]
  end

  it "reads no underlined titles in lists" do
    blocks("- x\n* a\n----\ncode\n----").should eq [%(ul[column1[text("x"), ul[text("a")]]]), %(code:("code"))]
    blocks("* a\n+\n[discrete]\nTitle\n-----\ncode\n-----").should eq [%(ul("loose")[column1[text("a"), text("Title")]]), %(code:("code"))]
    blocks("* a\n\nTitle\n-----\ntext").should eq [%(ul[text("a")]), %(h2("Title")), %(text("text"))]
  end

  it "keeps or drops lines by conditionals" do
    blocks(<<-'ADOC').should eq [%(text("shown single any")), %(text("high")), %(text("equal"))]
      :flag:
      ifdef::flag[]
      shown
      endif::[]
      ifndef::flag[]
      hidden
      endif::[]
      ifdef::nope[]
      ifdef::flag[]
      nested
      endif::[]
      endif::[]
      ifdef::flag[single]
      ifdef::nope,flag[any]
      ifdef::nope+flag[all]
      ifndef::nope,flag[none]
      ifeval::[{level} > 1]
      undefined
      endif::[]

      :level: 3
      ifeval::[{level} > 1]
      high
      endif::[]

      ifeval::["{flag}" == ""]
      equal
      endif::[]
      ADOC
  end

  it "reads lists: depth, numbering, checklists, continuations and description lists" do
    blocks(". a\n.. b\n... c\n\n//\n\niv) four\nv) five\n\n//\n\n[upperroman]\nB. two").should eq [
      %(ol:1:Arabic:Period[column1[text("a"), ol:1:LowerAlpha:Period[column1[text("b"), ol:1:LowerRoman:Period[text("c")]]]]]),
      %(ol:4:LowerRoman:Paren[text("four"), text("five")]),
      %(ol:2:UpperRoman:Period[text("two")]),
    ]
    blocks("* a\n\n* b\n\n  literal\n- c").should eq [
      %(ul("loose")[text("a"), column1[text("b"), code:("literal"), ul[text("c")]]]),
    ]
    blocks("* a\ncontinued\n\nParagraph.").should eq [%(ul[text("a continued")]), %(text("Paragraph."))]
    blocks("Q?:: A.\nNext::\n\n[qanda]\nWho?:: Me.").should eq [
      %(definitions[term("Q?")[text("A.")], term("Next")]),
      %(definitions[term("Who?")[text("Me.")]]),
    ]
    blocks("<.> first\n<.> second").should eq [%(ol:1:Arabic:Period[text("first"), text("second")])]
  end

  it "splits table cells after non-ASCII text" do
    adoc("|===\n|é |b\n|===\n").children.join.should eq(
      %(table:2[row[cell:1x1[text("é")], cell:1x1[text("b")]]]))
    adoc("|===\n|ééé |漢\\|字\n|===\n").children.join.should eq(
      %(table:2[row[cell:1x1[text("ééé")], cell:1x1[text("漢|字")]]]))
    adoc("[separator=¦]\n|===\n¦é ¦b\\¦c\n|===\n").children.join.should eq(
      %(table:2[row[cell:1x1[text("é")], cell:1x1[text("b¦c")]]]))
  end

  it "reads tables: formats, column specs, cell specs and styles" do
    blocks(<<-'ADOC').should eq [
      [format=csv, options=header]
      |===
      a,"b, ""c"""
      1,2
      |===

      ,===
      x,y
      ,===

      :===
      k:v\:w
      :===

      [separator=;]
      |===
      ;a;b
      |===

      [cols="2*>"]
      |===
      |a |b |c |d
      |===

      [%header,cols="1,1"]
      |===
      |x
      |y
      3*|dup
      ^|z
      |===

      [cols="1a,1l"]
      |===
      |
      * in a cell

      [cols=2]
      !===
      !n1 !n2
      !===
      |  literal
        kept
      |===

      |===
      |a ^|centred >|right
      2.2+|big |c
      |d
      |===
      ADOC
      %(table:2:header[row[cell:1x1[text("a")], cell:1x1[text("b, \\"c\\"")]], row[cell:1x1[text("1")], cell:1x1[text("2")]]]),
      %(table:2[row[cell:1x1[text("x")], cell:1x1[text("y")]]]),
      %(table:2[row[cell:1x1[text("k")], cell:1x1[text("v:w")]]]),
      %(table:2[row[cell:1x1[text("a")], cell:1x1[text("b")]]]),
      %(table:2[row[cell:1x1:End[text("a")], cell:1x1:End[text("b")]], row[cell:1x1:End[text("c")], cell:1x1:End[text("d")]]]),
      %(table:2:header[row[cell:1x1[text("x")], cell:1x1[text("y")]], row[cell:1x1[text("dup")], cell:1x1[text("dup")]], row[cell:1x1[text("dup")], cell:1x1:Center[text("z")]]]),
      %(table:2[row[cell:1x1[column1[ul[text("in a cell")], table:2[row[cell:1x1[text("n1")], cell:1x1[text("n2")]]]]], cell:1x1[code:("literal\\n  kept")]]]),
      %(table:3[row[cell:1x1[text("a")], cell:1x1:Center[text("centred")], cell:1x1:End[text("right")]], row[cell:2x2[text("big")], cell:1x1[text("c")]], row[cell:1x1[text("d")]]]),
    ]
  end

  it "passes delimited blocks and block macros to the builder" do
    blocks("****\nSide.\n****\n\nimage::a.png[Alt text, 20]\n\ntoc::[]\n\n[NOTE]\n--\nN.\n--").should eq [
      %(sidebar[text("Side.")]), %(image("a.png")), %(admonition:note[text("N.")]),
    ]
    blocks("====\nOne.\n\nTwo.\n====\n\n--\nOpen.\n--\n\n++++\n<i>x</i>\n++++\n\nvideo::v.mp4[]").should eq [
      %(column1[text("One."), text("Two.")]), %(text("Open.")),
      %(code:asciidoc("++++\\n<i>x</i>\\n++++")), %(code:asciidoc("video::v.mp4[]")),
    ]
  end

  it "gives the builder the name, target, attributes and lines of a block" do
    tree = RecordingTree.new
    Adoc::Parser.new(tree, Node.new("root")).feed(<<-'ADOC' + "\n")
      [#top.wide%open, title="T"]
      image::a.png[Alt, 20]

      [abstract.lead]
      --
      Inside.
      --
      ADOC
    tree.seen.should eq [
      {"image", "a.png", {"1" => "Alt", "2" => "20", "alt" => "Alt", "width" => "20", "title" => "T", "open-option" => ""},
       "top", ["wide"], [] of String, ["[#top.wide%open, title=\"T\"]", "image::a.png[Alt, 20]"]},
      {"abstract", "", {"1" => "abstract"}, nil, ["lead"], ["Inside."], ["[abstract.lead]", "--", "Inside.", "--"]},
    ]
  end

  it "shows a block whose builder method raises as written" do
    root = Node.new("root")
    Adoc::Parser.new(BoomTree.new, root).feed("[#x.y]\nboom::t[a]\n\nText.")
    root.children.map(&.to_s).should eq [%(code:asciidoc("[#x.y]\\nboom::t[a]")), %(text("Text."))]
  end

  it "resolves paths from its directory" do
    parser = Adoc::Parser.new(AsciiDocTree.new, Node.new("root"), dir: "/docs")
    parser.dir.should eq "/docs"
    Adoc::Parser.new(AsciiDocTree.new, Node.new("root")) { "/x" }.dir.should eq "/x"
  end
end

describe DocUtil::AsciiDoc::Inline do
  it "marks constrained and unconstrained quotes" do
    marks(Adoc::Inline.spans("*b* **x**y _i_ __j__k `c` ``d``e")).should eq [
      {"b", DocUtil::Mark::Bold}, {" ", DocUtil::Mark::None}, {"x", DocUtil::Mark::Bold},
      {"y ", DocUtil::Mark::None}, {"i", DocUtil::Mark::Italic}, {" ", DocUtil::Mark::None},
      {"j", DocUtil::Mark::Italic}, {"k ", DocUtil::Mark::None}, {"c", DocUtil::Mark::Code},
      {" ", DocUtil::Mark::None}, {"d", DocUtil::Mark::Code}, {"e", DocUtil::Mark::None},
    ]
    Adoc::Inline.spans("2*3*4 a_b_c *open").join(&.text).should eq "2*3*4 a_b_c *open"
  end

  it "marks highlights, roles, superscripts and subscripts" do
    marks(Adoc::Inline.spans("#h# ##i##j [.line-through]#s# [.big]#b# E=mc^2^ H~2~O")).should eq [
      {"h", DocUtil::Mark::Highlight}, {" ", DocUtil::Mark::None}, {"i", DocUtil::Mark::Highlight},
      {"j ", DocUtil::Mark::None}, {"s", DocUtil::Mark::Struck}, {" b E=mc", DocUtil::Mark::None},
      {"2", DocUtil::Mark::Super}, {" H", DocUtil::Mark::None}, {"2", DocUtil::Mark::Sub},
      {"O", DocUtil::Mark::None},
    ]
  end

  it "nests marks" do
    marks(Adoc::Inline.spans("*bold _both_*")).should eq [
      {"bold ", DocUtil::Mark::Bold}, {"both", DocUtil::Mark::Bold | DocUtil::Mark::Italic},
    ]
  end

  it "reads passthroughs as text" do
    marks(Adoc::Inline.spans("+*a*+ ++*b*++ +++<c>+++ pass:[*d*] `+*e*+`")).should eq [
      {"*a* *b* <c> *d* ", DocUtil::Mark::None}, {"*e*", DocUtil::Mark::Code},
    ]
  end

  it "shows links, cross references and footnotes by their text" do
    marks(Adoc::Inline.spans("https://a.org, https://b.org[B] link:c.html[C] mailto:d@x.org[] <<e>> <<f,F>> xref:g[G]")).should eq [
      {"https://a.org", DocUtil::Mark::Link}, {", ", DocUtil::Mark::None}, {"B", DocUtil::Mark::Link},
      {" ", DocUtil::Mark::None}, {"C", DocUtil::Mark::Link}, {" ", DocUtil::Mark::None},
      {"d@x.org", DocUtil::Mark::Link}, {" ", DocUtil::Mark::None}, {"e", DocUtil::Mark::Link},
      {" ", DocUtil::Mark::None}, {"F", DocUtil::Mark::Link}, {" ", DocUtil::Mark::None},
      {"G", DocUtil::Mark::Link},
    ]
    marks(Adoc::Inline.spans("a.footnote:[Note *b*] c")).should eq [
      {"a.", DocUtil::Mark::None}, {"Note ", DocUtil::Mark::Note},
      {"b", DocUtil::Mark::Note | DocUtil::Mark::Bold}, {" c", DocUtil::Mark::None},
    ]
  end

  it "reads inline macros" do
    marks(Adoc::Inline.spans("kbd:[Ctrl+T] btn:[OK] menu:File[Save] image:logo.png[Logo] image:a_b.png[]")).should eq [
      {"Ctrl+T", DocUtil::Mark::Code}, {" ", DocUtil::Mark::None}, {"OK", DocUtil::Mark::Bold},
      {" ", DocUtil::Mark::None}, {"File › Save", DocUtil::Mark::Bold}, {" Logo a b", DocUtil::Mark::None},
    ]
  end

  it "reads attribute references, replacements, entities and escapes" do
    Adoc::Inline.spans("{a} {b} {plus}{startsb}{endsb} \\{a}", {"a" => "A"}).join(&.text).should eq "A {b} +[] {a}"
    Adoc::Inline.spans("(C) (R) (TM) a -- b a--b ... -> => <- <= it's").join(&.text).should eq(
      "© ® ™ a — b a—b … → ⇒ ← ⇐ it’s")
    Adoc::Inline.spans("&amp; &#65; &#x42; &bogus;").join(&.text).should eq "& A B &bogus;"
    Adoc::Inline.spans("\\*a* \\**b** \\link:x[y]").join(&.text).should eq "*a* **b** link:x[y]"
  end

  it "breaks lines softly, and hard after a plus" do
    Adoc::Inline.spans("a\nb +\nc").join(&.text).should eq "a b\nc"
  end
end
