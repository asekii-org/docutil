module DocUtil::AsciiDoc
  # Parses AsciiDoc, as Asciidoctor reads it, fed in chunks with `#feed`,
  # into the nodes a `Builder` makes, adding the top-level blocks to a root
  # node. Fed in one piece or in many, the same text gives the same blocks.
  #
  # ```
  # parser = DocUtil::AsciiDoc::Parser.new(builder, root, dir: "docs")
  # parser.feed(File.read("docs/guide.adoc"))
  # ```
  #
  # Nodes made for the text after the last line break are replaced when
  # more text arrives: the builder's `Builder#remove` and
  # `Builder#destroy` take them back.
  class Parser(N) < BlockStream(N)
    # Preprocessor directives (includes and conditionals) are applied as
    # lines arrive. The lines since the last top-level block that is
    # certainly complete (the tail) are parsed anew at each sync and their
    # nodes replaced; the blocks before the last two in the tail are
    # committed: their nodes stay, their lines are dropped, and the state
    # after them (attributes, whether the header is done) carries on. Two
    # stay because where a block ends can depend on the first lines of the
    # next one (a list goes on after an attribute line and a nested item),
    # which are only certain once a block follows that one too.
    # Nothing is committed while the partial last line is parsed, so taking
    # it back only drops its lines and the preprocessor state it changed.

    private SECTION    = /^(={1,6}|\#{1,6})[ \t]+(\S.*?)(?:[ \t]+\1)?$/
    private UNDERLINE  = /^([=\-~^+])\1*$/
    private UNDERLINED = /^(?!\.).*[\p{L}\p{M}\p{Nd}\p{Pc}]/
    private ENTRY      = /^:(!?)(\w[\w-]*)(!?):(?:[ \t]+(.*))?$/
    private ATTRLIST   = /^\[(|[#.%\w{,"'].*)\]$/
    private ANCHOR     = /^\[\[([^\[\],\s]+)(?:,[ \t]*(.+))?\]\]$/
    private TITLE      = /^\.([^\s.].*)$/
    private MACRO      = /^(\w[\w-]*)::(\S*?)\[(.*)\]$/
    private BREAK      = /^(?:'{3,}|<{3,}|([-*_])( ?)\1\2\1)$/
    private UNORDERED  = /^[ \t]*(-|\*{1,5})[ \t]+(.*)$/
    private ORDERED    = /^[ \t]*(\.{1,5}|\d+\.|[a-zA-Z]\.|[ivxIVX]+\))[ \t]+(.*)$/
    private DESCRIBED  = /^(?!\/\/[^\/])[ \t]*([^ \t].*?)(:{2,4}|;;)(?:[ \t]+(.*))?$/
    private CALLOUT    = /^<(\d+|\.)>[ \t]+(.*)$/
    private CHECK      = /^\[([ xX*])\][ \t]+(.*)$/
    private NOTICE     = /^(NOTE|TIP|IMPORTANT|CAUTION|WARNING):[ \t]+(.*)$/
    private DIRECTIVE  = /^(\\)?(include|ifdef|ifndef|ifeval|endif)::([^\[]*)\[(.*)\]$/
    private EVAL       = /^(.+?)[ \t]*(==|!=|<=|>=|<|>)[ \t]*(.+)$/
    private TAG        = /\b(tag|end)::([\w-]+)\[\]$/
    private COLUMN     = /^(?:(\d+)\*)?([<^>])?(?:\.([<^>]))?(?:\d+%?|~)?([a-z])?$/
    private SPEC       = "(?:(\\d+(?:\\.\\d+)?|\\.\\d+)([*+]))?([<^>])?(?:\\.([<^>]))?([a-z])?"
    private SPEC_LINE  = Regex.new("^[ \\t]*#{SPEC}$")
    private SPEC_END   = Regex.new("[ \\t]+#{SPEC}$")

    # The kinds of block a delimiter line opens, by its character.
    private DELIMITERS = {
      '-' => Context::Listing, '.' => Context::Literal, '_' => Context::Quote, '=' => Context::Example,
      '*' => Context::Sidebar, '+' => Context::Pass, '/' => Context::Comment,
    }

    # The levels of underlined titles, by the character of the underline.
    private UNDERLINES = {'=' => 1, '-' => 2, '~' => 3, '^' => 4, '+' => 5}

    # The admonition labels and styles.
    private ADMONITIONS = {"NOTE", "TIP", "IMPORTANT", "CAUTION", "WARNING"}

    # The styles read by the parser rather than left to `Builder#block`.
    private STYLES = {"source", "listing", "literal", "quote", "verse", "comment", "normal"}

    # The styles that make a paragraph a block left to `Builder#block`.
    private PARAGRAPH_BLOCKS = {"example", "sidebar", "pass", "open", "stem", "latexmath", "asciimath"}

    # The styles of an ordered list, and the marker of a list item that
    # starts one.
    private ENUMERATORS = {
      "arabic" => Enumerator::Arabic, "decimal" => Enumerator::Arabic,
      "loweralpha" => Enumerator::LowerAlpha, "upperalpha" => Enumerator::UpperAlpha,
      "lowerroman" => Enumerator::LowerRoman, "upperroman" => Enumerator::UpperRoman,
    }

    # The numbering of `.`, `..`, `...` items.
    private DEPTHS = {
      Enumerator::Arabic, Enumerator::LowerAlpha, Enumerator::LowerRoman,
      Enumerator::UpperAlpha, Enumerator::UpperRoman,
    }

    private ROMAN = {'i' => 1, 'v' => 5, 'x' => 10, 'l' => 50, 'c' => 100, 'd' => 500, 'm' => 1000}

    # The names of the positional attributes of block macros.
    private POSITIONAL = {
      "image" => {"alt", "width", "height"},
      "video" => {"poster", "width", "height"},
      "audio" => {"options"},
    }

    # The meta entries of the document header, in order.
    private REVISION = {"revnumber", "revdate", "revremark"}

    # The prefixes of checklist items, checked or not.
    private CHECKED   = "✓ "
    private UNCHECKED = "❏ "

    private MAX_INCLUDES = 64

    # What a delimited block or paragraph is before its style.
    private enum Context
      Listing
      Literal
      Quote
      Example
      Sidebar
      Open
      Pass
      Comment
      Fenced
      Table
      Paragraph
    end

    private enum ListKind
      Unordered
      Ordered
      Description
      Callout
    end

    # A list item marker: *key* tells the lists apart (`*`, `..`, `1.`,
    # `::`), *text* follows the marker and *mark* is the marker, or the term
    # of a description list.
    private record Marker, kind : ListKind, key : String, text : String, mark : String

    # A column of a table: its alignment and style.
    private record Col, align : Align = Align::Start, style : Char? = nil

    # A table cell as written: its spec and text.
    private record Written, spec : Regex::MatchData?, text : String, line : Int32

    # The attributes, id, roles, options and title of the next block, and
    # the index of their first line.
    private class Meta
      getter attributes = {} of String => String
      getter roles = [] of String
      getter options = [] of String
      property id : String? = nil
      property title : String? = nil
      property start : Int32? = nil

      def style : String?
        attributes["1"]?.presence
      end

      def option?(name : String) : Bool
        options.includes?(name)
      end
    end

    # What carries from one top-level block to the next.
    private class State
      property attributes = {} of String => String
      property? started = false

      def copy : State
        s = State.new
        s.attributes = @attributes.dup
        s.started = @started
        s
      end
    end

    # A top-level block: its kind, its nodes, the indexes of its first line and
    # of the line after it, and the state after it.
    private record Element(T), kind : RegionKind, nodes : Array(T), first : Int32, last : Int32, state : State

    @state = State.new
    @cur = State.new
    @conds = [] of Bool
    @pre = {} of String => String
    # Include lines that could not be read, by identity: an escaped one has the same text.
    @unread = Set(String).new.compare_by_identity
    @saved = {[] of Bool, {} of String => String}
    @depth = 0
    @list = 0
    @ancestors = [] of String
    @kind = RegionKind::Other # kind of the block that `#block` read last

    # Returns *lines* parsed as blocks.
    protected def nodes(lines : Array(String)) : Array(N)
      list, ancestors = @list, @ancestors
      @list = 0
      @ancestors = [] of String
      @depth += 1
      blocks = [] of N
      begin
        i = 0
        while i < lines.size
          if lines[i].empty?
            i += 1
          else
            i = block(lines, i, blocks)
          end
        end
      ensure
        @depth -= 1
        @list = list
        @ancestors = ancestors
      end
      blocks
    end

    # Returns *raw*, inline AsciiDoc, as text.
    protected def text(raw : String) : N
      @builder.text(spans(raw))
    end

    # Returns the file *uri* names, relative to `#dir`.
    protected def path(uri : String) : String
      File.expand_path(uri, dir || Dir.current)
    end

    # Returns the lines of a block shown as written.
    protected def raw(source : Array(String)) : N
      @builder.code(source.join('\n'), "asciidoc")
    end

    protected def line(text : String) : Nil
      preprocess(text.rstrip, nil, 0)
    end

    protected def save : Nil
      @saved = {@conds.dup, @pre.dup}
    end

    protected def restore : Nil
      @conds, @pre = @saved
    end

    protected def sync : Nil
      @cur = @state.copy
      elements = [] of Element(N)
      i = 0
      while i < @lines.size
        if @lines[i].empty?
          i += 1
          next
        end
        blocks = [] of N
        first = i
        i = block(@lines, i, blocks)
        elements << Element(N).new(@kind, blocks, first, i, @cur.copy)
      end
      keep = live? ? 0 : Math.max(elements.size - 2, 0)
      return unless done = commit(elements, keep)
      @state = done.state
    end

    # Reads the line *text*, from the file in the directory *from* (nil:
    # the document), *depth* includes deep: applies conditionals and
    # includes, and adds the other lines.
    private def preprocess(text : String, from : String?, depth : Int32) : Nil
      if text.includes?("::") && (m = DIRECTIVE.match(text))
        if m[1]?
          push(text[1..]) unless skipping?
          return
        end
        name, target, content = m[2], m[3], m[4]
        case name
        when "endif"
          @conds.pop?
        when "include"
          return if skipping?
          unless splice(target, content, from, depth)
            @unread << text
            push(text)
          end
        else
          single = name != "ifeval" && !content.empty?
          if skipping?
            @conds << false unless single
          elsif single
            preprocess(content, from, depth) if condition(name, target, content)
          else
            @conds << condition(name, target, content)
          end
        end
        return
      end
      return if skipping?
      if text.starts_with?(':') && (m = ENTRY.match(text))
        assign(@pre, m)
      end
      push(text)
    end

    private def skipping? : Bool
      @conds.includes?(false)
    end

    # Returns whether the content of `ifdef`, `ifndef` or `ifeval` shows.
    private def condition(name : String, target : String, content : String) : Bool
      if name == "ifeval"
        return false unless m = EVAL.match(content.strip)
        return compare(operand(m[1]), m[2], operand(m[3]))
      end
      sep = target.includes?(',') ? ',' : '+'
      names = target.split(sep).map(&.strip)
      defined = sep == ',' ? names.any? { |n| @pre.has_key?(n.downcase) } : names.all? { |n| @pre.has_key?(n.downcase) }
      name == "ifdef" ? defined : !defined
    end

    private def operand(raw : String) : String | Float64
      value = Inline.substitute(raw.strip, @pre)
      if value.size >= 2 && (value[0] == '"' || value[0] == '\'') && value[-1] == value[0]
        return value[1...-1]
      end
      value.to_f? || value
    end

    private def compare(a : String | Float64, op : String, b : String | Float64) : Bool
      return (op == "!=") ^ (a == b) if a.class != b.class || op.in?("==", "!=")
      c = (a.is_a?(Float64) && b.is_a?(Float64) ? a <=> b : a.to_s <=> b.to_s) || 0
      case op
      when "<"  then c < 0
      when "<=" then c <= 0
      when ">"  then c > 0
      else           c >= 0
      end
    end

    # Splices the lines of the file *target*, with the attributes
    # *content*; returns false when it cannot be read.
    private def splice(target : String, content : String, from : String?, depth : Int32) : Bool
      return false if depth >= MAX_INCLUDES
      target = Inline.substitute(target.strip, @pre)
      return false if target.empty?
      file = from ? File.expand_path(target, from) : path(target)
      return false unless File.file?(file)
      lines = File.read_lines(file)
      options = attributes(content)
      if spec = options["lines"]?
        lines = select_lines(lines, spec)
      elsif tags = options["tags"]? || options["tag"]?
        lines = tagged(lines, tags.split(/[;,]/).map(&.strip).reject(&.empty?))
      end
      offset = options["leveloffset"]?
      before = @pre["leveloffset"]?
      level(offset, from, depth) if offset
      dir = File.dirname(file)
      lines.each do |l|
        preprocess(l.rstrip, dir, depth + 1) unless TAG.matches?(l)
      end
      level(before, from, depth) if offset
      true
    rescue IO::Error
      false
    end

    # Adds the attribute entry that sets the level offset to *value*, or
    # unsets it when nil, as a block of its own.
    private def level(value : String?, from : String?, depth : Int32) : Nil
      push("")
      preprocess(value ? ":leveloffset: #{value}" : ":leveloffset!:", from, depth)
      push("")
    end

    # Returns the lines of *lines* that *spec* (`1..3;7;9..-1`) names.
    private def select_lines(lines : Array(String), spec : String) : Array(String)
      picked = [] of String
      spec.split(/[;,]/).each do |part|
        a, dots, b = part.strip.partition("..")
        next unless first = a.to_i?
        last = dots.empty? ? first : (b.to_i? || -1)
        last = lines.size if last < 0
        ((first - 1)...Math.min(last, lines.size)).each { |n| picked << lines[n] if n >= 0 }
      end
      picked
    end

    # Returns the lines of *lines* in the regions tagged with one of
    # *names*.
    private def tagged(lines : Array(String), names : Array(String)) : Array(String)
      picked = [] of String
      open = 0
      lines.each do |l|
        if m = TAG.match(l)
          open += m[1] == "tag" ? 1 : -1 if names.includes?(m[2])
        elsif open > 0
          picked << l
        end
      end
      picked
    end

    # Sets or unsets in *attributes* the attribute of the entry *m*, with
    # the value *value*.
    private def assign(attributes : Hash(String, String), m : Regex::MatchData, value : String = m[4]? || "") : Nil
      name = m[2].downcase
      if !m[1].empty? || !m[3].empty?
        attributes.delete(name)
        return
      end
      value = Inline.substitute(value.strip, attributes)
      if name == "leveloffset" && (value.starts_with?('+') || value.starts_with?('-'))
        value = ((attributes[name]?.try(&.to_i?) || 0) + (value.to_i? || 0)).to_s
      end
      attributes[name] = value
    end

    # Returns the entries of the attribute list *text*, positional ones by
    # their position from `"1"`.
    private def attributes(text : String) : Hash(String, String)
      meta = Meta.new
      attrlist(text, meta)
      meta.attributes
    end

    # Reads the attribute list *text* into *meta*.
    private def attrlist(text : String, meta : Meta) : Nil
      position = 0
      Inline.attrlist(Inline.substitute(text, @cur.attributes)).each do |(name, value)|
        if name
          case name
          when "id"              then meta.id = value
          when "role"            then meta.roles.concat(value.split)
          when "options", "opts" then option(meta, value.split(',').map(&.strip))
          end
          meta.attributes[name] = value
          next
        end
        position += 1
        if position == 1 && value =~ /^[\w-]*(?:[#.%][\w-]+)+$/
          value = shorthand(value, meta)
          # `[#id]` below `[quote]` adds to it.
          next if value.empty? && meta.attributes.has_key?("1")
        end
        meta.attributes[position.to_s] = value
      end
    end

    # Reads the shorthand `style#id.role%option` into *meta*; returns the
    # style.
    private def shorthand(value : String, meta : Meta) : String
      parts = value.split(/(?=[#.%])/)
      style = parts.first.starts_with?(/[#.%]/) ? "" : parts.shift
      parts.each do |p|
        case p[0]
        when '#' then meta.id = p[1..]
        when '.' then meta.roles << p[1..]
        else          option(meta, [p[1..]])
        end
      end
      style
    end

    private def option(meta : Meta, names : Array(String)) : Nil
      names.each do |n|
        next if n.empty?
        meta.options << n
        meta.attributes["#{n}-option"] = ""
      end
    end

    # Notes the kind of the block that ends before line *i*; returns *i*. Called
    # after the nested blocks are parsed, so the outermost block sets the kind
    # last.
    private def tag(kind : RegionKind, i : Int32) : Int32
      @kind = kind
      i
    end

    # Parses the block at line *i*, with the lines before it that apply to
    # it, into *into*; returns the index of the line after it.
    private def block(ls : Array(String), i : Int32, into : Array(N)) : Int32
      meta = Meta.new
      while i < ls.size
        line = ls[i]
        if line.empty?
          i += 1
        elsif line.starts_with?("//") && !line.starts_with?("///")
          i += 1
        elsif line.size >= 4 && line.each_char.all?('/')
          i = delimited(ls, i, line)
        elsif line.starts_with?(':') && (m = ENTRY.match(line))
          i = entry(ls, i, m)
        elsif line.starts_with?("[[") && (m = ANCHOR.match(line))
          meta.start ||= i
          meta.id = m[1]
          i += 1
        elsif line.starts_with?('[') && (m = ATTRLIST.match(line))
          meta.start ||= i
          attrlist(m[1], meta)
          i += 1
        elsif line.starts_with?('.') && (m = TITLE.match(line))
          meta.start ||= i
          meta.title = m[1]
          i += 1
        else
          break
        end
      end
      return tag(:other, i) if i >= ls.size
      line = ls[i]
      src = meta.start || i
      floating = meta.style.in?("discrete", "float")
      if t = section_title(ls, i, floating)
        level, title, j = t
        level += @cur.attributes["leveloffset"]?.try(&.to_i?) || 0
        return tag(:heading, header(ls, j, title, into)) if level == 1 && @depth == 0 && !@cur.started? && !floating
        @cur.started = true if @depth == 0
        into << @builder.heading(level.clamp(1, 6), spans(title))
        return tag(:heading, j)
      end
      @cur.started = true if @depth == 0
      if ctx = delimiter(line)
        j = delimited(ls, i, line)
        content = ls[(i + 1)...(j - 1 > i && ls[j - 1] == closing(line) ? j - 1 : j)]
        source = ls[src...j]
        node = case ctx
               when .comment? then nil
               when .table?   then table(line, content, meta)
               else                styled(ctx, meta.style, meta, content, source, line)
               end
        emit(into, node, meta)
        return tag(region_kind(ctx), j)
      end
      # Only an include that could not be read is a macro; other directives here were escaped.
      if (m = MACRO.match(line)) && (!DIRECTIVE.matches?(line) || @unread.includes?(line))
        emit(into, block_macro(m, meta, ls[src..i]), meta)
        return tag(:directive, i + 1)
      end
      if BREAK.matches?(line)
        emit(into, @builder.rule, meta)
        return tag(:rule, i + 1)
      end
      if mk = marker(line)
        node, j = list(ls, i, mk, meta)
        emit(into, node, meta)
        return tag(mk.kind.description? ? RegionKind::Definitions : RegionKind::List, j)
      end
      if !meta.style && (m = NOTICE.match(line))
        j = paragraph_end(ls, i)
        lines = [m[2]] + ls[(i + 1)...j].reject { |l| comment?(l) }
        emit(into, styled(Context::Paragraph, m[1], meta, lines, ls[src...j]), meta)
        return tag(:paragraph, j)
      end
      if line.starts_with?('>') && (line.size == 1 || line[1] == ' ')
        j = DocUtil.scan(ls, i, &.starts_with?('>'))
        children = nodes(ls[i...j].map { |l| l.lchop('>').lchop(' ') })
        emit(into, @builder.quote(children, nil), meta)
        return tag(:quote, j)
      end
      if line[0].whitespace?
        j = DocUtil.scan(ls, i) { |l| !l.empty? && !(@list > 0 && (l == "+" || marker(l))) }
        lines = dedent(ls[i...j])
        node = styled(Context::Literal, meta.style, meta, lines, ls[src...j])
        emit(into, node, meta)
        return tag(:literal, j)
      end
      j = paragraph_end(ls, i)
      lines = ls[i...j].reject { |l| comment?(l) }
      node = styled(Context::Paragraph, meta.style, meta, lines, ls[src...j])
      emit(into, node, meta)
      # A style such as `[source]` or `[verse]` changes how the lines are read.
      tag(meta.style ? RegionKind::Other : RegionKind::Paragraph, j)
    end

    # Returns the region kind of a delimited block of context *ctx*.
    private def region_kind(ctx : Context) : RegionKind
      case ctx
      when .table?                                then RegionKind::Table
      when .quote?                                then RegionKind::Quote
      when .listing?, .literal?, .fenced?, .pass? then RegionKind::Literal
      else                                             RegionKind::Other
      end
    end

    # Returns the level and text of the section title at line *i*, if there
    # is one, and the index of the line after it. A title with an underline
    # is only read outside of lists, and in other blocks only if *floating*.
    # List markers, delimiters and macros win over a *floating* one.
    private def section_title(ls : Array(String), i : Int32, floating : Bool) : {Int32, String, Int32}?
      line = ls[i]
      if m = SECTION.match(line)
        return {m[1].size, m[2], i + 1}
      end
      return unless @list == 0 && (@depth == 0 || floating) && (u = ls[i + 1]?) && (m = UNDERLINE.match(u))
      return unless (line.size - u.size).abs <= 1 && UNDERLINED.matches?(line)
      return if floating && (marker(line) || delimiter(line) || MACRO.matches?(line))
      {UNDERLINES[m[1][0]], line.strip, i + 2}
    end

    # Reads the document header, titled *title*, whose other lines start at
    # line *j*; returns the index of the line after it.
    private def header(ls : Array(String), j : Int32, title : String, into : Array(N)) : Int32
      @cur.started = true
      attrs = @cur.attributes
      attrs["doctitle"] = Inline.substitute(title, attrs)
      into << @builder.heading(1, spans(title))
      phase = 0
      while j < ls.size && !ls[j].empty?
        l = ls[j]
        if comment?(l)
          j += 1
        elsif l.starts_with?(':') && (m = ENTRY.match(l))
          j = entry(ls, j, m)
          phase = 2
        elsif phase == 0
          authors(Inline.substitute(l, attrs))
          phase = 1
          j += 1
        elsif phase == 1
          revision(Inline.substitute(l, attrs))
          phase = 2
          j += 1
        else
          break
        end
      end
      if (author = attrs["author"]?) && !attrs.has_key?("firstname")
        names(author)
      end
      entries = [] of {String, String}
      n = 1
      while author = attrs[n == 1 ? "author" : "author_#{n}"]?
        entries << {"author", author}
        email = attrs[n == 1 ? "email" : "email_#{n}"]?
        entries << {"email", email} if email
        n += 1
      end
      REVISION.each { |name| attrs[name]?.try { |v| entries << {name, v} } }
      if !entries.empty? && (node = @builder.meta(entries))
        into << node
      end
      j
    end

    # Reads the author line *line* (`Name <email>; Name <email>`).
    private def authors(line : String) : Nil
      attrs = @cur.attributes
      names = [] of String
      line.split(';').each_with_index do |part, n|
        name, _, email = part.partition('<')
        name = name.strip.gsub('_', ' ')
        next if name.empty?
        suffix = n == 0 ? "" : "_#{n + 1}"
        attrs["author#{suffix}"] = name
        email = email.rchop('>').strip
        attrs["email#{suffix}"] = email unless email.empty?
        names(name) if n == 0
        names << name
      end
      attrs["authors"] = names.join(", ") unless names.empty?
    end

    # Sets the name attributes of the first author, *name*.
    private def names(name : String) : Nil
      words = name.split
      return if words.empty?
      attrs = @cur.attributes
      attrs["firstname"] = words.first
      attrs["lastname"] = words.last if words.size > 1
      attrs["authorinitials"] = words.join(&.[0])
    end

    # Reads the revision line *line* (`v1.0, date: remark`).
    private def revision(line : String) : Nil
      attrs = @cur.attributes
      line, colon, remark = line.partition(':')
      attrs["revremark"] = remark.strip unless colon.empty? || remark.strip.empty?
      number, comma, date = line.partition(',')
      if comma.empty?
        if number.strip =~ /^v?\d/
          attrs["revnumber"] = number.strip.lchop('v')
        elsif !number.strip.empty?
          attrs["revdate"] = number.strip
        end
      else
        attrs["revnumber"] = number.strip.lchop('v') unless number.strip.empty?
        attrs["revdate"] = date.strip unless date.strip.empty?
      end
    end

    # Reads the attribute entry *m* at line *i* and the lines that continue
    # its value; returns the index of the line after them.
    private def entry(ls : Array(String), i : Int32, m : Regex::MatchData) : Int32
      value = m[4]? || ""
      parts = [] of String
      while value.ends_with?(" \\") && i + 1 < ls.size
        parts << value[0...-2].rstrip
        i += 1
        value = ls[i].strip
      end
      parts << value
      assign(@cur.attributes, m, parts.join(' '))
      i + 1
    end

    # Returns the kind of delimited block *line* opens, if any.
    private def delimiter(line : String) : Context?
      return Context::Open if line == "--"
      return Context::Fenced if line.starts_with?("```")
      return nil unless line.size >= 4
      c = line[0]
      if "|!,:".includes?(c)
        return line[1..].each_char.all?('=') ? Context::Table : nil
      end
      line.each_char.all?(c) ? DELIMITERS[c]? : nil
    end

    # Returns the index of the line after the delimited block opened at
    # *i* by *open*: after its closing line, or the end when it is not
    # closed.
    private def delimited(ls : Array(String), i : Int32, open : String) : Int32
      close = closing(open)
      j = DocUtil.scan(ls, i + 1) { |l| l != close }
      Math.min(j + 1, ls.size)
    end

    private def closing(open : String) : String
      open.starts_with?("```") ? "```" : open
    end

    # Returns the node of a block of *ctx* with *style*, its *lines*
    # (content of a delimited block, or the lines of a paragraph) and its
    # *source*; *open* is its opening delimiter. Returns nil for a block
    # that shows nothing.
    private def styled(ctx : Context, style : String?, meta : Meta, lines : Array(String),
                       source : Array(String), open : String = "") : N?
      if style && ADMONITIONS.includes?(style.upcase) && ctx.in?(Context::Example, Context::Open, Context::Paragraph)
        return @builder.admonition(style.downcase, ctx.paragraph? ? [paragraph(lines, meta)] : nodes(lines))
      end
      kind = style if style && STYLES.includes?(style)
      kind ||= case ctx
               in .listing?   then meta.attributes["2"]? ? "source" : "listing"
               in .fenced?    then "source"
               in .literal?   then "literal"
               in .quote?     then "quote"
               in .paragraph? then style && PARAGRAPH_BLOCKS.includes?(style) ? style : "normal"
               in .example?   then "example"
               in .sidebar?   then "sidebar"
               in .pass?      then style.presence || "pass"
               in .open?      then style.presence || "open"
               in .comment?, .table?
                 return nil
               end
      case kind
      when "source"
        language = open.lchop("```").split(',').first.strip if ctx.fenced?
        language = meta.attributes["2"]? || meta.attributes["language"]? if language.nil? || language.empty?
        language ||= @cur.attributes["source-language"]?
        @builder.code(lines.join('\n'), language || "")
      when "listing", "literal"
        @builder.code(lines.join('\n'), "")
      when "quote"
        children = ctx.paragraph? || ctx.literal? ? [paragraph(lines, meta)] : nodes(lines)
        @builder.quote(children, attribution(meta))
      when "verse"
        @builder.quote([text(lines.join(" +\n"))], attribution(meta))
      when "comment"
        nil
      when "normal"
        paragraph(lines, meta)
      else
        hook(kind, "", meta, lines, source)
      end
    end

    # Returns the text of the paragraph *lines*.
    private def paragraph(lines : Array(String), meta : Meta) : N
      hard = meta.option?("hardbreaks") || @cur.attributes.has_key?("hardbreaks-option") ||
             @cur.attributes.has_key?("hardbreaks")
      text(lines.map(&.lstrip).join(hard ? " +\n" : "\n"))
    end

    # Returns the attribution of a quote: `— attribution, cite title`.
    private def attribution(meta : Meta) : N?
      parts = {meta.attributes["2"]? || meta.attributes["attribution"]?, meta.attributes["3"]? || meta.attributes["citetitle"]?}
      parts = parts.compact_map(&.presence)
      parts.empty? ? nil : text("— #{parts.join(", ")}")
    end

    # Returns the node `Builder#block` makes for the block *name*.
    private def hook(name : String, target : String, meta : Meta, content : Array(String), source : Array(String)) : N?
      b = Block(N).new(self, name, target, meta.attributes, meta.id, meta.roles, content, source)
      begin
        @builder.block(b)
      rescue
        raw(source)
      end
    end

    # Returns the node of the block macro *m*.
    private def block_macro(m : Regex::MatchData, meta : Meta, source : Array(String)) : N?
      name = m[1]
      attrlist(m[3], meta)
      if names = POSITIONAL[name]?
        names.each_with_index do |key, n|
          value = meta.attributes[(n + 1).to_s]?
          meta.attributes[key] ||= value if value
        end
      end
      hook(name, Inline.substitute(m[2], @cur.attributes), meta, [] of String, source)
    end

    # Adds *node*, if any, to *into*, in the title of *meta* if it has one.
    private def emit(into : Array(N), node : N?, meta : Meta) : Nil
      return unless node
      into << ((title = meta.title) ? @builder.titled(spans(title), node) : node)
    end

    # Returns the index of the line after the paragraph at *i*.
    private def paragraph_end(ls : Array(String), i : Int32) : Int32
      j = i + 1
      while j < ls.size
        l = ls[j]
        break if l.empty? || delimiter(l) || (l.starts_with?('[') && ATTRLIST.matches?(l))
        break if @list > 0 && (l == "+" || marker(l))
        j += 1
      end
      j
    end

    # Returns the list item marker of *line*, if it has one.
    private def marker(line : String) : Marker?
      return nil if line.empty? || BREAK.matches?(line)
      if m = UNORDERED.match(line)
        Marker.new(ListKind::Unordered, m[1], m[2], m[1])
      elsif m = ORDERED.match(line)
        mark = m[1]
        key = mark.starts_with?('.') ? mark : enumerator(mark)[0].to_s
        Marker.new(ListKind::Ordered, key, m[2], mark)
      elsif m = CALLOUT.match(line)
        Marker.new(ListKind::Callout, "<>", m[2], m[1])
      elsif !line.starts_with?("//") && (m = DESCRIBED.match(line))
        Marker.new(ListKind::Description, m[2], m[3]? || "", m[1])
      end
    end

    # Returns the numbering of the explicit marker *mark* (`3.`, `b.`,
    # `iv)`) and the number it shows.
    private def enumerator(mark : String) : {Enumerator, Int32}
      t = mark[0...-1]
      if n = t.to_i?
        {Enumerator::Arabic, n}
      elsif mark.ends_with?(')')
        value = 0
        t.downcase.each_char.with_index do |c, k|
          v = ROMAN[c]
          nxt = t[k + 1]?.try { |d| ROMAN[d.downcase]? } || 0
          value += v < nxt ? -v : v
        end
        {t[0].lowercase? ? Enumerator::LowerRoman : Enumerator::UpperRoman, value}
      else
        c = t[0]
        {c.lowercase? ? Enumerator::LowerAlpha : Enumerator::UpperAlpha, c.downcase.ord - 'a'.ord + 1}
      end
    end

    # Parses the list whose first item is *first*, at line *i*; returns its
    # node and the index of the line after it.
    private def list(ls : Array(String), i : Int32, first : Marker, meta : Meta) : {N, Int32}
      items = [] of N
      entries = [] of {N, Array(N)}
      tight = true
      j = i
      @list += 1
      @ancestors << first.key
      while j < ls.size && (mk = marker(ls[j])) && mk.key == first.key && mk.kind == first.kind
        blocks, j, attached = item(ls, j, mk)
        tight = false if attached
        if first.kind.description?
          entries << {text(mk.mark), blocks}
        else
          items << (blocks.size == 1 ? blocks.first : (blocks.empty? ? @builder.text([] of Span) : @builder.column(blocks, 1)))
        end
        k = DocUtil.scan(ls, j, &.empty?)
        j = k if k < ls.size && (n = marker(ls[k])) && n.key == first.key && n.kind == first.kind
      end
      @ancestors.pop
      @list -= 1
      {build(first, meta, items, entries, tight), j}
    end

    private def build(first : Marker, meta : Meta, items : Array(N), entries : Array({N, Array(N)}), tight : Bool) : N
      case first.kind
      in .description?
        @builder.definitions(entries)
      in .unordered?
        @builder.list(items, tight, false, 1, Enumerator::Arabic, Delimiter::Period)
      in .callout?
        @builder.list(items, tight, true, 1, Enumerator::Arabic, Delimiter::Period)
      in .ordered?
        mark = first.mark
        if mark.starts_with?('.')
          numbering, start = DEPTHS[Math.min(mark.size, DEPTHS.size) - 1], 1
        else
          numbering, start = enumerator(mark)
        end
        numbering = ENUMERATORS[meta.style]? || numbering if meta.style
        start = meta.attributes["start"]?.try(&.to_i?) || start
        delimiter = mark.ends_with?(')') ? Delimiter::Paren : Delimiter::Period
        @builder.list(items, tight, true, start, numbering, delimiter)
      end
    end

    # Parses the list item *mk* at line *i*; returns its blocks, the index
    # of the line after it and whether blocks are attached to it.
    private def item(ls : Array(String), i : Int32, mk : Marker) : {Array(N), Int32, Bool}
      lines = mk.text.empty? ? [] of String : [mk.text]
      j = i + 1
      if lines.empty? && mk.kind.description?
        k = DocUtil.scan(ls, j, &.empty?)
        j = k if k < ls.size && plain?(ls[k])
      end
      while j < ls.size && plain?(ls[j])
        lines << ls[j].strip unless comment?(ls[j])
        j += 1
      end
      blocks = [] of N
      blocks << item_text(lines, mk) unless lines.empty?
      attached = false
      while j < ls.size
        l = ls[j]
        if l == "+"
          j = block(ls, j + 1, blocks)
          attached = true
        elsif (n = marker(l)) && !@ancestors.includes?(n.key)
          j = block(ls, j, blocks)
        elsif l.starts_with?('[') && ATTRLIST.matches?(l) && (n = ls[j + 1]?.try { |x| marker(x) }) &&
              !@ancestors.includes?(n.key)
          j = block(ls, j, blocks)
        elsif l.empty?
          k = DocUtil.scan(ls, j, &.empty?)
          break if k >= ls.size
          n = marker(ls[k])
          if n && !@ancestors.includes?(n.key)
            j = k
          elsif !n && ls[k][0].whitespace?
            e = k
            while e < ls.size && !ls[e].empty? && (e == k || !marker(ls[e]))
              e += 1
            end
            blocks << @builder.code(dedent(ls[k...e]).join('\n'), "")
            attached = true
            j = e
          else
            break
          end
        else
          break
        end
      end
      {blocks, j, attached}
    end

    # Returns true when *line* continues the text of a list item.
    private def plain?(line : String) : Bool
      return false if line.empty? || line == "+" || delimiter(line) || marker(line)
      !(line.starts_with?('[') && ATTRLIST.matches?(line))
    end

    # Returns the text of a list item, checked or not for a checklist item.
    private def item_text(lines : Array(String), mk : Marker) : N
      raw = lines.join('\n')
      if mk.kind.unordered? && (m = CHECK.match(raw))
        sp = spans(m[2])
        prefix = m[1] == " " ? UNCHECKED : CHECKED
        if (f = sp.first?) && f.marks.none?
          sp[0] = Span.new(prefix + f.text)
        else
          sp.unshift(Span.new(prefix))
        end
        return @builder.text(sp)
      end
      text(raw)
    end

    # Returns the table of the delimited block opened by *open* with the
    # lines *content*.
    private def table(open : String, content : Array(String), meta : Meta) : N
      attrs = meta.attributes
      format = attrs["format"]? || (open[0] == ',' ? "csv" : open[0] == ':' ? "dsv" : "psv")
      sep = attrs["separator"]?.presence.try { |s| s == "\\t" ? "\t" : s }
      sep ||= case format
              when "csv" then ","
              when "tsv" then "\t"
              when "dsv" then ":"
              else            open[0].to_s
              end
      cols = columns(attrs["cols"]?)
      first = content.index { |l| !l.empty? }
      implicit = first == 0 && content[1]?.try(&.empty?) && !meta.option?("noheader")
      header = meta.option?("header") || !!implicit
      rows = if format == "psv"
               written = cells(content, sep)
               count = cols.try(&.size) || first_line(written)
               layout(written, count, cols, header)
             else
               records = format == "dsv" ? dsv(content, sep) : csv(content.join('\n'), sep[0]? || ',')
               count = cols.try(&.size) || records.first?.try(&.size) || 0
               records.map_with_index do |r, n|
                 r.map_with_index { |c, k| cell(c, nil, cols.try(&.[k]?), n == 0 && header) }
               end
             end
      count = rows.max_of? { |r| r.sum(&.colspan) } || 0 if count == 0
      @builder.table(count, header && !rows.empty?, rows)
    end

    # Returns the columns of the `cols` attribute *spec*.
    private def columns(spec : String?) : Array(Col)?
      return nil unless spec = spec.try(&.strip).presence
      return Array.new(spec.to_i) { Col.new } if spec =~ /^\d+$/
      cols = [] of Col
      spec.split(/[,;]/).each do |part|
        m = COLUMN.match(part.strip)
        n = m.try(&.[1]?).try(&.to_i) || 1
        col = Col.new(align(m.try(&.[2]?)), m.try(&.[4]?).try(&.[0]))
        n.times { cols << col }
      end
      cols
    end

    private def align(c : String?) : Align
      case c
      when "^" then Align::Center
      when ">" then Align::End
      else          Align::Start
      end
    end

    # Returns the cells of a table of separated values: each its spec, its
    # text and the index of the line its separator is on.
    private def cells(content : Array(String), sep : String) : Array(Written)
      cells = [] of Written
      spec = nil
      open = false
      buf = String::Builder.new
      line = 0
      cell_line = 0
      text = content.join('\n')
      reader = Char::Reader.new(text)
      while reader.has_next?
        c = reader.current_char
        if c == '\\' && at?(text, reader.pos + 1, sep)
          buf << sep
          sep.size.times { reader.next_char }
          reader.next_char
          next
        end
        if at?(text, reader.pos, sep)
          b = buf.to_s
          nl = b.rindex('\n')
          tail = nl ? b[nl + 1..] : b
          if (nl || !open) && (m = SPEC_LINE.match(tail))
            found, rest = m, nl ? b[0...nl] : ""
          elsif (m = SPEC_END.match(b)) && !m[0].strip.empty?
            found, rest = m, b[0...m.begin]
          else
            found, rest = nil, b
          end
          cells << Written.new(spec, rest.strip, cell_line) if open
          spec, open, cell_line = found, true, line
          buf = String::Builder.new
          sep.size.times { reader.next_char }
          next
        end
        line += 1 if c == '\n'
        buf << c
        reader.next_char
      end
      cells << Written.new(spec, buf.to_s.strip, cell_line) if open
      cells
    end

    # Returns true if *sep* is at byte *pos* of *text*.
    private def at?(text : String, pos : Int32, sep : String) : Bool
      pos + sep.bytesize <= text.bytesize && text.to_slice[pos, sep.bytesize] == sep.to_slice
    end

    # Returns the number of columns the cells on the first line span.
    private def first_line(cells : Array(Written)) : Int32
      return 0 if cells.empty?
      line = cells.first.line
      cells.take_while { |c| c.line == line }.sum do |c|
        s = c.spec
        next 1 unless s && (n = s[1]?)
        s[2] == "*" ? n.to_i : (n.starts_with?('.') ? 1 : n.split('.').first.to_i)
      end
    end

    # Returns the rows of *cells* laid out in *count* columns.
    private def layout(cells : Array(Written), count : Int32, cols : Array(Col)?, header : Bool) : Array(Array(Cell(N)))
      rows = [] of Array(Cell(N))
      return rows if count <= 0
      row = [] of Cell(N)
      carried = Array.new(count, 0)
      col = 0
      cells.each do |w|
        s = w.spec
        repeat, colspan, rowspan = 1, 1, 1
        if s && (n = s[1]?)
          if s[2] == "*"
            repeat = n.to_i
          else
            c, _, r = n.partition('.')
            colspan = c.to_i? || 1
            rowspan = r.to_i? || 1
          end
        end
        repeat.times do
          while col < count && carried[col] > 0
            col += 1
          end
          if col >= count
            rows << row
            row = [] of Cell(N)
            carried.map! { |x| x > 0 ? x - 1 : 0 }
            col = 0
            while col < count && carried[col] > 0
              col += 1
            end
          end
          node = cell(w.text, s, cols.try(&.[col]?), header && rows.empty?)
          row << Cell(N).new(node.node, colspan, rowspan, node.align)
          colspan.times { |k| carried[col + k] = rowspan if col + k < count }
          col += colspan
        end
      end
      rows << row unless row.empty?
      rows
    end

    # Returns the cell of *text* with its *spec*, in column *col*.
    private def cell(text : String, spec : Regex::MatchData?, col : Col?, head : Bool) : Cell(N)
      halign = spec.try(&.[3]?)
      style = spec.try(&.[5]?).try(&.[0]) || col.try(&.style)
      node = if head
               text(text.gsub('\n', ' '))
             elsif style == 'a'
               group(nodes(text.lines))
             elsif style == 'l'
               @builder.code(text, "")
             else
               paras = text.split(/\n[ \t]*\n/).map(&.strip).reject(&.empty?)
               paras.empty? ? @builder.text([] of Span) : group(paras.map { |p| text(p) })
             end
      Cell(N).new(node, align: halign ? align(halign) : (col.try(&.align) || Align::Start))
    end

    # Returns the records of comma separated *data*.
    private def csv(data : String, sep : Char) : Array(Array(String))
      records = [] of Array(String)
      record = [] of String
      field = String::Builder.new
      quoted = false
      reader = Char::Reader.new(data)
      while reader.has_next?
        c = reader.current_char
        if quoted
          if c == '"'
            if reader.peek_next_char == '"'
              field << '"'
              reader.next_char
            else
              quoted = false
            end
          else
            field << c
          end
        elsif c == '"' && field.bytesize == 0
          quoted = true
        elsif c == sep
          record << field.to_s.strip
          field = String::Builder.new
        elsif c == '\n'
          record << field.to_s.strip
          records << record unless record.size == 1 && record.first.empty?
          record = [] of String
          field = String::Builder.new
        else
          field << c
        end
        reader.next_char
      end
      record << field.to_s.strip
      records << record unless record.size == 1 && record.first.empty?
      records
    end

    # Returns the records of delimiter separated *content*.
    private def dsv(content : Array(String), sep : String) : Array(Array(String))
      content.reject(&.empty?).map do |l|
        l.gsub("\\#{sep}", "\u0000").split(sep).map(&.gsub('\u0000', sep).strip)
      end
    end

    private def spans(raw : String) : Array(Span)
      Inline.spans(raw, @cur.attributes)
    end

    private def comment?(line : String) : Bool
      line.starts_with?("//") && !line.starts_with?("///")
    end

    private def dedent(lines : Array(String)) : Array(String)
      n = lines.reject(&.blank?).min_of? { |l| l.size - l.lstrip.size } || 0
      lines.map { |l| l[Math.min(n, l.size)..] }
    end
  end
end
