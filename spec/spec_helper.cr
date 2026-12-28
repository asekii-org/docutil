require "spec"
require "../src/docutil"

# A node of the tree the spec builders make: a kind, text and children.
class Node
  getter kind : String
  property text : String
  getter children : Array(Node)
  property spans = [] of DocUtil::Span
  property line : Int32?

  def initialize(@kind : String, @text : String = "", @children : Array(Node) = [] of Node)
  end

  def to_s(io : IO) : Nil
    io << kind
    io << '(' << text.inspect << ')' unless text.empty?
    io << '[' << children.join(", ") << ']' unless children.empty?
  end
end

class MarkdownTree < DocUtil::Markdown::Builder(Node)
  getter destroyed = 0

  def add(parent : Node, child : Node) : Nil
    parent.children << child
  end

  def remove(parent : Node, child : Node) : Nil
    parent.children.delete(child) || raise "#{child} is not in #{parent}"
  end

  def destroy(node : Node) : Nil
    @destroyed += 1
  end

  def locate(node : Node, line : Int32) : Nil
    node.line = line
  end

  def code(language : String?) : Node
    Node.new("code:#{language}")
  end

  def append(block : Node, text : String) : Nil
    block.text += text
  end

  def bytesize(block : Node) : Int32
    block.text.bytesize
  end

  def truncate(block : Node, size : Int32) : Nil
    block.text = block.text.byte_slice(0, size)
  end

  def quote : Node
    Node.new("quote")
  end

  def heading(level : Int32, spans : Array(DocUtil::Span)) : Node
    Node.new("h#{level}", spans.join(&.text)).tap(&.spans = spans)
  end

  def rule : Node
    Node.new("rule")
  end

  def text : Node
    Node.new("text")
  end

  def text(node : Node, spans : Array(DocUtil::Span)) : Nil
    node.text = spans.join(&.text)
    node.spans = spans
  end

  def list(ordered : Bool, start : Int32) : Node
    Node.new(ordered ? "ol#{start}" : "ul")
  end

  def item(tight : Bool) : Node
    Node.new("item")
  end

  def tight(list : Node, items : Array(Node), tight : Bool) : Nil
    list.text = tight ? "" : "loose"
  end

  def table(aligns : Array(DocUtil::Align)) : Node
    Node.new("table:#{aligns.join(',')}")
  end

  def add_row(table : Node, cells : Array(Array(DocUtil::Span))) : Nil
    table.children << Node.new("row", cells.join('|', &.join(&.text)))
  end

  def rows(table : Node) : Int32
    table.children.size
  end

  def truncate_rows(table : Node, rows : Int32) : Nil
    table.children.pop(table.children.size - rows)
  end
end

alias Rst = DocUtil::RestructuredText
alias Man = DocUtil::Man
alias Adoc = DocUtil::AsciiDoc

