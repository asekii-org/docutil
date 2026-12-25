module DocUtil::Man
  class Parser(N) < BlockStream(N)
    # The mdoc(7) half of the parser: blocks, then the macros called
    # within a line.

    # Macros that mark the words after them, up to the next macro.
    private MDOC_MARKS = {
      "Nm" => Mark::Bold, "Fl" => Mark::Bold, "Cm" => Mark::Bold, "Sy" => Mark::Bold,
      "Ic" => Mark::Bold, "Cd" => Mark::Bold, "Ms" => Mark::Bold,
      "Ar" => Mark::Italic, "Em" => Mark::Italic, "Va" => Mark::Italic,
      "Pa" => Mark::Italic, "Fa" => Mark::Italic, "Ft" => Mark::Italic,
      "Vt" => Mark::Italic, "Ad" => Mark::Italic, "Sx" => Mark::Italic,
      "Li" => Mark::Code, "Ql" => Mark::Code, "Dv" => Mark::Code,
      "Ev" => Mark::Code, "Er" => Mark::Code,
      "Mt" => Mark::Link,
      "No" => Mark::None, "Tn" => Mark::None,
    }

    # The words of marking macros given no arguments.
    private MDOC_DEFAULTS = {"Ar" => "file ...", "Fl" => "-"}

    # Macros enclosing the rest of their line, and their delimiters.
    private ENCLOSURES = {
      "Op" => {"[", "]"}, "Bq" => {"[", "]"}, "Dq" => {"“", "”"},
      "Sq" => {"‘", "’"}, "Pq" => {"(", ")"}, "Brq" => {"{", "}"},
      "Aq" => {"⟨", "⟩"}, "Qq" => {"\"", "\""},
    }

    # Macros opening and closing an enclosure across lines.
    private OPENERS = {
      "Oo" => "[", "Bo" => "[", "Do" => "“", "So" => "‘", "Po" => "(",
      "Bro" => "{", "Ao" => "⟨", "Qo" => "\"",
    }
    private CLOSERS = {
      "Oc" => "]", "Bc" => "]", "Dc" => "”", "Sc" => "’", "Pc" => ")",
      "Brc" => "}", "Ac" => "⟩", "Qc" => "\"",
    }

    # Operating systems, with the words before and after their versions.
    private SYSTEMS = {
      "Bx" => {"", "BSD"}, "Ox" => {"OpenBSD ", ""}, "Nx" => {"NetBSD ", ""},
      "Fx" => {"FreeBSD ", ""}, "Dx" => {"DragonFly ", ""}, "Bsx" => {"BSD/OS ", ""},
    }

    # Versions of AT&T UNIX, for `At`.
    private AT_VERSIONS = {
      "v1" => "Version 1 AT&T UNIX", "v2" => "Version 2 AT&T UNIX",
      "v3" => "Version 3 AT&T UNIX", "v4" => "Version 4 AT&T UNIX",
      "v5" => "Version 5 AT&T UNIX", "v6" => "Version 6 AT&T UNIX",
      "v7" => "Version 7 AT&T UNIX", "32v" => "Version 32V AT&T UNIX",
      "III" => "AT&T System III UNIX", "V" => "AT&T System V UNIX",
      "V.1" => "AT&T System V Release 1 UNIX", "V.2" => "AT&T System V Release 2 UNIX",
      "V.3" => "AT&T System V Release 3 UNIX", "V.4" => "AT&T System V Release 4 UNIX",
    }

    # Standards, for `St`.
    private STANDARDS = {
      "-p1003.1-88"   => "IEEE Std 1003.1-1988 (“POSIX.1”)",
      "-p1003.1-90"   => "IEEE Std 1003.1-1990 (“POSIX.1”)",
      "-p1003.1-96"   => "ISO/IEC 9945-1:1996 (“POSIX.1”)",
      "-p1003.1-2001" => "IEEE Std 1003.1-2001 (“POSIX.1”)",
      "-p1003.1-2004" => "IEEE Std 1003.1-2004 (“POSIX.1”)",
      "-p1003.1-2008" => "IEEE Std 1003.1-2008 (“POSIX.1”)",
      "-p1003.1"      => "IEEE Std 1003.1 (“POSIX.1”)",
      "-p1003.1b"     => "IEEE Std 1003.1b (“POSIX.1b”)",
      "-p1003.1c-95"  => "IEEE Std 1003.1c-1995 (“POSIX.1c”)",
      "-p1003.2"      => "IEEE Std 1003.2 (“POSIX.2”)",
      "-p1003.2-92"   => "IEEE Std 1003.2-1992 (“POSIX.2”)",
      "-isoC"         => "ISO/IEC 9899:1990 (“ISO C90”)",
      "-isoC-90"      => "ISO/IEC 9899:1990 (“ISO C90”)",
      "-isoC-99"      => "ISO/IEC 9899:1999 (“ISO C99”)",
      "-isoC-2011"    => "ISO/IEC 9899:2011 (“ISO C11”)",
      "-ansiC"        => "ANSI X3.159-1989 (“ANSI C89”)",
      "-ansiC-89"     => "ANSI X3.159-1989 (“ANSI C89”)",
      "-ieee754"      => "IEEE Std 754-1985",
      "-iso8802-3"    => "ISO 8802-3: 1989",
      "-susv1"        => "Version 1 of the Single UNIX Specification (“SUSv1”)",
      "-susv2"        => "Version 2 of the Single UNIX Specification (“SUSv2”)",
      "-susv3"        => "Version 3 of the Single UNIX Specification (“SUSv3”)",
      "-susv4"        => "Version 4 of the Single UNIX Specification (“SUSv4”)",
      "-svid4"        => "System V Interface Definition, Fourth Edition (“SVID4”)",
      "-xpg3"         => "X/Open Portability Guide Issue 3 (“XPG3”)",
      "-xpg4"         => "X/Open Portability Guide Issue 4 (“XPG4”)",
      "-xpg4.2"       => "X/Open Portability Guide Issue 4, Version 2 (“XPG4.2”)",
      "-xsh5"         => "X/Open System Interfaces and Headers Issue 5 (“XSH5”)",
      "-xcurses4.2"   => "X/Open Curses Issue 4, Version 2 (“XCURSES4.2”)",
    }

    # Macros that may be called within a line.
    private CALLABLE = Set(String).new.tap do |s|
      s.concat(MDOC_MARKS.keys).concat(ENCLOSURES.keys).concat(OPENERS.keys)
      s.concat(CLOSERS.keys).concat(SYSTEMS.keys)
      s.concat({"Ns", "Pf", "Ap", "Xr", "Lk", "Fn", "St", "At", "Ux", "Eo", "Ec"})
    end

    # Macros of a line that join the paragraph around them.
    private MDOC_INLINE = Set(String).new.tap do |s|
      s.concat(CALLABLE).concat({"Nd", "An", "Lb", "In", "Fd", "Ex", "Rv", "Fo", "br", "ft"})
    end

    # Delimiters that close (no space before) and open (none after).
    private CLOSING = Set{".", ",", ":", ";", ")", "]", "?", "!"}
    private OPENING = Set{"(", "["}

    # Macros that end a paragraph, an `.It` body and a `.Bd` display.
    private MDOC_BREAKS = Set{"Pp", "Lp", "sp", "PP", "P", "LP"}
    private IT_STOPS    = Set{"It", "El", "Sh", "Ss"}
    private BD_STOPS    = Set{"Ed", "Sh", "Ss"}

    # `.Bl` types and the lists they make.
    private BULLET_LISTS = Set{"-bullet", "-dash", "-hyphen", "-item"}
    private TAG_LISTS    = Set{"-tag", "-hang", "-ohang", "-inset", "-diag"}

    # `.Bf` fonts.
    private BF_FONTS = {
      "-emphasis" => Mark::Italic, "Em" => Mark::Italic,
      "-literal" => Mark::Code, "Li" => Mark::Code,
      "-symbolic" => Mark::Bold, "Sy" => Mark::Bold,
    }

    # `.Rs` reference parts, in the order shown, with their marks.
    private REFERENCE = {
      "%A" => Mark::None, "%T" => Mark::None, "%B" => Mark::Italic,
      "%J" => Mark::Italic, "%R" => Mark::None, "%I" => Mark::None,
      "%V" => Mark::None, "%N" => Mark::None, "%P" => Mark::None,
      "%Q" => Mark::None, "%C" => Mark::None, "%D" => Mark::None,
      "%O" => Mark::None, "%U" => Mark::Link,
    }

    # The words of an mdoc(7) line as they are shown: spaces between them
    # unless a delimiter or `Ns` says otherwise.
    private class Words
      getter spans = [] of Span
      @tight = true

      def initialize(@spacing : Bool, @font : Mark)
      end

      # Adds roff text *raw* in *marks*, after a space.
      def word(raw : String, marks : Mark = Mark::None) : Nil
        space
        Inline.spans(raw).each { |s| put(s.text, s.marks | marks) }
      end

      # Adds *text* in *marks*, after a space.
      def plain(text : String, marks : Mark = Mark::None) : Nil
        space
        put(text, marks)
      end

      # Adds *text* without a space before it.
      def close(text : String) : Nil
        put(text, Mark::None)
      end

      # Adds *text* without a space after it.
      def open(text : String) : Nil
        space
        put(text, Mark::None)
        @tight = true
      end

      # Joins what comes next to the text before.
      def glue : Nil
        @tight = true
      end

      private def space : Nil
        @spans << Span.new(" ", @font) if @spacing && !@tight
      end

      private def put(text : String, marks : Mark) : Nil
        @spans << Span.new(text, marks | @font)
        @tight = false
      end
    end

    private def mdoc_blocks(stops : Set(String)) : Array(N)
      nodes = [] of N
      while n = mdoc_block(stops)
        nodes << n
      end
      nodes
    end

    private def mdoc_block(stops : Set(String)) : N?
      para = Para.new
      while tok = peek
        unless name = tok.name
          take
          if tok.text.blank?
            if n = node(para)
              return n
            end
            para = Para.new
          elsif @cur.font.none?
            para.break if tok.text.starts_with?(' ')
            para.raw(tok.text.lstrip)
          else
            para.spans(marked(tok.text.lstrip, @cur.font))
          end
          next
        end
        break if stops.includes?(name)
        if MDOC_INLINE.includes?(name)
          take
          mdoc_inline(name, tok, para)
          next
        end
        unless MDOC_BREAKS.includes?(name) || name.in?("Bf", "Ef", "Sm", "Bk", "Ek")
          if n = node(para)
            return n
          end
          para = Para.new
        end
        take
        if n = mdoc_macro(name, tok, para)
          return n
        end
        if MDOC_BREAKS.includes?(name) && (n = node(para))
          return n
        end
        para = Para.new if MDOC_BREAKS.includes?(name)
      end
      node(para)
    end

    # Reads the line macro *tok*, *name*, into *para*.
    private def mdoc_inline(name : String, tok : Token, para : Para) : Nil
      case name
      when "br" then para.break
      when "ft"
        f = tok.words.first?.try(&.text) || "P"
        para.raw(f.size == 1 ? "\\f#{f}" : "\\f[#{f}]", glue: true)
      when "Fo"
        args = [] of String
        while (n = peek) && n.name.in?("Fa", "Fc")
          take
          break if n.name == "Fc"
          args << n.args.join(' ')
        end
        ws = words
        function(tok.args.first? || "", args, ws)
        para.spans(ws.spans)
      else
        ws = words
        i = mdoc_macro_words(name, tok.words, 0, tok.words.size, ws)
        phrase(tok.words, i, tok.words.size, ws)
        para.spans(ws.spans, glue: ws.spans.first?.try { |s| CLOSING.includes?(s.text) } || false)
      end
    end

    # Returns the words of a line.
    private def words : Words
      Words.new(@cur.spacing?, @cur.font)
    end

    # Returns the spans of the words *words* of a line.
    private def phrase(words : Array(Word)) : Array(Span)
      ws = self.words
      phrase(words, 0, words.size, ws)
      ws.spans
    end

    # Reads *words* from *i* to *stop* into *ws*; returns *stop*.
    private def phrase(words : Array(Word), i : Int32, stop : Int32, ws : Words) : Int32
      while i < stop
        w = words[i]
        if callable?(w)
          i = mdoc_macro_words(w.text, words, i + 1, stop, ws)
        else
          delimiter(w, ws)
          i += 1
        end
      end
      stop
    end

    private def callable?(w : Word) : Bool
      !w.quoted && CALLABLE.includes?(w.text)
    end

    private def closing?(w : Word) : Bool
      !w.quoted && CLOSING.includes?(w.text)
    end

    # Adds the plain word *w*, maybe a delimiter, to *ws*.
    private def delimiter(w : Word, ws : Words, marks : Mark = Mark::None) : Nil
      if closing?(w)
        ws.close(w.text)
      elsif !w.quoted && OPENING.includes?(w.text)
        ws.open(w.text)
      else
        ws.word(w.text, marks)
      end
    end

    # Reads the macro *name* called with *words* from *i* to *stop* into
    # *ws*; returns the index of the first word it leaves.
    private def mdoc_macro_words(name : String, words : Array(Word), i : Int32, stop : Int32, ws : Words) : Int32
      if mark = MDOC_MARKS[name]?
        return marking(name, mark, words, i, stop, ws)
      end
      if pair = ENCLOSURES[name]?
        last = stop
        while last > i && closing?(words[last - 1])
          last -= 1
        end
        ws.open(pair[0])
        phrase(words, i, last, ws)
        ws.close(pair[1])
        return phrase(words, last, stop, ws)
      end
      if open = OPENERS[name]?
        ws.open(open)
        return i
      end
      if close = CLOSERS[name]?
        ws.close(close)
        return i
      end
      if system = SYSTEMS[name]?
        version = argument(words, i, stop)
        i += 1 if version
        ws.plain((version ? "#{system[0]}#{plain(version)}#{system[1]}" : system[0] + system[1]).strip)
        return i
      end
      case name
      when "Ns" then ws.glue
      when "Ap"
        ws.close("'")
        ws.glue
      when "Pf"
        if i < stop && !callable?(words[i])
          ws.word(words[i].text)
          i += 1
        end
        ws.glue
      when "Eo"
        if (w = argument(words, i, stop))
          ws.open(plain(w))
          i += 1
        end
      when "Ec"
        if (w = argument(words, i, stop))
          ws.close(plain(w))
          i += 1
        end
      when "Xr"
        if topic = argument(words, i, stop)
          i += 1
          if section = argument(words, i, stop)
            i += 1
            topic = "#{topic}(#{section})"
          end
          ws.word(topic, Mark::Link)
        end
      when "Lk"
        if url = argument(words, i, stop)
          i += 1
          label = [] of String
          while (w = argument(words, i, stop))
            label << w
            i += 1
          end
          ws.word(label.empty? ? url : label.join(' '), Mark::Link)
        end
      when "Fn"
        if fn = argument(words, i, stop)
          i += 1
          args = [] of String
          while (w = argument(words, i, stop))
            args << w
            i += 1
          end
          function(fn, args, ws)
        end
      when "St"
        if w = argument(words, i, stop)
          ws.plain(STANDARDS[w]? || plain(w))
          i += 1
        end
      when "At"
        if (w = argument(words, i, stop)) && (version = AT_VERSIONS[w]?)
          ws.plain(version)
          i += 1
        else
          ws.plain("AT&T UNIX")
        end
      when "Ux" then ws.plain("UNIX")
      when "Nd"
        ws.plain("—")
        return phrase(words, i, stop, ws)
      when "An"
        i += 1 if (w = argument(words, i, stop)) && w.in?("-split", "-nosplit")
        return phrase(words, i, stop, ws)
      when "Lb"
        if w = argument(words, i, stop)
          ws.plain("library “#{plain(w)}”")
          i += 1
        end
      when "In"
        if w = argument(words, i, stop)
          ws.plain("#include <#{plain(w)}>", Mark::Bold)
          i += 1
        end
      when "Fd"
        ws.plain(plain(words[i...stop].join(' ', &.text)), Mark::Bold) if i < stop
        return stop
      when "Ex"
        exit_status(words[i...stop].map(&.text), ws)
        return stop
      when "Rv"
        return_value(words[i...stop].map(&.text), ws)
        return stop
      else
        return phrase(words, i, stop, ws)
      end
      i
    end

    # Returns the text of the word at *i* when it is an argument: no
    # macro, no delimiter, before *stop*.
    private def argument(words : Array(Word), i : Int32, stop : Int32) : String?
      return nil unless i < stop
      w = words[i]
      return nil if callable?(w) || closing?(w)
      w.text
    end

    # Reads the words of the marking macro *name* into *ws* in *mark*.
    private def marking(name : String, mark : Mark, words : Array(Word), i : Int32, stop : Int32, ws : Words) : Int32
      given = false
      while i < stop && !callable?(words[i])
        w = words[i]
        if closing?(w) || (!w.quoted && OPENING.includes?(w.text))
          default(name, mark, ws) if !given && closing?(w)
          given = true if closing?(w)
          delimiter(w, ws)
        else
          @cur.name = w.text if name == "Nm" && @cur.name.empty?
          ws.word(name == "Fl" ? "-#{w.text}" : w.text, mark)
          given = true
        end
        i += 1
      end
      unless given
        default(name, mark, ws)
        # `Fl Fl x` shows `--x`.
        ws.glue if name == "Fl" && i < stop && words[i].text == "Fl" && !words[i].quoted
      end
      i
    end

    # Adds the words of the marking macro *name* given no arguments.
    private def default(name : String, mark : Mark, ws : Words) : Nil
      if name == "Nm"
        ws.word(@cur.name, mark) unless @cur.name.empty?
      elsif text = MDOC_DEFAULTS[name]?
        ws.plain(text, mark)
      end
    end

    # Adds the function *fn* with *args* to *ws*.
    private def function(fn : String, args : Array(String), ws : Words) : Nil
      ws.word(fn, Mark::Bold)
      ws.close("(")
      args.each_with_index do |a, k|
        ws.close(", ") if k > 0
        ws.glue
        ws.word(a, Mark::Italic)
      end
      ws.close(")")
    end

    # Returns *names* joined with commas and "and", in *mark*, each after
    # *suffix*.
    private def names(names : Array(String), mark : Mark, suffix : String, ws : Words) : Nil
      names.each_with_index do |n, k|
        if k > 0
          ws.close(names.size > 2 ? "," : "")
          ws.plain("and") if k == names.size - 1
        end
        ws.word(n + suffix, mark)
      end
    end

    # Adds the standard `.Ex -std` sentence to *ws*.
    private def exit_status(args : Array(String), ws : Words) : Nil
      list = args.reject("-std")
      list = [@cur.name] if list.empty?
      ws.plain("The")
      names(list, Mark::Bold, "", ws)
      ws.plain(list.size == 1 ? "utility exits" : "utilities exit")
      ws.plain("0 on success, and >0 if an error occurs.")
    end

    # Adds the standard `.Rv -std` sentence to *ws*.
    private def return_value(args : Array(String), ws : Words) : Nil
      list = args.reject("-std")
      list = [@cur.name] if list.empty?
      ws.plain("The")
      names(list, Mark::Bold, "()", ws)
      ws.plain(list.size == 1 ? "function returns" : "functions return")
      ws.plain("the value 0 if successful; otherwise the value -1 is returned and the global variable")
      ws.plain("errno", Mark::Italic)
      ws.plain("is set to indicate the error.")
    end

    # Returns the spans of an `.Rs` reference, up to `.Re`, taken.
    private def reference : Array(Span)
      parts = Hash(String, Array(String)).new { |h, k| h[k] = [] of String }
      while (n = peek) && (name = n.name) && name != "Re"
        break unless REFERENCE.has_key?(name)
        take
        parts[name] << n.args.join(' ')
      end
      take if peek.try(&.name) == "Re"
      ws = words
      first = true
      REFERENCE.each do |key, mark|
        next unless values = parts[key]?
        ws.close(",") unless first
        first = false
        if key == "%A"
          names(values, mark, "", ws)
        elsif key == "%T"
          ws.open("“")
          ws.word(values.join(' '))
          ws.close("”")
        else
          ws.word(values.join(' '), mark)
        end
      end
      ws.close(".") unless first
      ws.spans
    end

    # Returns the block of the mdoc(7) macro *name*, *tok*, taken.
    private def mdoc_macro(name : String, tok : Token, para : Para) : N?
      case name
      when "Dd", "Dt", "Os" then header(tok)
      when "Sh", "Ss"
        spans = tidy(phrase(tok.words))
        @builder.heading(name == "Sh" ? 1 : 2, spans)
      when "Bl" then mdoc_list(tok)
      when "Rs"
        spans = tidy(reference)
        spans.empty? ? nil : @builder.text(spans)
      when "Bd" then display(tok)
      when "D1"
        @builder.quote([@builder.text(tidy(phrase(tok.words)))], nil)
      when "Dl"
        @builder.code(plain(tok.words.join(' ', &.text)), "")
      when "Bf"
        @cur.font = BF_FONTS[tok.args.first? || ""]? || Mark::None
        nil
      when "Ef"
        @cur.font = Mark::None
        nil
      when "Sm"
        arg = tok.args.first?
        @cur.spacing = arg ? arg != "off" : !@cur.spacing?
        nil
      when "TS" then tbl
      when "Pp", "Lp", "sp", "PP", "P", "LP", "El", "Ed", "It", "Bk", "Ek", "Re"
      else
        @builder.macro(Macro.new(name, tok.args))
      end
    end

    # Returns the meta block of `.Dd`, `.Dt` and `.Os` from *first*.
    private def header(first : Token) : N?
      date = title = section = arch = os = nil
      tok = first
      loop do
        args = tok.args.map { |a| plain(a) }
        case tok.name
        when "Dd" then date = args.join(' ').lchop("$Mdocdate:").rchop("$").strip
        when "Dt"
          title, section, arch = args[0]?, args[1]?, args[2]?
        when "Os" then os = args.join(' ')
        end
        break unless (n = peek) && n.name.in?("Dd", "Dt", "Os")
        tok = take
      end
      entries = [] of {String, String}
      {"date" => date, "title" => title, "section" => section, "arch" => arch, "os" => os}.each do |k, v|
        entries << {k, v} if v && !v.empty?
      end
      @builder.meta(entries)
    end

    # Returns the list of a `.Bl` from *tok* to its `.El`, taken.
    private def mdoc_list(tok : Token) : N?
      args = tok.args
      type = args.find { |a| BULLET_LISTS.includes?(a) || TAG_LISTS.includes?(a) || a.in?("-enum", "-column") } || "-tag"
      tight = args.includes?("-compact")
      return columns(args) if type == "-column"
      items = [] of {Array(Span), Array(N)}
      while (n = peek) && n.name == "It"
        take
        items << {tidy(phrase(n.words)), mdoc_blocks(IT_STOPS)}
      end
      take if peek.try(&.name) == "El"
      if TAG_LISTS.includes?(type)
        @builder.definitions(items.map { |(head, body)| {@builder.text(head), body} })
      else
        @builder.list(items.map { |(_, body)| group(body) }, tight, type == "-enum", 1, Enumerator::Arabic, Delimiter::Period)
      end
    end

    # Returns the table of a `.Bl -column` list, its rows the `.It` lines
    # with cells apart by `Ta` or tabs.
    private def columns(args : Array(String)) : N?
      rows = [] of Array(Cell(N))
      while (n = peek) && n.name == "It"
        take
        cells = [] of Array(Word)
        n.text.split('\t').each do |part|
          cells << [] of Word
          Roff.words(part).each do |w|
            if !w.quoted && w.text == "Ta"
              cells << [] of Word
            else
              cells.last << w
            end
          end
        end
        rows << cells.map { |c| Cell(N).new(@builder.text(tidy(phrase(c)))) }
        mdoc_blocks(IT_STOPS).each { |b| rows.last << Cell(N).new(b) }
      end
      take if peek.try(&.name) == "El"
      return nil if rows.empty?
      width = rows.max_of(&.size)
      rows.each do |row|
        while row.size < width
          row << Cell(N).new(@builder.text([] of Span))
        end
      end
      @builder.table(width, false, rows)
    end

    # Returns the display of a `.Bd` from *tok* to its `.Ed`, taken.
    private def display(tok : Token) : N?
      args = tok.args
      if args.includes?("-literal") || args.includes?("-unfilled")
        lines = [] of String
        while (n = peek) && n.name != "Ed"
          take
          if n.name.nil?
            lines << plain(n.text)
          elsif n.name.in?("sp", "Pp")
            lines << ""
          elsif CALLABLE.includes?(n.name)
            lines << phrase([Word.new(n.name.to_s, false)] + n.words).join(&.text)
          end
        end
        take if peek
        return code(lines)
      end
      children = mdoc_blocks(BD_STOPS)
      take if peek.try(&.name) == "Ed"
      children.empty? ? nil : @builder.quote(children, nil)
    end
  end
end
