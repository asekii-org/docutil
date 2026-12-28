module DocUtil::Markdown
  # Parses Markdown into nodes of a `Builder` as the text streams in:
  # CommonMark blocks, with GFM tables and strikethrough, and YAML front
  # matter (`Builder#front_matter`).
  #
  # Streamed and whole input give the same nodes. Text after the last line
  # break shows at once, and the nodes made for it are taken back
  # (`Builder#remove`, `Builder#destroy`) when more text arrives.
  #
  # ```
  # parser = DocUtil::Markdown::Parser.new(builder, root)
  # parser.feed("# Title\n\nSome *text*")
  # ```
  class Parser(N) < Stream(N)
    # Follows the strategy of CommonMark's appendix A: the blocks still
    # open are live nodes, a line goes into the deepest open block it
    # continues, and a closed block is never touched again. A paragraph
    # is set again as lines join it; a paragraph followed by an underline
    # becomes a heading, by a delimiter row a GFM table.
    #
    # Only its closing line tells front matter from a document that starts
    # with a rule, so its lines are read as Markdown until then, and what
    # they made is taken back.

    # A line of a YAML mapping's top level that starts with a key.
    private FRONT_KEY = /\A[^\s\-#:,?\[\]{}&*!|>%@`].*?:(?:\s|\z)/
    # Any other line front matter can hold: blank, indented, a comment, a
    # list item, the end of a list or mapping in brackets.
    private FRONT_REST = /\A(?:\s|\z|#|[\]}]|-(?:\s|\z))/

    private enum Kind
      Document
      Quote
      List
      Item
      Paragraph
      Fence
      Indented
      Table
    end

    # An open block: its widget and what a line needs to continue it.
    private class Block(N)
      getter kind : Kind
      getter node : N
      # The indent of an item's content or of a fence.
      property indent = 0
      # The character of a fence, or of a list's bullet or delimiter.
      property marker = '\0'
      property fence_size = 0
      property? ordered = false
      # True when a blank line ended an item (on a list: its last item).
      property? gap = false
      # True while an item or code block holds nothing.
      property? empty = true
      # Blank lines an indented code block holds back.
      property blanks = 0
      # The paragraph a paragraph block shows.
      property para : Paragraph(N)? = nil
      # True while a list is tight; the items it holds.
      property? tight = true
      getter items = [] of N

      def initialize(@kind : Kind, @node : N)
      end
    end

    @stack : Array(Block(N))
    @saved = [] of Block(N)
    @touched = [] of Paragraph(N)
    @s = ""
    @pos = 0
    @col = 0
    @tab = false
    @closed = true
    @blank = false
    @regions = [] of Region
    @kept = 0             # regions before the partial line
    @last : Region? = nil # the last of them, which that line can change

    @fronted = true            # the lines so far can start front matter
    @front = [] of String      # those lines
    @made = [] of Proc(Nil)    # takes out the nodes they made
    @front_kept = {true, 0, 0} # the three before the partial line
    @closed_front = false      # the partial line closed front matter

    # Adds the blocks to *root* with *builder*.
    def initialize(builder @md : Builder(N), root : N)
      super(@md)
      @stack = [Block(N).new(Kind::Document, root)]
    end

    # Returns the source lines of the top-level blocks read so far, in order.
    # The last block can still change with the next `#feed`.
    def regions : Array(Region)
      @regions.dup
    end

    protected def save : Nil
      @saved = @stack.map(&.dup)
      @kept = @regions.size
      @last = @regions.last?
      @front_kept = {@fronted, @front.size, @made.size}
    end

    protected def restore : Nil
      @stack = @saved
      @fronted, lines, made = @front_kept
      @front.truncate(0, lines)
      @made.truncate(0, made)
      return reopen_front if @closed_front
      @regions.truncate(0, @kept)
      if last = @last
        @regions[-1] = last
      end
    end

    protected def sync : Nil
      @touched.each &.render
      @touched.clear
    end

    # `@made` holds no other change: the nodes are dropped, and undoing each
    # text would keep a copy of it per line.
    protected def add(parent : N, child : N) : Nil
      super
      @made << -> { drop(parent, child) } if @fronted
    end

    protected def swap(parent : N, old : N, new : N) : Nil
      super
      return unless @fronted
      @made << -> do
        drop(parent, new)
        @nodes.add(parent, old)
      end
    end

    protected def line(text : String) : Nil
      return if @fronted && front(text)
      @s = text
      @pos = @col = 0
      @tab = false
      @blank = false
      place
      @regions[-1] = @regions[-1].copy_with(last: @row) unless @regions.empty? || text.blank?
      @stack.each { |b| b.gap = false if b.kind.item? } unless @blank
    end

    # Reads *text* as the next line of front matter; returns true when it
    # closes it.
    private def front(text : String) : Bool
      if front_end?(text)
        close_front
        return true
      end
      if front_line?(text)
        @front << text
      else
        @fronted = false
        forget_front
      end
      false
    end

    private def front_end?(text : String) : Bool
      return false if @front.empty? || !text.rstrip.in?("---", "...")
      @front.size == 1 || @front.any?(&.matches?(FRONT_KEY))
    end

    private def front_line?(text : String) : Bool
      return text.rstrip == "---" if @front.empty?
      return false if @front.size == 1 && text.blank?
      text.matches?(FRONT_REST) || text.matches?(FRONT_KEY)
    end

    # Puts front matter in place of the blocks its lines made.
    private def close_front : Nil
      @fronted = false
      @closed_front = live?
      take_back_front
      @regions << Region.new(:front_matter, 0, @row)
      if node = @md.front_matter(@front[1..].join('\n'))
        @md.locate(node, 0)
        add(@stack[0].node, node)
      end
      forget_front
    end

    # Makes the blocks of the lines again that the partial line took back.
    private def reopen_front : Nil
      @closed_front = false
      @stack.truncate(0, 1)
      @regions.clear
      @made.clear
      lines = @front
      @front = [] of String
      row = @row
      lines.each_with_index do |text, i|
        @row = i
        line(text)
      end
      @row = row
    end

    private def take_back_front : Nil
      @made.reverse_each &.call
      @stack.truncate(0, 1)
      @regions.clear
      @touched.clear
    end

    # Drops the lines and what undoes them, unless `#restore` needs them.
    private def forget_front : Nil
      return if live?
      @front.clear
      @made.clear
    end

    # Puts the line in the deepest open block it continues, or in new
    # blocks it starts.
    private def place : Nil
      last = 0
      (1...@stack.size).each do |i|
        case continues?(@stack[i])
        when nil
          close(i)
          return
        when false then break
        end
        last = i
      end
      @closed = last == @stack.size - 1
      c = last
      loop do
        k = @stack[c].kind
        break if k.fence? || k.indented?
        np, ind = nonspace
        if ind >= 4
          break if k.paragraph? || k.table? || np >= @s.bytesize
          advance(4)
          c = open(c, @md.code(nil), Kind::Indented)
          break
        end
        ch = char(np)
        if ch == '>'
          skip(np, ind)
          step(1)
          advance(1) if char(@pos).in?(' ', '\t')
          c = open(c, @md.quote, Kind::Quote)
          next
        end
        if ch == '#' && (level = atx?(np))
          heading = @md.heading(level, Inline.spans(atx_text(np + level)))
          open(c, heading, region: :heading)
          return
        end
        if ch.in?('`', '~') && fence(c, np, ind)
          return
        end
        if k.paragraph? && (level = setext?(np))
          para = @stack[c].para.not_nil!
          heading = @md.heading(level, Inline.spans(para.raw))
          @md.locate(heading, @regions[-1].first) if c == 1
          swap(@stack[c - 1].node, para.node, heading)
          turn(:heading) if c == 1
          close(c)
          return
        end
        if k.paragraph? && table(c, np)
          return
        end
        if thematic?(np)
          open(c, @md.rule, region: :rule)
          return
        end
        if item = item(c, np, ind)
          c = item
          next
        end
        break
      end
      @blank = blank?(@pos)
      tip = @stack.last
      if !@closed && !@blank && tip.kind.paragraph?
        append(tip, rest.lstrip)
        return
      end
      close(c + 1)
      b = @stack[c]
      case b.kind
      when .fence?
        code(b, rest)
      when .indented?
        if @blank
          b.blanks += 1 unless b.empty?
        else
          code(b, "\n" * b.blanks + rest)
          b.blanks = 0
        end
      when .paragraph?
        append(b, rest.lstrip)
      when .table?
        row(b, cells(rest))
      else
        if @blank
          (1..c).each { |i| @stack[i].gap = true if @stack[i].kind.item? }
        else
          para = Paragraph(N).new(@md)
          c = open(c, para.node, Kind::Paragraph)
          @stack[c].para = para
          append(@stack[c], rest.lstrip)
        end
      end
    end

    # Returns true when the line continues *b*, consuming its prefix; nil
    # when it closes *b* and is used up.
    private def continues?(b : Block(N)) : Bool?
      np, ind = nonspace
      blank = np >= @s.bytesize
      case b.kind
      when .quote?
        return false unless ind < 4 && char(np) == '>'
        skip(np, ind)
        step(1)
        advance(1) if char(@pos).in?(' ', '\t')
      when .item?
        if blank
          return false if b.empty?
          skip(np, ind)
        elsif ind >= b.indent
          advance(b.indent)
        else
          return false
        end
      when .fence?
        if ind < 4 && char(np) == b.marker
          n = run(np, b.marker)
          return nil if n >= b.fence_size && blank?(np + n)
        end
        advance(Math.min(ind, b.indent))
      when .indented?
        if ind >= 4
          advance(4)
        elsif blank
          skip(np, ind)
        else
          return false
        end
      when .paragraph?, .table?
        return !blank
      end
      true
    end

    # Adds *node* to the open block at *c*, after closing the blocks that
    # cannot hold it; opens it as a block of *kind* when given. Returns
    # the index of the block that holds what follows.
    private def open(c : Int32, node : N, kind : Kind? = nil, region : RegionKind = region_kind(kind)) : Int32
      close(c + 1)
      while (k = @stack[c].kind).paragraph? || k.table? || (k.list? && kind != Kind::Item)
        close(c)
        c -= 1
      end
      parent = @stack[c]
      if parent.kind.item?
        loosen(@stack[c - 1]) if !parent.empty? && parent.gap?
        parent.empty = false
      end
      if c == 0
        @md.locate(node, @row)
        @regions << Region.new(region, @row, @row)
      end
      add(parent.node, node)
      return c unless kind
      @stack << Block(N).new(kind, node)
      @stack.size - 1
    end

    # Returns what a top-level block opened as *kind* holds.
    private def region_kind(kind : Kind?) : RegionKind
      case kind
      when Kind::Quote                 then RegionKind::Quote
      when Kind::List                  then RegionKind::List
      when Kind::Paragraph             then RegionKind::Paragraph
      when Kind::Fence, Kind::Indented then RegionKind::Literal
      when Kind::Table                 then RegionKind::Table
      else                                  RegionKind::Other
      end
    end

    # Makes the last region, a paragraph, one of *kind*.
    private def turn(kind : RegionKind) : Nil
      @regions[-1] = @regions[-1].copy_with(kind: kind)
    end

    # Moves the header row of the table just opened, the line before this
    # one, from the region of the paragraph to that of the table.
    private def split_header : Nil
      @regions[-2] = @regions[-2].copy_with(last: @row - 2)
      @regions[-1] = @regions[-1].copy_with(first: @row - 1)
    end

    # Closes the open blocks from index *i* on.
    private def close(i : Int32) : Nil
      while @stack.size > i
        b = @stack.pop
        @stack.last.gap = b.gap? if b.kind.item?
      end
      @closed = true
    end

    # Opens a fenced code block at *np*; returns false when there is none.
    private def fence(c : Int32, np : Int32, ind : Int32) : Bool
      ch = char(np)
      n = run(np, ch)
      return false if n < 3
      info = @s.byte_slice(np + n).strip
      return false if ch == '`' && info.includes?('`')
      language = info.split(' ', 2).first?.presence
      c = open(c, @md.code(language), Kind::Fence)
      b = @stack[c]
      b.marker = ch
      b.fence_size = n
      b.indent = ind
      true
    end

    # Turns the paragraph at *c* into a table when the line is a
    # delimiter row as wide as its last line; returns false when not.
    private def table(c : Int32, np : Int32) : Bool
      return false unless char(np).in?('|', ':', '-') && @s.byte_index('|'.ord.to_u8, np)
      delims = cells(@s.byte_slice(np))
      return false unless delims.all? &.matches?(/\A:?-+:?\z/)
      para = @stack[c].para.not_nil!
      head, nl, last = para.raw.rpartition('\n')
      header = cells(last)
      return false unless header.size == delims.size
      aligns = delims.map do |d|
        if d.ends_with?(':')
          d.starts_with?(':') ? Align::Center : Align::End
        else
          Align::Start
        end
      end
      table = @md.table(aligns)
      if nl.empty?
        @md.locate(table, @regions[-1].first) if c == 1
        swap(@stack[c - 1].node, para.node, table)
        turn(:table) if c == 1
        close(c)
        @stack << Block(N).new(Kind::Table, table)
      else
        set(para, head)
        open(c - 1, table, Kind::Table)
        if c == 1
          split_header
          @md.locate(table, @row - 1)
        end
      end
      row(@stack.last, header)
      true
    end

    # Opens a list item at *np*, and a list when the open one differs;
    # returns the index of the item, or nil when the line starts none.
    private def item(c : Int32, np : Int32, ind : Int32) : Int32?
      ch = char(np)
      start = 0
      if ch.in?('-', '+', '*')
        width = 1
      elsif ch.ascii_number?
        j = np
        while j < np + 9 && char(j).ascii_number?
          j += 1
        end
        return nil unless char(j).in?('.', ')')
        start = @s.byte_slice(np, j - np).to_i
        width = j - np + 1
        ch = char(j)
      else
        return nil
      end
      after = np + width
      return nil unless after >= @s.bytesize || char(after).in?(' ', '\t')
      ordered = width > 1 || ch.in?('.', ')')
      sp_np, sp = nonspace(after, @col + ind + width)
      empty = sp_np >= @s.bytesize
      if @stack[c].kind.paragraph?
        return nil if empty || (ordered && start != 1)
      end
      skip(np, ind)
      step(width)
      if empty || sp >= 5
        advance(1)
        content = ind + width + 1
      else
        advance(sp)
        content = ind + width + sp
      end
      close(c + 1)
      b = @stack[c]
      if b.kind.list? && b.marker == ch && b.ordered? == ordered
        loosen(b) if b.gap?
      else
        c = open(c, @md.list(ordered, start), Kind::List)
        b = @stack[c]
        b.marker = ch
        b.ordered = ordered
      end
      node = @md.item(b.tight?)
      c = open(c, node, Kind::Item)
      b.items << node
      log { b.items.pop; nil }
      @stack[c].indent = content
      c
    end

    # Makes the list of block *b* loose: blank rows between items, and
    # between the blocks of an item.
    private def loosen(b : Block(N)) : Nil
      return unless b.tight?
      b.tight = false
      @md.tight(b.node, b.items, false)
      log do
        b.tight = true
        @md.tight(b.node, b.items, true)
      end
    end

    private def append(b : Block(N), text : String) : Nil
      para = b.para.not_nil!
      set(para, para.raw.empty? ? text : "#{para.raw}\n#{text}")
    end

    private def set(para : Paragraph, raw : String) : Nil
      old = para.raw
      para.raw = raw
      @touched << para
      log do
        para.raw = old
        @touched << para
        nil
      end
    end

    private def code(b : Block(N), text : String) : Nil
      block = b.node
      size = @md.bytesize(block)
      @md.append(block, b.empty? ? text : "\n#{text}")
      b.empty = false
      log { @md.truncate(block, size) }
    end

    private def row(b : Block(N), cells : Array(String)) : Nil
      table = b.node
      size = @md.rows(table)
      @md.add_row(table, cells.map { |t| Inline.spans(t) })
      log { @md.truncate_rows(table, size) }
    end

    # Returns the level of an ATX heading at *np*, or nil.
    private def atx?(np : Int32) : Int32?
      n = run(np, '#')
      n if n <= 6 && (np + n >= @s.bytesize || char(np + n).in?(' ', '\t'))
    end

    private def atx_text(from : Int32) : String
      @s.byte_slice(from).strip.sub(/(?:\A|[ \t]+)#+\z/, "")
    end

    # Returns the level of a setext underline at *np*, or nil.
    private def setext?(np : Int32) : Int32?
      ch = char(np)
      return nil unless ch.in?('=', '-')
      ch == '=' ? 1 : 2 if blank?(np + run(np, ch))
    end

    private def thematic?(np : Int32) : Bool
      ch = char(np)
      return false unless ch.in?('*', '-', '_')
      n = 0
      (np...@s.bytesize).each do |i|
        case char(i)
        when ch        then n += 1
        when ' ', '\t' then next
        else                return false
        end
      end
      n >= 3
    end

    # Returns the cells of a table row, split at unescaped pipes.
    private def cells(text : String) : Array(String)
      text = text.strip
      text = text[1..] if text.starts_with?('|')
      text = text[..-2] if text.ends_with?('|') && !text.ends_with?("\\|")
      cells = [] of String
      io = String::Builder.new
      escaped = false
      text.each_char do |ch|
        if ch == '|' && !escaped
          cells << io.to_s.strip
          io = String::Builder.new
        elsif ch == '|'
          io.back(1)
          io << ch
        else
          io << ch
        end
        escaped = ch == '\\' && !escaped
      end
      cells << io.to_s.strip
    end

    # Returns the byte and the indent in columns of the first character
    # that is not a space or tab from *from*, at column *col*.
    private def nonspace(from : Int32 = @pos, col : Int32 = @col) : {Int32, Int32}
      i = from
      c = col
      while i < @s.bytesize
        case @s.byte_at(i)
        when 0x20_u8 then c += 1
        when 0x09_u8 then c += 4 - c % 4
        else              break
        end
        i += 1
      end
      {i, c - col}
    end

    private def skip(np : Int32, ind : Int32) : Nil
      @pos = np
      @col += ind
      @tab = false
    end

    # Moves past *n* bytes of other than spaces or tabs.
    private def step(n : Int32) : Nil
      @pos += n
      @col += n
      @tab = false
    end

    # Moves past *cols* columns of spaces and tabs; a tab may be left
    # partly consumed.
    private def advance(cols : Int32) : Nil
      while cols > 0 && @pos < @s.bytesize
        case @s.byte_at(@pos)
        when 0x20_u8
          @pos += 1
          @col += 1
          cols -= 1
        when 0x09_u8
          w = 4 - @col % 4
          if w <= cols
            @pos += 1
            @col += w
            cols -= w
            @tab = false
          else
            @col += cols
            cols = 0
            @tab = true
          end
        else
          break
        end
      end
    end

    # Returns the rest of the line, a partly consumed tab as spaces.
    private def rest : String
      return @s.byte_slice(@pos) unless @tab
      " " * (4 - @col % 4) + @s.byte_slice(@pos + 1)
    end

    private def blank?(from : Int32) : Bool
      nonspace(from)[0] >= @s.bytesize
    end

    private def char(i : Int32) : Char
      (b = @s.byte_at?(i)) ? b.unsafe_chr : '\0'
    end

    private def run(i : Int32, ch : Char) : Int32
      j = i
      while char(j) == ch
        j += 1
      end
      j - i
    end
  end

  # A paragraph: the text showing it, its Markdown and the Markdown the
  # text was last styled from.
  private class Paragraph(N)
    getter node : N
    property raw = ""
    @shown = ""

    def initialize(@md : Builder(N))
      @node = @md.text
    end

    def render : Nil
      return if @shown.same?(@raw)
      @shown = @raw
      @md.text(@node, Inline.spans(@raw))
    end
  end
end