# The blocks every `DocUtil::BlockBuilder` makes, shared by the builders
# of reStructuredText, man pages and AsciiDoc.
module BlockTree
  getter destroyed = 0

  def add(parent : Node, child : Node) : Nil
    parent.children << child
  end

  def remove(parent : Node, child : Node) : Nil
    parent.children.delete(child)
  end

  def destroy(node : Node) : Nil
    @destroyed += 1
  end

  def locate(node : Node, line : Int32) : Nil
    node.line = line
  end

  def heading(level : Int32, spans : Array(DocUtil::Span)) : Node
    Node.new("h#{level}", spans.join(&.text)).tap(&.spans = spans)
  end

  def text(spans : Array(DocUtil::Span)) : Node
    Node.new("text", spans.join(&.text)).tap(&.spans = spans)
  end

  def rule : Node
    Node.new("rule")
  end

  def code(text : String, language : String) : Node
    Node.new("code:#{language}", text)
  end

  def column(children : Array(Node), gap : Int32) : Node
    Node.new("column#{gap}", "", children)
  end

  def quote(children : Array(Node), attribution : Node?) : Node
    Node.new("quote", "", attribution ? children + [attribution] : children)
  end

  def list(items : Array(Node), tight : Bool, ordered : Bool, start : Int32,
           enumerator : DocUtil::Enumerator, delimiter : DocUtil::Delimiter) : Node
    kind = ordered ? "ol:#{start}:#{enumerator}:#{delimiter}" : "ul"
    Node.new(kind, tight ? "" : "loose", items)
  end

  def definitions(entries : Array({Node, Array(Node)})) : Node
    Node.new("definitions", "", entries.map { |(term, body)| Node.new("term", term.text, body) })
  end

  def table(columns : Int32, header : Bool, rows : Array(Array(DocUtil::Cell(Node)))) : Node
    rows = rows.map do |r|
      Node.new("row", "", r.map do |c|
        align = c.align.start? ? "" : ":#{c.align}"
        Node.new("cell:#{c.colspan}x#{c.rowspan}#{align}", "", [c.node])
      end)
    end
    Node.new("table:#{columns}#{header ? ":header" : ""}", "", rows)
  end

  def meta(entries : Array({String, String})) : Node?
    Node.new("meta", entries.join(';') { |(k, v)| "#{k}=#{v}" })
  end

  def admonition(kind : String, children : Array(Node)) : Node
    Node.new("admonition:#{kind}", "", children)
  end

  def titled(spans : Array(DocUtil::Span), node : Node) : Node
    Node.new("titled", spans.join(&.text), [node])
  end
end

class RstTree < Rst::Builder(Node)
  include BlockTree

  def text(node : Node, spans : Array(DocUtil::Span)) : Nil
    node.text = spans.join(&.text)
    node.spans = spans
  end

  def fields(entries : Array({Node, Array(Node)}), kind : Rst::FieldKind) : Node
    Node.new(kind.to_s.downcase, "", entries.map { |(name, body)| Node.new("field", name.text, body) })
  end

  def directive(d : Rst::Directive(Node)) : Node?
    case d.name
    when "note"       then Node.new("note", d.arguments, d.nodes)
    when "box"        then Node.new("box", "", [d.parse(d.body)])
    when "say"        then d.text(d.arguments)
    when "where"      then Node.new("path", d.path(d.arguments))
    when "epigraph"   then d.quote
    when "list-table" then d.list_table
    when "csv-table"  then d.csv_table
    when "contents"   then nil
    when "boom"       then raise "boom"
    else                   super
    end
  end
end

class ManTree < Man::Builder(Node)
  include BlockTree

  def macro(m : Man::Macro) : Node?
    Node.new("macro:#{m.name}", m.arguments.join(' ')) if m.name == "XX"
  end
end

class AsciiDocTree < Adoc::Builder(Node)
  include BlockTree

  def block(b : Adoc::Block(Node)) : Node?
    case b.name
    when "sidebar" then Node.new("sidebar", "", b.nodes)
    when "image"   then Node.new("image", b.target)
    when "toc"     then nil
    else                super
    end
  end
end

# Returns *src* parsed as Markdown, whole.
def markdown(src : String) : Node
  root = Node.new("root")
  DocUtil::Markdown::Parser.new(MarkdownTree.new, root).feed(src)
  root
end

# Returns *src* parsed as reStructuredText, whole.
def rst(src : String, dir : String? = nil) : Node
  root = Node.new("root")
  Rst::Parser.new(RstTree.new, root, dir: dir).feed(src)
  root
end

# Returns *src* parsed as a man page, whole.
def man(src : String, dir : String? = nil) : Node
  root = Node.new("root")
  Man::Parser.new(ManTree.new, root, dir: dir).feed(src)
  root
end

# Returns *src* parsed as AsciiDoc, whole.
def adoc(src : String, dir : String? = nil) : Node
  root = Node.new("root")
  Adoc::Parser.new(AsciiDocTree.new, root, dir: dir).feed(src)
  root
end

# Returns *spans* as tuples of text and marks.
def marks(spans : Array(DocUtil::Span)) : Array({String, DocUtil::Mark})
  spans.map { |s| {s.text, s.marks} }
end
