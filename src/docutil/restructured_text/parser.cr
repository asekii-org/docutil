module DocUtil::RestructuredText
  # Parses reStructuredText, fed in chunks with `#feed`, into the nodes a
  # `Builder` makes, adding the top-level blocks to a root node. Fed in one
  # piece or in many, the same text gives the same blocks.
  #
  # ```
  # parser = DocUtil::RestructuredText::Parser.new(builder, root, dir: "docs")
  # parser.feed(File.read("docs/guide.rst"))
  # ```
  #
  # Nodes made for the text after the last line break are replaced when
  # more text arrives: the builder's `Builder#remove` and
  # `Builder#destroy` take them back.
  class Parser(N) < Stream(N)
    # The lines since the last top-level block that is certainly complete
    # (the tail) are parsed anew at each sync and their nodes replaced; the
    # blocks before the last one in the tail are committed: their nodes
    # stay, their lines are dropped, and the state after them (section
    # adornments, substitutions, footnote counters, a pending literal block)
    # carries on. Nothing is committed while the partial last line is
    # parsed, so taking it back only drops the line. Whether a line starts
    # a block of its own or the next item of the list before it (a
    # definition or option list) can depend on the line after it, so while
    # the last block is one line the block before it stays in the tail too.

    private ADORNMENT = /^([!-\/:-@\[-`{-~])\1{2,}\s*$/
    private UNDERLINE = /^([!-\/:-@\[-`{-~])\1*\s*$/
    private QUOTED    = /^[!-\/:-@\[-`{-~]/
    private SIMPLE    = /^=+(?: +=+)*\s*$/
    private GRID      = /^\+[-=+]+\+\s*$/
    private BULLET    = /^([-*+•‣⁃])(?: +|$)/
    private ENUM      = /^(\()?(\d+|#|[ivxlcdm]+|[IVXLCDM]+|[a-zA-Z])([.)])(?: +|$)/
    private FIELD     = /^:((?:\\.|[^:\\])+):(?: +|$)/
    private OPTION    = /^((?:--?|\/)\w[\w-]*(?:[ =][\w<>\[\]{}.-]+)?(?:, (?:--?|\/)\w[\w-]*(?:[ =][\w<>\[\]{}.-]+)?)*)(?:  +(\S.*))?$/
    private NOTE_DEF  = /^\.\. +\[([^\]\s]+)\](?: +(.*))?$/
    private SUBST     = /^\.\. +\|([^|]+)\| +([\w:.-]+)::(?: +(.*))?$/
    private DIRECTIVE = /^\.\. +(\w[\w.+-]*(?::\w[\w.+-]*)*)::(?: +(.*))?$/
    private OPT_LINE  = /^:([^:]+):(?: +(.*))?$/
    private ATTRIB    = /^(?:---?|—) ?(?=\S)/
    private UNICODE   = /^(?:0x|x|\\x|U\+|u|\\u|&#x)([0-9a-fA-F]+);?$/i
    private SYMBOLS   = {'*', '†', '‡', '§', '¶', '#', '♠', '♥', '♦', '♣'}

    # What carries from one top-level block to the next.
    private class State
      property adornments = [] of String
      property subs = {} of String => String
      property auto = 0
      property symbol = 0
      property? literal = false

      def copy : State
        s = State.new
        s.adornments = @adornments.dup
        s.subs = @subs.dup
        s.auto = @auto
        s.symbol = @symbol
        s.literal = @literal
        s
      end
    end

    # A top-level block: its nodes, the indexes of its first line and of
    # the line after it, the state after it and its texts that show
    # substitutions.
    private record Element(T), nodes : Array(T), first : Int32, last : Int32, state : State,
      texts : Array({T, String})

    @lines = [] of String
    @state = State.new
    @cur = State.new
    @shown = [] of N
    @pending = [] of {N, String}
    @made = [] of {N, String}
    @subs_shown = {} of String => String
    @loose = false

    # Parses into *root*, a node of *builder*; relative paths in directives
    # start from the directory *dir* returns when a directive needs it (nil:
    # the current directory).
    def initialize(builder @rst : Builder(N), @root : N, &@dir : -> String?)
      super(@rst)
    end

    # Parses into *root*, a node of *builder*; relative paths in directives
    # start from *dir* (nil: the current directory).
    def initialize(builder : Builder(N), root : N, dir : String? = nil)
      initialize(builder, root) { dir }
    end

    # Returns the directory relative paths in directives start from; nil:
    # the current directory.
    def dir : String?
      @dir.call
    end

    # Returns the builder making the nodes.
    def builder : Builder(N)
      @rst
    end

    # Returns *lines* parsed as blocks.
    protected def nodes(lines : Array(String)) : Array(N)
      literal = @cur.literal?
      @cur.literal = false
      blocks = [] of N
      i = 0
      while i < lines.size
        if lines[i].blank?
          i += 1
        else
          i = block(lines, i, blocks)
        end
      end
      @cur.literal = literal
      blocks
    end

    # Returns the only node of *nodes*, else a column of them.
    protected def group(nodes : Array(N)) : N
      return nodes.first if nodes.size == 1
      @rst.column(nodes, 1)
    end

    # Returns *raw*, inline reStructuredText, as text.
    protected def text(raw : String) : N
      t = @rst.text(Inline.spans(raw, @cur.subs))
      @made << {t, raw} if raw.includes?('|')
      t
    end

    # Returns the file *uri* names, relative to `#dir`.
    protected def path(uri : String) : String
      File.expand_path(uri, dir || Dir.current)
    end

    # Returns *lines* as a block quote; a last paragraph that starts with
    # a dash is its attribution.
    protected def block_quote(lines : Array(String)) : N
      start = (lines.rindex(&.blank?) || -1) + 1
      attribution = nil
      if start > 0 && (m = ATTRIB.match(lines[start]))
        attribution = lines[start..].map(&.strip).join(' ')[m[0].size..].strip
        lines = lines[0...start]
      end
      children = nodes(lines)
      @rst.quote(children, attribution.try { |a| text("— #{a}") })
    end

    # Returns the table of a `list-table` directive *d*: a bullet list of
    # rows, each a bullet list of cells.
    protected def list_table(d : Directive(N)) : N
      rows = [] of Array(N)
      bullets(d.content, skip(d.content, 0)).each do |row|
        cells = bullets(row, skip(row, 0)).map { |c| group(nodes(c)) }
        rows << cells
      end
      table(rows, d.options["header-rows"]?.try(&.to_i?) || 0)
    end

    # Returns the table of a `csv-table` directive *d*.
    protected def csv_table(d : Directive(N)) : N
      sep = case delim = d.options["delim"]?.try(&.strip)
            when nil, "" then ','
            when "tab"   then '\t'
            when "space" then ' '
            else              delim.strip('\'')[0]? || ','
            end
      data = (file = d.options["file"]?) ? File.read(path(file.strip)) : d.content.join('\n')
      rows = [] of Array(String)
      if h = d.options["header"]?
        rows.concat(csv(h, sep))
      end
      head = rows.size + (d.options["header-rows"]?.try(&.to_i?) || 0)
      rows.concat(csv(data, sep))
      table(rows.map { |r| r.map { |c| text(c) } }, head)
    end

    protected def line(text : String) : Nil
      @lines << (text.includes?('\t') ? expand(text) : text)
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
      @made.clear
      elements = [] of Element(N)
      i = 0
      while i < @lines.size
        if @lines[i].blank?
          i += 1
          next
        end
        mark = @made.size
        blocks = [] of N
        first = i
        i = block(@lines, i, blocks)
        elements << Element(N).new(blocks, first, i, @cur.copy, @made[mark..])
      end
      resolve
      keep = live? ? 0 : Math.max(elements.size - 1, 0)
      keep -= 1 if keep > 0 && elements.last.first + 1 >= @lines.size
      @shown.each do |n|
        @rst.remove(@root, n)
        @rst.destroy(n)
      end
      @shown.clear
      elements.each_with_index do |e, n|
        e.nodes.each do |node|
          @rst.add(@root, node)
          @shown << node if n >= keep
        end
      end
      return if keep == 0
      done = elements[keep - 1]
      @lines = @lines[done.last..]
      @state = done.state
      elements.first(keep).each { |e| @pending.concat(e.texts) }
    end

    # Shows the substitutions defined so far in the texts that refer to
    # them, also those before the definition.
    private def resolve : Nil
      subs = @cur.subs
      return if subs.empty? && @subs_shown.empty?
      @made.each { |(t, raw)| @rst.text(t, Inline.spans(raw, subs)) }
      return if subs == @subs_shown
      @subs_shown = subs.dup
      @pending.each { |(t, raw)| @rst.text(t, Inline.spans(raw, subs)) }
    end

    # Parses the block at line *i*, not blank, into *into*; returns the
    # index of the line after it.
    private def block(ls : Array(String), i : Int32, into : Array(N)) : Int32
      line = ls[i]
      if @cur.literal?
        @cur.literal = false
        return literal(ls, i, into) if indent(line) > 0 || QUOTED.matches?(line)
      end
      if indent(line) > 0
        body, j = indented(ls, i)
        into << block_quote(body)
        return j
      end
      if c = adornment(line)
        if (t = ls[i + 1]?) && !t.blank? && (u = ls[i + 2]?) && adornment(u) == c
          heading(t.strip, "#{c}#{c}", into)
          return i + 3
        end
        if line.rstrip.size >= 4 && (i + 1 >= ls.size || ls[i + 1].blank?)
          into << @rst.rule
          return i + 1
        end
      end
      if (u = ls[i + 1]?) && (m = UNDERLINE.match(u)) && (c = m[1][0]) && !adornment(line) &&
         (u.rstrip.size >= line.strip.size || u.rstrip.size >= 4)
        heading(line.strip, c.to_s, into)
        return i + 2
      end
      return simple_table(ls, i, into) if SIMPLE.matches?(line) && (n = ls[i + 1]?) && !n.blank?
      return grid_table(ls, i, into) if GRID.matches?(line)
      return explicit(ls, i, into) if line.starts_with?("..") && (line.size == 2 || line[2] == ' ')
      if line.starts_with?("__ ")
        return indented(ls, i + 1)[1]
      end
      if m = BULLET.match(line)
        return bullet_list(ls, i, into)
      end
      if (m = ENUM.match(line)) && (m[1]?.nil? || m[3] == ")")
        return enumerated(ls, i, into, m)
      end
      return fields(ls, i, into) if FIELD.matches?(line)
      return options(ls, i, into) if option(ls, i)
      return doctest(ls, i, into) if line.starts_with?(">>>")
      return line_block(ls, i, into) if line.starts_with?('|') && (line.size == 1 || line[1] == ' ')
      return definitions(ls, i, into) if definition?(ls, i)
      paragraph(ls, i, into)
    end

    private def literal(ls : Array(String), i : Int32, into : Array(N)) : Int32
      if indent(ls[i]) > 0
        body, j = indented(ls, i)
        into << @rst.code(body.join('\n'), "")
        return j
      end
      c = ls[i][0]
      j = i
      while j < ls.size && ls[j][0]? == c
        j += 1
      end
      into << @rst.code(ls[i...j].join('\n'), "")
      j
    end

    private def heading(raw : String, key : String, into : Array(N)) : Nil
      level = @cur.adornments.index(key) || begin
        @cur.adornments << key
        @cur.adornments.size - 1
      end
      h = @rst.heading(level + 1, Inline.spans(raw, @cur.subs))
      @made << {h, raw} if raw.includes?('|')
      into << h
    end

    private def paragraph(ls : Array(String), i : Int32, into : Array(N)) : Int32
      j = i + 1
      while j < ls.size && !ls[j].blank? && indent(ls[j]) == 0
        j += 1
      end
      raw = ls[i...j].map(&.strip).join(' ')
      if raw.ends_with?("::")
        @cur.literal = true
        raw = raw == "::" ? "" : raw.ends_with?(" ::") ? raw[0...-3] : raw[0...-1]
      end
      into << text(raw) unless raw.empty?
      j
    end

    private def bullet_list(ls : Array(String), i : Int32, into : Array(N)) : Int32
      c = ls[i][0]
      list, j = items(ls, i) { |k| (m = BULLET.match(ls[k])) && ls[k][0] == c ? m[0].size : nil }
      into << list(list.map(&.[1]), false, 1, Enumerator::Arabic, Delimiter::Period)
      j
    end

    private def enumerated(ls : Array(String), i : Int32, into : Array(N), m : Regex::MatchData) : Int32
      paren = !m[1]?.nil?
      delim = m[3]
      enumerator, start = enumerator(m[2])
      list, j = items(ls, i) do |k|
        (n = ENUM.match(ls[k])) && !n[1]?.nil? == paren && n[3] == delim ? n[0].size : nil
      end
      delimiter = paren ? Delimiter::Parens : delim == ")" ? Delimiter::Paren : Delimiter::Period
      into << list(list.map(&.[1]), true, start, enumerator, delimiter)
      j
    end

    private def list(items : Array(Array(String)), ordered : Bool, start : Int32, enumerator : Enumerator,
                     delimiter : Delimiter) : N
      loose = @loose
      nodes = items.map do |lines|
        blocks = nodes(lines)
        blocks.size == 1 ? blocks.first : @rst.column(blocks, loose ? 1 : 0)
      end
      @rst.list(nodes, !loose, ordered, start, enumerator, delimiter)
    end

    # Returns the enumerator and first number of the enumerated list
    # whose first item is numbered *t*.
    private def enumerator(t : String) : {Enumerator, Int32}
      if t == "#"
        {Enumerator::Arabic, 1}
      elsif t.each_char.all?(&.ascii_number?)
        {Enumerator::Arabic, t.to_i? || 1}
      elsif t == "i"
        {Enumerator::LowerRoman, 1}
      elsif t == "I"
        {Enumerator::UpperRoman, 1}
      elsif t.size == 1
        if t[0].lowercase?
          {Enumerator::LowerAlpha, t[0] - 'a' + 1}
        else
          {Enumerator::UpperAlpha, t[0] - 'A' + 1}
        end
      else
        {t[0].lowercase? ? Enumerator::LowerRoman : Enumerator::UpperRoman, roman(t)}
      end
    end

    private def roman(t : String) : Int32
      values = {'i' => 1, 'v' => 5, 'x' => 10, 'l' => 50, 'c' => 100, 'd' => 500, 'm' => 1000}
      total = 0
      prev = 0
      t.downcase.reverse.each_char do |c|
        v = values[c]? || 0
        total += v < prev ? -v : v
        prev = v if v > prev
      end
      Math.max(total, 1)
    end

    private def fields(ls : Array(String), i : Int32, into : Array(N)) : Int32
      list, j = items(ls, i) { |k| (m = FIELD.match(ls[k])) ? m[0].size : nil }
      entries = list.map do |(marker, lines)|
        name = FIELD.match(marker).not_nil![1]
        {text(name), nodes(lines)}
      end
      into << @rst.fields(entries, FieldKind::Field)
      j
    end

    # Returns the width of the option marker at line *i*, with the spaces
    # before its description, or nil when the line is no option.
    private def option(ls : Array(String), i : Int32) : Int32?
      return nil unless m = OPTION.match(ls[i])
      if d = m[2]?
        ls[i].size - d.size
      elsif (n = ls[i + 1]?) && !n.blank? && indent(n) > 0
        ls[i].size
      end
    end

    private def options(ls : Array(String), i : Int32, into : Array(N)) : Int32
      list, j = items(ls, i) { |k| option(ls, k) }
      entries = list.map { |(marker, lines)| {@rst.text([Span.new(marker.strip)]), nodes(lines)} }
      into << @rst.fields(entries, FieldKind::Option)
      j
    end

    # Returns the items of the list at line *i*, each its marker and its
    # lines, and the index of the line after the list. The block returns
    # the width of the marker at a line, or nil when no item starts there.
    private def items(ls : Array(String), i : Int32, & : Int32 -> Int32?) : {Array({String, Array(String)}), Int32}
      blocks = [] of {String, Array(String)}
      @loose = false
      while w = yield i
        body, j = indented(ls, i + 1)
        blocks << {ls[i][0, w], [ls[i][w..]] + body}
        i = j
        k = skip(ls, i)
        break unless k < ls.size && (yield k)
        @loose = true if k > i
        i = k
      end
      {blocks, i}
    end

    # Returns the lines of each item of the bullet list at line *i*.
    private def bullets(ls : Array(String), i : Int32) : Array(Array(String))
      return [] of Array(String) unless i < ls.size && BULLET.matches?(ls[i])
      c = ls[i][0]
      items(ls, i) { |k| (m = BULLET.match(ls[k])) && ls[k][0] == c ? m[0].size : nil }[0].map(&.[1])
    end

    private def definition?(ls : Array(String), i : Int32) : Bool
      return false if ls[i].blank? || indent(ls[i]) > 0 || ls[i].starts_with?("..")
      (n = ls[i + 1]?) ? !n.blank? && indent(n) > 0 : false
    end

    # Returns true when line *i* starts an item of a bullet, enumerated,
    # field or option list, which `#block` tries before a definition list.
    private def list_item?(ls : Array(String), i : Int32) : Bool
      line = ls[i]
      return true if BULLET.matches?(line) || FIELD.matches?(line) || option(ls, i)
      (m = ENUM.match(line)) ? m[1]?.nil? || m[3] == ")" : false
    end

    private def definitions(ls : Array(String), i : Int32, into : Array(N)) : Int32
      entries = [] of {N, Array(N)}
      loop do
        body, j = indented(ls, i + 1)
        entries << {text(ls[i].strip), nodes(body)}
        i = j
        k = skip(ls, i)
        break unless k < ls.size && definition?(ls, k) && !list_item?(ls, k)
        i = k
      end
      into << @rst.definitions(entries)
      i
    end

    private def doctest(ls : Array(String), i : Int32, into : Array(N)) : Int32
      j = i
      while j < ls.size && !ls[j].blank?
        j += 1
      end
      into << @rst.code(ls[i...j].join('\n'), "python")
      j
    end

    private def line_block(ls : Array(String), i : Int32, into : Array(N)) : Int32
      lines = [] of N
      j = i
      while j < ls.size && ls[j].starts_with?('|') && (ls[j].size == 1 || ls[j][1] == ' ')
        rest = ls[j].size > 2 ? ls[j][2..] : ""
        j += 1
        while j < ls.size && !ls[j].blank? && indent(ls[j]) > 0
          rest += " #{ls[j].strip}"
          j += 1
        end
        lines << text(rest)
      end
      into << @rst.column(lines, 0)
      j
    end

    private def explicit(ls : Array(String), i : Int32, into : Array(N)) : Int32
      line = ls[i]
      return notes(ls, i, into) if NOTE_DEF.matches?(line)
      body, j = indented(ls, i + 1)
      if m = SUBST.match(line)
        substitution(m[1], m[2].downcase, [m[3]? || ""] + body)
      elsif m = DIRECTIVE.match(line)
        directive(m[1].downcase, m[2]? || "", body, ls[i...j], into)
      end
      j
    end

    private def notes(ls : Array(String), i : Int32, into : Array(N)) : Int32
      entries = [] of {N, Array(N)}
      loop do
        m = NOTE_DEF.match(ls[i]).not_nil!
        body, j = indented(ls, i + 1)
        name = @rst.text([Span.new("[#{label(m[1])}]")])
        entries << {name, nodes([m[2]? || ""] + body)}
        i = j
        k = skip(ls, i)
        break unless k < ls.size && NOTE_DEF.matches?(ls[k])
        i = k
      end
      into << @rst.fields(entries, FieldKind::Footnote)
      i
    end

    # Returns the label a footnote shows for *label*: auto-numbered (`#`,
    # `#name`), auto-symbol (`*`) or as written.
    private def label(label : String) : String
      if label.starts_with?('#')
        (@cur.auto += 1).to_s
      elsif label == "*"
        n = @cur.symbol
        @cur.symbol += 1
        SYMBOLS[n % SYMBOLS.size].to_s * (n // SYMBOLS.size + 1)
      else
        label
      end
    end

    private def substitution(name : String, directive : String, lines : Array(String)) : Nil
      value = case directive
              when "replace" then lines.map(&.strip).reject(&.empty?).join(' ')
              when "unicode" then unicode(lines.join(' '))
              when "date"    then Time.local.to_s(lines.first.strip.presence || "%Y-%m-%d")
              when "image"
                alt = lines.compact_map { |l| (m = OPT_LINE.match(l.strip)) && m[1] == "alt" ? m[2]? : nil }.first?
                alt || "[image]"
              end
      @cur.subs[name.downcase.split.join(' ')] = value if value
    end

    private def unicode(raw : String) : String
      String.build do |io|
        raw.split.each do |token|
          break if token == ".."
          code = if m = UNICODE.match(token)
                   m[1].to_i?(16)
                 elsif token.each_char.all?(&.ascii_number?)
                   token.to_i?
                 end
          if code && code <= 0x10FFFF && !(0xD800..0xDFFF).includes?(code)
            io << code.chr
          else
            io << token
          end
        end
      end
    end

    private def directive(name : String, arguments : String, lines : Array(String), source : Array(String),
                          into : Array(N)) : Nil
      options = {} of String => String
      k = 0
      while k < lines.size && (m = OPT_LINE.match(lines[k]))
        options[m[1].downcase] = m[2]? || ""
        k += 1
      end
      content = lines[skip(lines, k)..]
      body = (arguments.empty? ? [] of String : [arguments]) + (options.empty? ? lines : content)
      d = Directive(N).new(self, name, arguments.strip, options, content, body, source)
      node = begin
        @rst.directive(d)
      rescue
        raw(source)
      end
      into << node if node
    end

    # Returns the lines of a directive shown as written.
    protected def raw(source : Array(String)) : N
      @rst.code(source.join('\n'), "rst")
    end

    private def simple_table(ls : Array(String), i : Int32, into : Array(N)) : Int32
      starts = [] of Int32
      ls[i].each_char_with_index { |c, x| starts << x if c == '=' && (x == 0 || ls[i][x - 1] == ' ') }
      borders = [i]
      j = i + 1
      while j < ls.size
        if SIMPLE.matches?(ls[j])
          borders << j
          j += 1
          break if j >= ls.size || ls[j].blank?
        else
          j += 1
        end
      end
      head = borders.size >= 3 ? borders[1] : nil
      rows = [] of {Array(Array(String)), Array(Int32)}
      (i + 1...j).each do |y|
        line = ls[y]
        next if borders.includes?(y) || line.blank?
        if line.each_char.all? { |c| c == '-' || c == ' ' } && (last = rows.last?)
          spans = [] of Int32
          line.each_char_with_index { |c, x| spans << x if c == '-' && (x == 0 || line[x - 1] == ' ') }
          rows[-1] = {last[0], spans.map { |x| starts.count { |s| s >= x && (spans.find(&.>(x)) || Int32::MAX) > s } }}
          next
        end
        cells = starts.map_with_index do |s, n|
          e = starts[n + 1]? || line.size + 1
          (line[s, Math.max(e - s, 0)]? || "").rstrip
        end
        if (last = rows.last?) && cells.first.blank?
          cells.each_with_index { |c, n| last[0][n] << c.strip unless c.blank? }
        else
          rows << {cells.map { |c| [c.strip] }, [] of Int32}
        end
      end
      header = head ? (i + 1...head).count { |y| !ls[y].blank? && !ls[y].each_char.all? { |c| c == '-' || c == ' ' } && !ls[y][0].whitespace? } : 0
      table = rows.map do |(cells, spans)|
        merged = [] of Cell(N)
        n = 0
        (spans.empty? ? Array.new(cells.size, 1) : spans).each do |span|
          span = Math.max(span, 1)
          lines = cells[n, span].flat_map { |c| c }
          merged << Cell(N).new(group(nodes([lines.join(' ')])), span)
          n += span
        end
        merged
      end
      into << @rst.table(starts.size, header > 0, table)
      j
    end

    private def grid_table(ls : Array(String), i : Int32, into : Array(N)) : Int32
      j = i
      while j < ls.size && (ls[j].starts_with?('+') || ls[j].starts_with?('|'))
        j += 1
      end
      width = ls[i...j].max_of(&.rstrip.size)
      g = ls[i...j].map { |l| l.rstrip.ljust(width).chars }
      xs = (0...width).select { |x| g.any? { |r| r[x] == '+' } }
      ys = (0...g.size).select { |y| (0...width - 1).any? { |x| g[y][x] == '+' && g[y][x + 1].in?('-', '=') } }
      ys << g.size unless ys.last? == g.size - 1
      head = ys.index { |y| y < g.size && g[y].includes?('=') } || 0
      rows = ys.size - 1
      cols = xs.size - 1
      return paragraph(ls, i, into) if rows < 1 || cols < 1
      vbound = ->(r : Int32, c : Int32) {
        (ys[r] + 1...Math.min(ys[r + 1], g.size)).all? { |y| g[y][xs[c]].in?('|', '+') }
      }
      hbound = ->(r : Int32, c : Int32) {
        ys[r] >= g.size || (xs[c] + 1...xs[c + 1]).all? { |x| g[ys[r]][x].in?('-', '=', '+') }
      }
      taken = Array.new(rows) { Array.new(cols, false) }
      table = [] of Array(Cell(N))
      rows.times do |r|
        cells = [] of Cell(N)
        cols.times do |c|
          next if taken[r][c]
          cs = 1
          while c + cs < cols && !vbound.call(r, c + cs)
            cs += 1
          end
          rs = 1
          while r + rs < rows && (c...c + cs).none? { |k| hbound.call(r + rs, k) }
            rs += 1
          end
          rs.times { |a| cs.times { |b| taken[r + a][c + b] = true } }
          lines = (ys[r] + 1...Math.min(ys[r + rs], g.size)).map { |y| g[y][xs[c] + 1...xs[c + cs]].join.rstrip }
          cells << Cell(N).new(group(nodes(dedent(lines))), cs, rs)
        end
        table << cells unless cells.empty?
      end
      into << @rst.table(cols, head > 0, table)
      j
    end

    private def table(rows : Array(Array(N)), header : Int32) : N
      cells = rows.map { |r| r.map { |n| Cell(N).new(n) } }
      @rst.table(rows.max_of?(&.size) || 1, header > 0, cells)
    end

    # Returns the rows of CSV *data* with the separator *sep*; spaces
    # before a cell are dropped, so a quoted cell may follow them.
    private def csv(data : String, sep : Char) : Array(Array(String))
      rows = [] of Array(String)
      row = [] of String
      cell = String::Builder.new
      quoted = false
      started = false
      chars = data.chars
      k = 0
      while k < chars.size
        c = chars[k]
        if quoted
          if c == '"' && chars[k + 1]? == '"'
            cell << '"'
            k += 1
          elsif c == '"'
            quoted = false
          else
            cell << c
          end
        elsif c == '"' && !started
          quoted = started = true
        elsif c == sep
          row << cell.to_s.strip
          cell = String::Builder.new
          started = false
        elsif c == '\n'
          row << cell.to_s.strip
          rows << row unless row.all?(&.empty?)
          row = [] of String
          cell = String::Builder.new
          started = false
        elsif c == ' ' && !started
        else
          cell << c
          started = true
        end
        k += 1
      end
      row << cell.to_s.strip
      rows << row unless row.all?(&.empty?)
      rows
    end

    # Returns the lines from *i* that are blank or indented, without the
    # blank lines at the end and the common indentation, and the index of
    # the line after the last of them.
    private def indented(ls : Array(String), i : Int32) : {Array(String), Int32}
      j = i
      last = i
      while j < ls.size && (ls[j].blank? || indent(ls[j]) > 0)
        j += 1
        last = j unless ls[j - 1].blank?
      end
      {dedent(ls[i...last]), last}
    end

    private def dedent(lines : Array(String)) : Array(String)
      n = lines.reject(&.blank?).min_of? { |l| indent(l) } || 0
      lines.map { |l| l.blank? ? "" : l[n..] }
    end

    private def skip(ls : Array(String), i : Int32) : Int32
      while i < ls.size && ls[i].blank?
        i += 1
      end
      i
    end

    private def indent(line : String) : Int32
      line.size - line.lstrip(' ').size
    end

    private def adornment(line : String) : Char?
      (m = ADORNMENT.match(line)) ? m[1][0] : nil
    end

    private def expand(text : String) : String
      String.build do |io|
        col = 0
        text.each_char do |c|
          if c == '\t'
            n = 8 - col % 8
            io << " " * n
            col += n
          else
            io << c
            col += 1
          end
        end
      end
    end
  end
end
