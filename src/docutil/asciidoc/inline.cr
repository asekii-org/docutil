module DocUtil::AsciiDoc
  # Turns the inline AsciiDoc of a paragraph, title or table cell into
  # marked spans, as Asciidoctor reads it: constrained and unconstrained
  # quotes, roles, passthroughs, attribute references, character
  # replacements and entities, links, cross references, footnotes, inline
  # macros, index terms, anchors, escapes and hard line breaks.
  module Inline
    # Where the delimiters of a quote may sit: anywhere (`**b**`), at the
    # edges of a word (`*b*`), or around text without spaces (`^sup^`).
    private enum Fit
      Unconstrained
      Constrained
      Tight
    end

    # The quotes, each its delimiter, mark and fit, the characters that may
    # not come before a constrained one and those that may not follow it;
    # a double delimiter comes before its single one.
    private QUOTES = {
      {"**", Mark::Bold, Fit::Unconstrained, "", ""},
      {"*", Mark::Bold, Fit::Constrained, ";:}", ""},
      {"``", Mark::Code, Fit::Unconstrained, "", ""},
      {"`", Mark::Code, Fit::Constrained, ";:}\"'`", "\"'`"},
      {"__", Mark::Italic, Fit::Unconstrained, "", ""},
      {"_", Mark::Italic, Fit::Constrained, ";:}", ""},
      {"##", Mark::Highlight, Fit::Unconstrained, "", ""},
      {"#", Mark::Highlight, Fit::Constrained, "&;:}", ""},
      {"^", Mark::Super, Fit::Tight, "", ""},
      {"~", Mark::Sub, Fit::Tight, "", ""},
    }

    # The character replacements other than the em dash.
    private REPLACEMENTS = {
      {"(C)", "©"}, {"(R)", "®"}, {"(TM)", "™"}, {"...", "…"},
      {"->", "→"}, {"=>", "⇒"}, {"<-", "←"}, {"<=", "⇐"},
    }

    # The attributes every document has.
    private BUILTINS = {
      "empty" => "", "nbsp" => " ", "sp" => " ", "zwsp" => "​", "wj" => "⁠",
      "apos" => "'", "quot" => "\"", "lsquo" => "‘", "rsquo" => "’", "ldquo" => "“", "rdquo" => "”",
      "deg" => "°", "plus" => "+", "brvbar" => "¦", "vbar" => "|", "amp" => "&", "lt" => "<",
      "gt" => ">", "startsb" => "[", "endsb" => "]", "caret" => "^", "asterisk" => "*",
      "tilde" => "~", "backslash" => "\\", "backtick" => "`", "two-colons" => "::",
      "two-semicolons" => ";;", "cpp" => "C++",
    }

    # The named character references read in text.
    private ENTITIES = {
      "amp" => "&", "lt" => "<", "gt" => ">", "quot" => "\"", "apos" => "'", "nbsp" => " ",
      "copy" => "©", "reg" => "®", "trade" => "™", "mdash" => "—", "ndash" => "–", "hellip" => "…",
      "laquo" => "«", "raquo" => "»", "lsquo" => "‘", "rsquo" => "’", "ldquo" => "“", "rdquo" => "”",
      "sbquo" => "‚", "bdquo" => "„", "deg" => "°", "middot" => "·", "bull" => "•", "times" => "×",
      "divide" => "÷", "plusmn" => "±", "minus" => "−", "euro" => "€", "pound" => "£", "yen" => "¥",
      "cent" => "¢", "sect" => "§", "para" => "¶", "dagger" => "†", "Dagger" => "‡", "larr" => "←",
      "rarr" => "→", "uarr" => "↑", "darr" => "↓", "harr" => "↔", "lArr" => "⇐", "rArr" => "⇒",
      "hArr" => "⇔", "le" => "≤", "ge" => "≥", "ne" => "≠", "asymp" => "≈", "infin" => "∞",
      "check" => "✓", "zwsp" => "​", "thinsp" => " ", "ensp" => " ", "emsp" => " ",
      "shy" => "­", "iexcl" => "¡", "iquest" => "¿", "micro" => "µ", "frac12" => "½",
      "frac14" => "¼", "frac34" => "¾", "sup2" => "²", "sup3" => "³",
    }

    # The URL schemes of bare links.
    private SCHEMES = {"https://", "http://", "ftp://", "irc://", "mailto:"}

    # The inline macros, `name:target[text]`.
    private MACROS = {
      "link", "mailto", "xref", "footnote", "footnoteref", "kbd", "btn", "menu", "image", "icon",
      "pass", "anchor", "stem", "latexmath", "asciimath", "indexterm", "indexterm2",
    }

    # The characters a backslash escapes.
    private ESCAPABLE = "*_`#^~+{[<(-.='&\""

    # The marks of the inline macros that show their text in one mark.
    private MACRO_MARKS = {
      "kbd" => Mark::Code, "btn" => Mark::Bold, "stem" => Mark::Code,
      "latexmath" => Mark::Code, "asciimath" => Mark::Code,
    }

    private REFERENCE = /\\?\{([A-Za-z0-9_][A-Za-z0-9_-]*)\}/

    # Returns the spans of *raw*; *attributes* gives the values of
    # attribute references, and a reference to an attribute that is not
    # set shows as written. A line break is a space, or a line break after
    # ` +`.
    def self.spans(raw : String, attributes : Hash(String, String)? = nil) : Array(Span)
      merged = [] of Span
      Scanner.new(raw, attributes, Mark::None).run.each do |s|
        if (last = merged.last?) && last.marks == s.marks
          merged[-1] = Span.new(last.text + s.text, s.marks)
        else
          merged << s
        end
      end
      merged
    end

    # Returns the value of the attribute *name* in *attributes*, else of
    # the built-in attribute, or nil.
    protected def self.value(name : String, attributes : Hash(String, String)?) : String?
      name = name.downcase
      attributes.try(&.[name]?) || BUILTINS[name]?
    end

    # Returns *text* with its attribute references replaced by their
    # values; a reference to an attribute that is not set stays.
    protected def self.substitute(text : String, attributes : Hash(String, String)?) : String
      return text unless text.includes?('{')
      text.gsub(REFERENCE) do |ref, m|
        if ref.starts_with?('\\')
          ref[1..]
        else
          value(m[1], attributes) || ref
        end
      end
    end

    # Returns the entries of the attribute list *text* (`a, "b, c",
    # key=value`): each its name, nil for a positional one, and its value.
    protected def self.attrlist(text : String) : Array({String?, String})
      entries = [] of {String?, String}
      return entries if text.strip.empty?
      cs = text.chars
      i = 0
      loop do
        while cs[i]?.try(&.whitespace?)
          i += 1
        end
        name = nil
        j = i
        while (c = cs[j]?) && (c.alphanumeric? || c == '_' || c == '-')
          j += 1
        end
        k = j
        while cs[k]?.try(&.whitespace?)
          k += 1
        end
        if j > i && cs[k]? == '='
          name = cs[i...j].join.downcase
          i = k + 1
          while cs[i]?.try(&.whitespace?)
            i += 1
          end
        end
        value, i = attr_value(cs, i)
        entries << {name, value}
        while (c = cs[i]?) && c != ','
          i += 1
        end
        break if i >= cs.size
        i += 1
      end
      entries
    end

    # Returns the value of an attribute list at *i*, quoted or up to the
    # next comma, and the index after it.
    private def self.attr_value(cs : Array(Char), i : Int32) : {String, Int32}
      q = cs[i]?
      if q == '"' || q == '\''
        j = i + 1
        io = String::Builder.new
        while (c = cs[j]?) && c != q
          if c == '\\' && cs[j + 1]? == q
            j += 1
            c = q
          end
          io << c
          j += 1
        end
        return {io.to_s, j + 1} if cs[j]? == q
      end
      j = i
      while (c = cs[j]?) && c != ','
        j += 1
      end
      {cs[i...j].join.strip, j}
    end

    private class Scanner
      @cs : Array(Char)
      @spans = [] of Span
      @io = String::Builder.new
      @i = 0
      # Attribute references before this index are not read: the value
      # of a reference is not read for more references.
      @plain = 0

      def initialize(text : String, @attributes : Hash(String, String)?, @marks : Mark)
        @cs = text.chars
      end

      def run : Array(Span)
        while @i < @cs.size
          c = @cs[@i]
          next if special(c)
          @io << c
          @i += 1
        end
        flush
        @spans
      end

      # Reads the markup that starts here with *c*, if any; returns false
      # to read *c* as text.
      private def special(c : Char) : Bool
        case c
        when '\\'                    then escape
        when '+'                     then passthrough
        when '`'                     then literal || quote
        when '*', '_', '#', '^', '~' then quote
        when '"'                     then curved
        when '\''                    then curved || apostrophe
        when '['                     then anchor || role
        when '{'                     then attribute
        when '<'                     then xref || angled || replace
        when '('                     then index || replace
        when '-'                     then dash || replace
        when '.', '='                then replace
        when '&'                     then entity
        when ' '                     then hard_break
        when '\n'                    then step(" ")
        else
          c.ascii_letter? && (@i == 0 || !word?(@cs[@i - 1])) && (url || inline_macro)
        end
      end

      # Reads a backslash that escapes markup: a run of one markup
      # character, or the name of a macro or URL scheme.
      private def escape : Bool
        return false unless n = @cs[@i + 1]?
        if ESCAPABLE.includes?(n)
          j = @i + 1
          while @cs[j + 1]? == n
            j += 1
          end
          @io << @cs[@i + 1..j].join
          @i = j + 1
          true
        elsif n.ascii_letter? && (name = macro_name(@i + 1))
          @io << name
          @i += 1 + name.size
          true
        else
          false
        end
      end

      # Returns the name of the macro or URL scheme at *from*, if one is
      # there.
      private def macro_name(from : Int32) : String?
        j = from
        while (c = @cs[j]?) && (c.ascii_alphanumeric?)
          j += 1
        end
        return nil unless @cs[j]? == ':'
        name = @cs[from...j].join
        name if MACROS.includes?(name) || SCHEMES.any? { |s| at?(s, from) }
      end

      # Reads `+++text+++`, `++text++` and `+text+`.
      private def passthrough : Bool
        {"+++", "++"}.each do |d|
          next unless at?(d) && (j = find(d, @i + d.size))
          return piece(@cs[@i + d.size...j].join, Mark::None, @i = j + d.size)
        end
        return false unless boundary?(";:\\") && (j = closing('+', @i + 1, ""))
        piece(@cs[@i + 1...j].join, Mark::None, @i = j + 1)
      end

      # Reads `` `+literal+` ``.
      private def literal : Bool
        return false unless at?("`+") && boundary?(";:}\"'`") && (n = @cs[@i + 2]?) && !n.whitespace?
        return false unless j = find("+`", @i + 3)
        return false if (a = @cs[j + 2]?) && word?(a)
        piece(@cs[@i + 2...j].join, Mark::Code, @i = j + 2)
      end

      # Reads the quote at *from*, preceded by *roles* (`[.role]`) when
      # *from* is after them.
      private def quote(from : Int32 = @i, roles : String? = nil) : Bool
        QUOTES.each do |(delim, mark, fit, before, after)|
          next unless at?(delim, from)
          open = from + delim.size
          j = case fit
              in .unconstrained?
                find(delim, open + 1)
              in .constrained?
                next unless boundary?(before) && (n = @cs[open]?) && !n.whitespace?
                closing(delim[0], open + 1, after)
              in .tight?
                tight(delim[0], open)
              end
          next unless j
          nested(@cs[open...j].join, roles ? styled(mark, roles) : mark)
          @i = j + delim.size
          return true
        end
        false
      end

      # Returns *mark* with *roles* (`.line-through`, `.big`) applied: a
      # highlight with a role is plain, and `line-through` strikes.
      private def styled(mark : Mark, roles : String) : Mark
        names = roles.split('.', remove_empty: true).map(&.strip)
        mark = Mark::None if mark.highlight?
        names.includes?("line-through") ? mark | Mark::Struck : mark
      end

      # Reads `[.role]` before a quote.
      private def role : Bool
        j = @i + 1
        while (c = @cs[j]?) && c != ']' && c != '[' && c != '\n'
          j += 1
        end
        return false unless j > @i + 1 && @cs[j]? == ']'
        quote(j + 1, @cs[@i + 1...j].join)
      end

      # Reads ``"`double`"`` and ``'`single`'`` curved quotes.
      private def curved : Bool
        q = @cs[@i]
        return false unless @cs[@i + 1]? == '`' && boundary?(";:}") && (n = @cs[@i + 2]?) && !n.whitespace?
        close = "`#{q}"
        return false unless j = find(close, @i + 3)
        return false if (a = @cs[j + 2]?) && word?(a)
        open, shut = q == '"' ? {"“", "”"} : {"‘", "’"}
        text(open)
        nested(@cs[@i + 2...j].join, Mark::None)
        @i = j + 2
        text(shut)
      end

      # Reads an apostrophe between letters as `’`.
      private def apostrophe : Bool
        return false unless @i > 0 && @cs[@i - 1].alphanumeric? && @cs[@i + 1]?.try(&.letter?)
        @i += 1
        text("’")
      end

      # Reads `[[id]]`, an inline anchor that shows nothing, and
      # `[[[ref]]]`, a bibliography anchor shown as `[ref]`.
      private def anchor : Bool
        return false unless at?("[[")
        if at?("[[[") && (j = find("]]]", @i + 3))
          return piece("[#{@cs[@i + 3...j].join}]", Mark::None, @i = j + 3)
        end
        return false unless (j = find("]]", @i + 2)) && @cs[@i + 2...j].none?(&.whitespace?)
        @i = j + 2
        true
      end

      # Reads `{name}`: its value is read in place of the reference.
      private def attribute : Bool
        return false if @i < @plain
        j = @i + 1
        while (c = @cs[j]?) && (c.alphanumeric? || c == '_' || c == '-')
          j += 1
        end
        return false unless j > @i + 1 && @cs[j]? == '}'
        return false unless value = Inline.value(@cs[@i + 1...j].join, @attributes)
        @cs = @cs[0, @i] + value.chars + @cs[j + 1..]
        @plain = @i + value.size
        true
      end

      # Reads `<<id>>` and `<<id,text>>`.
      private def xref : Bool
        return false unless at?("<<") && (j = find(">>", @i + 2))
        content = @cs[@i + 2...j].join
        return false if content.empty? || content.includes?('\n')
        id, _, label = content.partition(',')
        return false if id.strip.empty?
        @i = j + 2
        label.strip.empty? ? piece(id.strip, Mark::Link) : nested(label.strip, Mark::Link)
      end

      # Reads `<https://example.org>`.
      private def angled : Bool
        return false unless SCHEMES.any? { |s| at?(s, @i + 1) } && (j = find(">", @i + 2))
        target = @cs[@i + 1...j]
        return false if target.any?(&.whitespace?)
        piece(target.join, Mark::Link, @i = j + 1)
      end

      # Reads `(((hidden, terms)))`, which show nothing, and
      # `((visible term))`.
      private def index : Bool
        if at?("(((") && (j = find(")))", @i + 3))
          @i = j + 3
          return true
        end
        return false unless at?("((") && (j = find("))", @i + 2))
        content = @cs[@i + 2...j].join
        @i = j + 2
        nested(content, Mark::None)
      end

      # Reads `--` between words or between spaces as an em dash.
      private def dash : Bool
        return false unless at?("--")
        prev = @i > 0 ? @cs[@i - 1] : nil
        nxt = @cs[@i + 2]?
        spaced = (prev.nil? || prev.whitespace?) && (nxt.nil? || nxt.whitespace?)
        return false unless spaced || (prev && nxt && word?(prev) && word?(nxt))
        @i += 2
        text("—")
      end

      private def replace : Bool
        REPLACEMENTS.each do |(from, to)|
          next unless at?(from)
          @i += from.size
          return text(to)
        end
        false
      end

      # Reads `&name;`, `&#123;` and `&#x1F;`.
      private def entity : Bool
        j = @i + 1
        while (c = @cs[j]?) && (c.ascii_alphanumeric? || c == '#')
          j += 1
        end
        return false unless @cs[j]? == ';' && j > @i + 1
        name = @cs[@i + 1...j].join
        char = if name.starts_with?("#x") || name.starts_with?("#X")
                 code(name[2..].to_i?(16))
               elsif name.starts_with?('#')
                 code(name[1..].to_i?)
               else
                 ENTITIES[name]?
               end
        return false unless char
        @i = j + 1
        text(char)
      end

      private def code(n : Int32?) : String?
        return nil unless n && 0 < n <= 0x10FFFF && !(0xD800..0xDFFF).includes?(n)
        n.chr.to_s
      end

      # Reads ` +` at the end of a line as a line break.
      private def hard_break : Bool
        return false unless at?(" +") && (@i + 2 == @cs.size || @cs[@i + 2] == '\n')
        @i += 3
        @i > @cs.size ? true : text("\n")
      end

      # Reads a bare URL, or one followed by its text in brackets.
      private def url : Bool
        return false unless scheme = SCHEMES.find { |s| at?(s) }
        k = @i + scheme.size
        j = k
        while (c = @cs[j]?) && !c.whitespace? && !"[]<".includes?(c)
          j += 1
        end
        target = @cs[@i...j].join
        if @cs[j]? == '[' && (close = bracket(j))
          label = link_text(@cs[j + 1...close].join)
          @i = close + 1
          return label.empty? ? piece(address(target), Mark::Link) : nested(label, Mark::Link)
        end
        while j > k && ",.?!)".includes?(@cs[j - 1])
          j -= 1
        end
        return false if j == k
        target = @cs[@i...j].join
        piece(address(target), Mark::Link, @i = j)
      end

      # Returns *target* without `mailto:`.
      private def address(target : String) : String
        target.lchop("mailto:")
      end

      # Reads an inline macro, `name:target[text]`.
      private def inline_macro : Bool
        return false unless (name = macro_name(@i)) && MACROS.includes?(name)
        k = @i + name.size + 1
        j = k
        while (c = @cs[j]?) && !c.whitespace? && c != '[' && c != ']'
          j += 1
        end
        return false unless @cs[j]? == '[' && (close = bracket(j))
        target = @cs[k...j].join
        content = unescape(@cs[j + 1...close].join)
        return false if target.empty? && name.in?("link", "mailto", "xref", "menu", "image", "icon")
        @i = close + 1
        show(name, target, content)
      end

      # Shows the macro *name* with *target* and the text in its brackets,
      # *content*.
      private def show(name : String, target : String, content : String) : Bool
        if mark = MACRO_MARKS[name]?
          return piece(content, mark)
        end
        case name
        when "link", "mailto"
          label = link_text(content)
          label.empty? ? piece(address(target), Mark::Link) : nested(label, Mark::Link)
        when "xref"
          label = link_text(content)
          label.empty? ? piece(target, Mark::Link) : nested(label, Mark::Link)
        when "footnote", "footnoteref"
          content.empty? ? piece(target, Mark::Note) : nested(content, Mark::Note)
        when "menu"
          items = content.split(content.includes?('>') ? '>' : ',').map(&.strip).reject(&.empty?)
          piece(([target] + items).join(" › "), Mark::Bold)
        when "image"
          alt = Inline.attrlist(content).find { |(n, _)| n.nil? || n == "alt" }.try(&.[1])
          piece(alt.presence || File.basename(target, File.extname(target)).tr("_-", "  "), Mark::None)
        when "icon"       then piece("[#{target}]", Mark::None)
        when "pass"       then piece(content, Mark::None)
        when "indexterm2" then nested(content, Mark::None)
        else                   true
        end
      end

      # Returns the text of a link from the text in its brackets: the
      # first entry of an attribute list, without the `^` that opens a new
      # window.
      private def link_text(content : String) : String
        label = content
        if content.includes?('=') || content.starts_with?('"')
          label = Inline.attrlist(content).find { |(n, _)| n.nil? }.try(&.[1]) || ""
        end
        label.rchop('^').strip
      end

      # Returns the index of the `]` that closes the `[` at *from*.
      private def bracket(from : Int32) : Int32?
        depth = 0
        j = from
        while c = @cs[j]?
          if c == '\\'
            j += 2
            next
          end
          depth += 1 if c == '['
          if c == ']'
            depth -= 1
            return j if depth == 0
          end
          j += 1
        end
      end

      private def unescape(content : String) : String
        content.includes?("\\]") ? content.gsub("\\]", "]") : content
      end

      # Returns the index of the closing *d* of a constrained quote from
      # *from*: after a character that is not a space, before one that is
      # no word character nor in *after*.
      private def closing(d : Char, from : Int32, after : String) : Int32?
        j = from
        while j < @cs.size
          if @cs[j] == d && !@cs[j - 1].whitespace?
            n = @cs[j + 1]?
            return j unless n && (word?(n) || after.includes?(n))
          end
          j += 1
        end
      end

      # Returns the index of the closing *d* of `^sup^` or `~sub~`, with
      # no space between.
      private def tight(d : Char, from : Int32) : Int32?
        j = from
        while (c = @cs[j]?) && !c.whitespace?
          return j if c == d && j > from
          j += 1
        end
      end

      # Returns the index of *s* from *from*.
      private def find(s : String, from : Int32) : Int32?
        j = from
        while j + s.size <= @cs.size
          return j if at?(s, j)
          j += 1
        end
      end

      # Returns true when a constrained quote may open here: at the start
      # or after a character that is no word character nor in *before*.
      private def boundary?(before : String) : Bool
        return true if @i == 0
        p = @cs[@i - 1]
        !word?(p) && !before.includes?(p)
      end

      private def word?(c : Char) : Bool
        c.alphanumeric? || c == '_'
      end

      private def at?(s : String, at : Int32 = @i) : Bool
        return false if at + s.size > @cs.size
        s.each_char_with_index { |c, n| return false unless @cs[at + n] == c }
        true
      end

      # Shows *content* with the markup in it, in *mark* added to these.
      private def nested(content : String, mark : Mark) : Bool
        flush
        @spans.concat(Scanner.new(content, @attributes, @marks | mark).run)
        true
      end

      private def piece(text : String, mark : Mark, _moved = nil) : Bool
        flush
        @spans << Span.new(text, @marks | mark) unless text.empty?
        true
      end

      # Reads the character here as *s*.
      private def step(s : String) : Bool
        @i += 1
        text(s)
      end

      private def text(s : String) : Bool
        @io << s
        true
      end

      private def flush : Nil
        return if @io.bytesize == 0
        @spans << Span.new(@io.to_s, @marks)
        @io = String::Builder.new
      end
    end
  end
end
