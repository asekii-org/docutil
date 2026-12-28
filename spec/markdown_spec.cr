require "./spec_helper"

private SAMPLE = <<-MD
# Title

Some *em* and **strong** text
that wraps on and on.

- one
- two
  - deep

1. first
2. second

> quoted
lazy

```crystal
puts 1
```

    indented

| a | b | c |
|:--|:-:|--:|
| 1 | 2 | 3 |

---
MD

private def streamed(src : String, step : Int32) : Node
  root = Node.new("root")
  parser = DocUtil::Markdown::Parser.new(MarkdownTree.new, root)
  src.each_char.each_slice(step) { |cs| parser.feed(cs.join) }
  root
end

# Shows front matter as a node of its own.
private class FrontTree < MarkdownTree
  def front_matter(text : String) : Node?
    Node.new("front", text)
  end
end

# Counts the texts set.
private class CountingTree < MarkdownTree
  getter texts = 0

  def text(node : Node, spans : Array(DocUtil::Span)) : Nil
    @texts += 1
    super
  end
end

private def fronted(src : String) : String
  root = Node.new("root")
  DocUtil::Markdown::Parser.new(FrontTree.new, root).feed(src)
  root.to_s
end

# Returns what a reader can see of *parser*'s document: each block with its
# line, and the regions.
private def seen(root : Node, parser)
  {root.children.map { |n| {n.to_s, n.line} }, parser.regions}
end

# Expects *src* fed one character at a time to show after each what the text
# so far shows when fed whole.
private def expect_prefixes(src : String, tree : MarkdownTree.class) : Nil
  root = Node.new("root")
  parser = DocUtil::Markdown::Parser.new(tree.new, root)
  src.each_char_with_index do |c, i|
    parser.feed(c.to_s)
    whole_root = Node.new("root")
    whole = DocUtil::Markdown::Parser.new(tree.new, whole_root)
    whole.feed(src[..i])
    seen(root, parser).should eq(seen(whole_root, whole)), "after #{src[..i].inspect}"
  end
end

describe DocUtil::Markdown::Parser do
  describe "front matter" do
    it "is shown by the builder, by default not at all" do
      src = "---\ntitle: A: b\n\ntags:\n- x\n  # y\n---\n\n# T\n"
      markdown(src).to_s.should eq %(root[h1("T")])
      fronted(src).should eq %(root[front("title: A: b\\n\\ntags:\\n- x\\n  # y"), h1("T")])
    end

    it "can have empty values, brackets, quoted keys and a comment first" do
      markdown("---\ntitle: \ndescription:\ntags: []\n---\ntext\n").to_s.should eq %(root[text("text")])
      markdown("---\n# note\n\"a b\": [\n  x\n]\n---\ntext\n").to_s.should eq %(root[text("text")])
    end

    it "can be empty, end in dots, in CRLF lines and without a line break" do
      fronted("---\n---\ntext").should eq %(root[front, text("text")])
      fronted("---\na: 1\n...\ntext").should eq %(root[front("a: 1"), text("text")])
      fronted("---\r\na: 1\r\n---\r\ntext\r\n").should eq %(root[front("a: 1"), text("text")])
      fronted("--- \na: 1\n---").should eq %(root[front("a: 1")])
    end

    it "is Markdown until it is closed" do
      fronted("---\na: 1\nb: 2\n").should eq %(root[rule, text("a: 1 b: 2")])
      fronted("---\na: 1\n----\n").should eq %(root[rule, h2("a: 1")])
    end

    it "is not read where a rule starts the document" do
      fronted("---\n\na: 1\n\n---\n").should eq %(root[rule, text("a: 1"), rule])
      fronted("---\nprose\n---\n").should eq %(root[rule, h2("prose")])
      fronted("---\na: 1\n\nprose\n\n---\n").should eq %(root[rule, text("a: 1"), text("prose"), rule])
      fronted("---\n# T\n\n- x\n\n---\n").should eq %(root[rule, h1("T"), ul[item[text("x")]], rule])
      fronted("---\n**a**: 1\n---\n").should eq %(root[rule, h2("a: 1")])
    end

    it "is read at the start only, once" do
      fronted("\n---\na: 1\n---\n").should eq %(root[rule, h2("a: 1")])
      fronted("---\na: 1\n---\n---\nb: 2\n---\n").should eq %(root[front("a: 1"), rule, h2("b: 2")])
    end

    it "shows after each character what the text so far shows as a whole" do
      [
        "---\ntitle: A\n\ntags:\n- x\n\n- y\nb: |\n  c\n\n    d\n---\n\n# T\n\ntext\n",
        "---\ntitle: \ndescription: \ntags: []\n---\n\ntext",
        "---\r\na: 1\r\n...\r\ntext\r\n- x",
        "---\n---\n---\n",
        "---\na: 1\n--- x\n---\n",
        "---\na: 1\n----\nb: 2\n---\n",
        "---\n\na: 1\n\n---\n",
        "---\nprose\n---\n",
        "---\na: 1\n\nprose\n---\n",
        "---\na | b: c\n- | -\n---\n",
        "---\n# a\n\n- x\n---\ntext\n",
        SAMPLE,
      ].each do |src|
        expect_prefixes(src, MarkdownTree)
        expect_prefixes(src, FrontTree)
      end
    end

    it "destroys the blocks it was shown as" do
      root = Node.new("root")
      tree = MarkdownTree.new
      parser = DocUtil::Markdown::Parser.new(tree, root)
      parser.feed("---\na: 1\n")
      tree.destroyed.should eq 0
      parser.feed("---\n")
      root.children.should be_empty
      tree.destroyed.should eq 2
    end

    it "sets no text on the blocks it destroyed" do
      tree = CountingTree.new
      parser = DocUtil::Markdown::Parser.new(tree, Node.new("root"))
      parser.feed("---\na: 1\n")
      tree.texts.should eq 1
      parser.feed("---\n")
      tree.texts.should eq 1
      DocUtil::Markdown::Parser.new(tree, Node.new("root")).feed("---\na: 1\n---\n")
      tree.texts.should eq 1
    end
  end

  it "builds each block" do
    markdown(SAMPLE).children.map(&.to_s).should eq [
      %(h1("Title")),
      %(text("Some em and strong text that wraps on and on.")),
      %(ul[item[text("one")], item[text("two"), ul[item[text("deep")]]]]),
      %(ol1[item[text("first")], item[text("second")]]),
      %(quote[text("quoted lazy")]),
      %(code:crystal("puts 1")),
      %(code:("indented")),
      %(table:Start,Center,End[row("a|b|c"), row("1|2|3")]),
      %(rule),
    ]
  end

  it "builds streamed text as it builds the whole" do
    whole = markdown(SAMPLE).to_s
    [1, 2, 3, 7, 64].each { |step| streamed(SAMPLE, step).to_s.should eq whole }
  end

  it "builds a partial line, and takes it back as the line goes on" do
    root = Node.new("root")
    tree = MarkdownTree.new
    parser = DocUtil::Markdown::Parser.new(tree, root)
    parser.feed("# Ti")
    root.to_s.should eq %(root[h1("Ti")])
    parser.feed("tle\n\n```")
    root.to_s.should eq %(root[h1("Title"), code:])
    parser.feed("cr\nx")
    root.to_s.should eq %(root[h1("Title"), code:cr("x")])
    tree.destroyed.should be > 0
  end

  it "makes a list loose when a blank line parts its items" do
    markdown("- a\n- b\n").children.first.text.should eq ""
    markdown("- a\n\n- b\n").children.first.text.should eq "loose"
  end

  it "keeps the marks of inline markup" do
    markdown("# A *b*\n").children.first.spans.map(&.marks).should eq [DocUtil::Mark::None, DocUtil::Mark::Italic]
  end
