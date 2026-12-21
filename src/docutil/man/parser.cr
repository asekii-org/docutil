require "./roff"

module DocUtil::Man
  # Parses man(7) and mdoc(7) pages, fed in chunks with `#feed`, into the
  # nodes a `Builder` makes, adding the top-level blocks to a root node.
  # A page whose first macro is `.Dd` is read as mdoc(7), any other as
  # man(7). Fed in one piece or in many, the same text gives the same
  # blocks.
  #
  # ```
  # parser = DocUtil::Man::Parser.new(builder, root, dir: "/usr/share/man")
  # parser.feed(File.read("/usr/share/man/man1/ls.1"))
  # ```
  #
  # Nodes made for the text after the last line break are replaced when
  # more text arrives: the builder's `Builder#remove` and
  # `Builder#destroy` take them back.
  class Parser(N) < Stream(N)
    # The lines since the last top-level block that is certainly complete
    # (the tail) are read anew at each sync: the roff layer (`Roff`) turns
    # them into tokens, and the page layer reads blocks from the tokens.
    # The blocks before the last one are committed, with the roff state and
    # page state after them, unless they end in a file read by `.so`.
    # Nothing is committed while the partial last line is parsed.

    # Requests that end a paragraph.
    private MAN_BREAKS = Set{"PP", "P", "LP", "HP", "sp", "Sp", "YS"}

    # Font macros and the fonts they alternate.
    private FONT_MACROS = {
      "B" => {"B"}, "I" => {"I"}, "SB" => {"B"}, "SM" => {"R"},
      "BI" => {"B", "I"}, "BR" => {"B", "R"}, "IB" => {"I", "B"},
      "IR" => {"I", "R"}, "RB" => {"R", "B"}, "RI" => {"R", "I"},
    }

    # Macros that end the body of a `.TP` or `.IP` entry, and of `.RS`.
    private ITEM_STOPS  = Set{"TP", "TQ", "IP", "PP", "P", "LP", "HP", "SH", "SS", "Sh", "RE"}
    private QUOTE_STOPS = Set{"RE", "SH", "SS", "Sh"}

    # Macros that end a no-fill block, and those it ignores.
    private CODE_ENDS = Set{"fi", "EE", "Ve"}
    private CODE_SKIP = Set{"br", "ft", "RS", "RE", "PD", "IX"}

    # `.IP` tags that make a bullet list.
    private BULLETS = Set{"•", "*", "-", "o", "·", "+", "−"}

    private NUMBER = /\A\(?(\d+)([.)])\z/

    # The `.TH` arguments, in order, as the names of their meta entries.
    private TH_KEYS = {"title", "section", "date", "source", "manual"}

    private NONE = Set(String).new

    # What carries from one top-level block to the next, besides the roff
    # state: the dialect (nil until the first macro), the first `.Nm`
    # name, and mdoc's spacing mode and `.Bf` font.
    private class State
      property mdoc : Bool? = nil
      property name = ""
      property? spacing = true
      property font = Mark::None

      def copy : State
        s = State.new
        s.mdoc = @mdoc
        s.name = @name
        s.spacing = @spacing
        s.font = @font
        s
      end
    end

    # A top-level block: its node, the line after it, whether parsing may
    # resume there, and the roff and page state after it.
    private record Element(T), node : T, last : Int32, point : Bool, roff : RoffState, state : State

    # The text of a paragraph as it grows: spans, then roff text not yet
    # read into spans.
    private class Para
      @spans = [] of Span
      @pieces = [] of String
      @glue = false

      def empty? : Bool
        @spans.empty? && @pieces.empty?
      end

      # Adds roff text *raw*, after a space unless *glue* or the text
      # before ends in `\c`.
      def raw(raw : String, glue = false) : Nil
        gap(glue)
        @pieces << raw
      end

      # Adds *spans*, after a space unless *glue*.
      def spans(spans : Array(Span), glue = false) : Nil
        gap(glue)
        flush
        @spans.concat(spans)
      end

      # Breaks the line.
      def break : Nil
        return if empty?
        @pieces << "\n"
        @glue = true
      end

      # Returns the spans of the paragraph.
      def spans : Array(Span)
        flush
        @spans
      end

      private def gap(glue : Bool) : Nil
        if glue || @glue || empty?
          @glue = false
          return
        end
        if (last = @pieces.last?) && (t = last.rstrip).ends_with?("\\c") && !t.ends_with?("\\\\c")
          @pieces[-1] = t[0...-2]
          return
        end
        @pieces << " "
      end

      private def flush : Nil
        return if @pieces.empty?
        @spans.concat(Inline.spans(@pieces.join))
        @pieces.clear
      end
    end

    # The kinds of `.TP` and `.IP` entries.
    private enum Kind
      Terms
      Bullets
      Numbers
      Indent
    end

    @lines = [] of String
    @roff = RoffState.new
    @state = State.new
    @cur = State.new
    @toks = [] of Token
    @t = 0
    @shown = [] of N

    # Parses into *root*, a node of *builder*; files read with `.so` are
    # relative to the directory *dir* returns when one is read (nil: the
    # current directory).
    def initialize(builder @man : Builder(N), @root : N, &@dir : -> String?)
      super(@man)
    end

    # Parses into *root*, a node of *builder*; files read with `.so` are
    # relative to *dir* (nil: the current directory).
    def initialize(builder : Builder(N), root : N, dir : String? = nil)
      initialize(builder, root) { dir }
    end

    # Returns the directory files read with `.so` are relative to; nil:
    # the current directory.
    def dir : String?
      @dir.call
    end

    # Returns the builder making the nodes.
    def builder : Builder(N)
      @man
    end

    # Returns the only node of *nodes*, else a column of them, *gap* blank
    # rows apart.
    protected def group(nodes : Array(N), gap : Int32 = 1) : N
      return nodes.first if nodes.size == 1
      return @man.text([] of Span) if nodes.empty?
      @man.column(nodes, gap)
    end

    # Returns *raw*, roff text, as text.
    protected def text(raw : String) : N
      @man.text(tidy(Inline.spans(raw)))
    end

    # Returns the file *uri* names, relative to `#dir`.
    protected def path(uri : String) : String
      File.expand_path(uri, dir || Dir.current)
    end

    protected def line(text : String) : Nil
      @lines << text
      log do
        @lines.pop
        nil
      end
    end

    protected def save : Nil
    end

    protected def restore : Nil
    end

    protected def sync : Nil
      @cur = @state.copy
      @toks = Roff.new(@roff, ->(name : String) { read(name) }).run(@lines)
      @t = 0
      elements = [] of Element(N)
      while node = block(NONE)
        tok = @toks[@t - 1]
        elements << Element(N).new(node, tok.last, tok.point?, tok.state, @cur.copy)
      end
      keep = 0
      unless live?
        (elements.size - 1).downto(1) do |k|
          next unless elements[k - 1].point
          keep = k
          break
        end
      end
      @shown.each do |n|
        @man.remove(@root, n)
        @man.destroy(n)
      end
      @shown.clear
      elements.each_with_index do |e, n|
        @man.add(@root, e.node)
        @shown << e.node if n >= keep
      end
      return if keep == 0
      done = elements[keep - 1]
      @lines = @lines[done.last..]
      @roff = done.roff
      @state = done.state
    end

    private def read(name : String) : Array(String)?
      File.read_lines(path(name)).map(&.rchop('\r'))
    rescue
      nil
    end

    private def peek : Token?
      tok = @toks[@t]?
      if tok && @cur.mdoc.nil? && (name = tok.name)
        @cur.mdoc = name == "Dd"
      end
      tok
    end

    private def take : Token
      tok = @toks[@t]
      @t += 1
      tok
    end

    # Returns the next block, read up to a macro in *stops*, or nil when
    # there is none.
    private def block(stops : Set(String)) : N?
      peek
      @cur.mdoc ? mdoc_block(stops) : man_block(stops)
    end

    # Returns the text of *para*, nil when it shows nothing.
    private def node(para : Para) : N?
      spans = tidy(para.spans)
      spans.empty? ? nil : @man.text(spans)
    end

    # Returns *spans* with neighbours of the same marks joined, without
    # empty spans and without the spaces at either end.
    private def tidy(spans : Array(Span)) : Array(Span)
      out = [] of Span
      spans.each do |s|
        next if s.text.empty?
        if (last = out.last?) && last.marks == s.marks && last.target == s.target
          out[-1] = Span.new(last.text + s.text, s.marks, s.target)
        else
          out << s
        end
      end
      while f = out.first?
        t = f.text.lstrip(" \n\t")
        break if t == f.text
        t.empty? ? out.shift : (out[0] = Span.new(t, f.marks, f.target))
      end
      while l = out.last?
        t = l.text.rstrip(" \n\t")
        break if t == l.text
        t.empty? ? out.pop : (out[-1] = Span.new(t, l.marks, l.target))
      end
      out
    end

    # Returns *raw*, roff text, as plain text.
    private def plain(raw : String) : String
      Inline.spans(raw).join(&.text)
    end

    # Returns *raw*, roff text, as spans with *mark* added.
    private def marked(raw : String, mark : Mark) : Array(Span)
      Inline.spans(raw).map { |s| Span.new(s.text, s.marks | mark, s.target) }
    end

    # Adds the text line *tok* to *para*; returns false when it is blank.
    private def text_line(tok : Token, para : Para) : Bool
      return false if tok.text.blank?
      para.break if tok.text.starts_with?(' ') || tok.text.starts_with?('\t')
      para.raw(tok.text.lstrip)
      true
    end

    # Returns code made of *lines*: without blank lines at either end and
    # without their common indentation.
    private def code(lines : Array(String)) : N?
      while lines.first?.try(&.blank?)
        lines.shift
      end
      while lines.last?.try(&.blank?)
        lines.pop
      end
      return nil if lines.empty?
      n = lines.reject(&.blank?).min_of { |l| l.size - l.lstrip(' ').size }
      @man.code(lines.join('\n') { |l| l.blank? ? "" : l[n..].rstrip }, "")
    end

    private def man_blocks(stops : Set(String)) : Array(N)
      nodes = [] of N
      while n = man_block(stops)
        nodes << n
      end
      nodes
    end

    private def man_block(stops : Set(String)) : N?
      para = Para.new
      while tok = peek
        unless name = tok.name
          take
          next if text_line(tok, para)
          if n = node(para)
            return n
          end
          para = Para.new
          next
        end
        break if stops.includes?(name)
        if MAN_BREAKS.includes?(name)
          take
          if n = node(para)
            return n
          end
          para = Para.new
          next
        end
        if name == "SY"
          if n = node(para)
            return n
          end
          take
          para = Para.new
          para.spans(marked(tok.words.first?.try(&.text) || "", Mark::Bold))
          next
        end
        next if man_inline(name, para)
        if n = node(para)
          return n
        end
        para = Para.new
        take
        if n = man_macro(name, tok)
          return n
        end
      end
      node(para)
    end

    # Reads the inline macro *name* into *para*; returns false when it is
    # no inline macro.
    private def man_inline(name : String, para : Para) : Bool
      if FONT_MACROS.has_key?(name)
        tok = take
        (raw = font(tok)) && para.raw(raw)
        return true
      end
      case name
      when "br"
        take
        para.break
      when "ft"
        tok = take
        f = tok.words.first?.try(&.text) || "P"
        para.raw(f.size == 1 ? "\\f#{f}" : "\\f[#{f}]", glue: true)
      when "UR", "MT"
        tok = take
        link(tok.words.first?.try(&.text) || "", para)
      when "MR"
        tok = take
        a = tok.args
        return true unless topic = a[0]?
        para.spans([Span.new("#{plain(topic)}(#{plain(a[1]? || "")})", Mark::Link)])
        para.spans(Inline.spans(a[2]), glue: true) if a[2]?
      when "OP"
        tok = take
        a = tok.args
        spans = [Span.new("[")] + marked(a[0]? || "", Mark::Bold)
        spans.concat([Span.new(" ")] + marked(a[1], Mark::Italic)) if a[1]?
        para.spans(spans << Span.new("]"))
      when "UE", "ME", "IX"
        take
      else
        return false
      end
      true
    end

    # Returns the roff text of the font macro *tok*: its arguments, or the
    # next line when it has none, in its fonts.
    private def font(tok : Token) : String?
      fonts = FONT_MACROS[tok.name]
      args = tok.args
      if args.empty? && (n = peek) && n.name.nil? && !n.text.blank?
        take
        args = fonts.size == 1 ? [n.text.strip] : Roff.words(n.text).map(&.text)
      end
      return nil if args.empty?
      return "\\f#{fonts[0]}#{args.join(' ')}\\fR" if fonts.size == 1
      String.build do |io|
        args.each_with_index { |a, k| io << "\\f" << fonts[k % 2] << a }
        io << "\\fR"
      end
    end

    # Reads the text of a `.UR` or `.MT` link to *url*, up to `.UE` or
    # `.ME`, into *para*.
    private def link(url : String, para : Para) : Nil
      text = Para.new
      trail = nil
      while n = peek
        if n.name.nil?
          take
          text_line(n, text)
        elsif n.name.in?("UE", "ME")
          take
          trail = n.args.join(' ')
          break
        elsif FONT_MACROS.has_key?(n.name)
          take
          (raw = font(n)) && text.raw(raw)
        else
          break
        end
      end
      spans = tidy(text.spans)
      spans = [Span.new(plain(url))] if spans.empty?
      para.spans(spans.map { |s| Span.new(s.text, s.marks | Mark::Link) })
      para.spans(Inline.spans(trail), glue: true) if trail && !trail.empty?
    end

    # Returns the block of the man(7) macro *name*, *tok*, taken.
    private def man_macro(name : String, tok : Token) : N?
      case name
      when "TH"
        entries = TH_KEYS.zip?(tok.args).compact_map { |(k, v)| v && !(t = plain(v).strip).empty? ? {k, t} : nil }
        @man.meta(entries)
      when "SH", "SS", "Sh"
        raw = tok.args.join(' ')
        if raw.empty? && (n = peek)
          if n.name.nil? && !n.text.blank?
            take
            raw = n.text
          elsif FONT_MACROS.has_key?(n.name)
            take
            raw = font(n) || ""
          end
        end
        @man.heading(name == "SH" ? 1 : 2, tidy(Inline.spans(raw)))
      when "TP", "TQ", "IP" then entries(tok)
      when "RS"
        children = man_blocks(QUOTE_STOPS)
        take if peek.try(&.name) == "RE"
        children.empty? ? nil : @man.quote(children, nil)
      when "nf", "EX", "Vb" then no_fill
      when "TS"             then tbl
      when "RE", "fi", "EE", "Ve", "TE", "Sp"
      else
        @man.macro(Macro.new(name, tok.args))
      end
    end

    # Returns the kind of the `.TP` or `.IP` entry *tok*.
    private def kind(tok : Token) : Kind
      return Kind::Terms unless tok.name == "IP"
      tag = plain(tok.words.first?.try(&.text) || "").strip
      return Kind::Indent if tag.empty?
      return Kind::Bullets if BULLETS.includes?(tag)
      NUMBER.matches?(tag) ? Kind::Numbers : Kind::Terms
    end

    # Returns the block of the `.TP`/`.TQ`/`.IP` entries from *first*,
    # taken: a definition list, a list or an indented block.
    private def entries(first : Token) : N?
      kind = kind(first)
      items = [] of {Array(String), Array(N)}
      tok = first
      loop do
        items << {tags(tok), body(kind)}
        n = peek
        break unless n && n.name.in?("TP", "TQ", "IP") && kind(n) == kind
        tok = take
      end
      case kind
      in .indent?
        children = items.flat_map(&.[1])
        children.empty? ? nil : @man.quote(children, nil)
      in .terms?
        @man.definitions(items.map do |(tags, body)|
          terms = tags.map { |t| text(t) }
          {terms.size == 1 ? terms.first : group(terms, 0), body}
        end)
      in .bullets?, .numbers?
        tight = items.all? { |(_, body)| body.size <= 1 }
        m = NUMBER.match(plain(first.args[0]? || "").strip)
        start = m.try(&.[1].to_i?) || 1
        delimiter = m && m[2] == ")" ? Delimiter::Paren : Delimiter::Period
        @man.list(items.map { |(_, body)| group(body) }, tight, kind.numbers?, start, Enumerator::Arabic, delimiter)
      end
    end

    # Returns the tags of the entry *tok*: its argument, or the lines
    # after `.TP` and each `.TQ` following.
    private def tags(tok : Token) : Array(String)
      return tok.args.first(1) if tok.name == "IP"
      tags = [] of String
      loop do
        if (n = peek) && n.name.nil? && !n.text.blank?
          take
          tags << n.text
        elsif n && FONT_MACROS.has_key?(n.name)
          take
          (raw = font(n)) && tags << raw
        end
        break unless peek.try(&.name) == "TQ"
        take
      end
      tags
    end

    # Returns the blocks of an entry's body; untagged `.IP` paragraphs
    # continue it.
    private def body(kind : Kind) : Array(N)
      blocks = man_blocks(ITEM_STOPS)
      while !kind.indent? && (n = peek) && n.name == "IP" && kind(n).indent?
        take
        blocks.concat(man_blocks(ITEM_STOPS))
      end
      blocks
    end

    # Returns the code of a no-fill block (`.nf`, `.EX`, `.Vb`), taken.
    private def no_fill : N?
      lines = [] of String
      while n = peek
        unless name = n.name
          take
          lines << plain(n.text)
          next
        end
        if CODE_ENDS.includes?(name)
          take
          break
        end
        break unless name.in?(CODE_SKIP) || FONT_MACROS.has_key?(name) || name.in?("sp", "Sp")
        take
        if FONT_MACROS.has_key?(name)
          lines << plain(font(n) || "")
        elsif name.in?("sp", "Sp")
          lines << ""
        end
      end
      code(lines)
    end
  end
end

require "./mdoc"
require "./tbl"
