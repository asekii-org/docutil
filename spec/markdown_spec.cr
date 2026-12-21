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

describe DocUtil::Markdown::Parser do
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