end

describe DocUtil::Markdown::Inline do
  it "marks emphasis, strikethrough, code and links" do
    marks(DocUtil::Markdown::Inline.spans("a **b** *c* ~~d~~ `e` [f](u)")).should eq [
      {"a ", DocUtil::Mark::None}, {"b", DocUtil::Mark::Bold}, {" ", DocUtil::Mark::None},
      {"c", DocUtil::Mark::Italic}, {" ", DocUtil::Mark::None}, {"d", DocUtil::Mark::Struck},
      {" ", DocUtil::Mark::None}, {"e", DocUtil::Mark::Code}, {" ", DocUtil::Mark::None},
      {"f", DocUtil::Mark::Link},
    ]
  end

  it "leaves unmatched delimiters as text" do
    marks(DocUtil::Markdown::Inline.spans("**a*")).should eq [{"*", DocUtil::Mark::None}, {"a", DocUtil::Mark::Italic}]
    marks(DocUtil::Markdown::Inline.spans("snake_case_name")).should eq [{"snake_case_name", DocUtil::Mark::None}]
    marks(DocUtil::Markdown::Inline.spans("***both***")).should eq [{"both", DocUtil::Mark::Bold | DocUtil::Mark::Italic}]
  end

  it "reads escapes, entities, autolinks and breaks" do
    DocUtil::Markdown::Inline.spans("\\*x\\* &amp; &#65; &bogus;").join(&.text).should eq "*x* & A &bogus;"
    marks(DocUtil::Markdown::Inline.spans("<https://a.b>")).should eq [{"https://a.b", DocUtil::Mark::Link}]
    DocUtil::Markdown::Inline.spans("one  \ntwo\nthree").join(&.text).should eq "one\ntwo three"
  end

  it "keeps the destinations of links, images and autolinks as targets" do
    spans = DocUtil::Markdown::Inline.spans(%([a *b*](<u v> "t") ![i](p\\(q\\)) [c](x&amp;y) <me@x.org> <https://a.b>))
    spans.map { |s| {s.text, s.marks, s.target} }.should eq [
      {"a ", DocUtil::Mark::Link, "u v"}, {"b", DocUtil::Mark::Link | DocUtil::Mark::Italic, "u v"},
      {" ", DocUtil::Mark::None, nil}, {"i", DocUtil::Mark::Link | DocUtil::Mark::Image, "p(q)"}, {" ", DocUtil::Mark::None, nil},
      {"c", DocUtil::Mark::Link, "x&y"}, {" ", DocUtil::Mark::None, nil},
      {"me@x.org", DocUtil::Mark::Link, "mailto:me@x.org"}, {" ", DocUtil::Mark::None, nil},
      {"https://a.b", DocUtil::Mark::Link, "https://a.b"},
    ]
  end

  it "splits neighbouring links to different targets" do
    DocUtil::Markdown::Inline.spans("[a](x)[b](y)").map(&.target).should eq ["x", "y"]
  end
end
