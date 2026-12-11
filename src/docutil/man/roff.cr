module DocUtil::Man
  # A word of a request or macro line: its text as written, without the
  # quotes around it, and whether it was quoted.
  private record Word, text : String, quoted : Bool

  # The roff state that carries from one line to the next: strings,
  # number registers, defined macros and the pending results of `.ie`.
  # `Roff` copies a state before it changes it, so the state a token keeps
  # stays as it was after that token.
  private class RoffState
    getter strings : Hash(String, String)
    getter registers : Hash(String, Int32)
    getter macros : Set(String)
    getter el : Array(Bool)

    def initialize(@strings = {} of String => String, @registers = {".g" => 1, ".T" => 0},
                   @macros = Set(String).new, @el = [] of Bool)
    end

    def copy : RoffState
      RoffState.new(@strings.dup, @registers.dup, @macros.dup, @el.dup)
    end
  end

  # A line of a page once roff requests are done: a text line (`name`
  # nil, `text` the line) or a request or macro call (`text` its
  # arguments as written). *last* is the index of the line after it and
  # *state* the roff state after it; a token from a file read by `.so`
  # is no *point* to resume parsing from.
  private class Token
    getter name : String?
    getter words : Array(Word)
    getter text : String
    getter last : Int32
    getter? point : Bool
    getter state : RoffState

    def initialize(@name : String?, @words : Array(Word), @text : String, @last : Int32, @point : Bool,
                   @state : RoffState)
    end

    def args : Array(String)
      @words.map(&.text)
    end
  end

  # Reads roff lines into tokens: strips comments, interpolates strings
  # and registers, runs conditionals, defines strings and registers,
  # skips macro definitions and ignored blocks, reads files with `.so`
  # and drops the requests that only change the layout.
  private class Roff
    # Requests that change only the layout, or nothing on a terminal.
    IGNORED = Set{
      "ad", "na", "hy", "nh", "ll", "ta", "PD", "DT", "UC", "AT", "hw", "tr", "cs", "ss", "fam",
      "lf", "pc", "ce", "ne", "in", "ti", "ps", "vs", "ev", "ns", "rs", "bp", "tm", "tm1", "tmc",
      "ec", "eo", "cc", "c2", "lt", "pl", "po", "mk", "rt", "ch", "wh", "it", "itc", "nm", "nn",
      "ul", "cu", "uf", "fl", "ab", "ex", "hc", "hla", "hlm", "hym", "hys", "kern", "lg", "ls",
      "mc", "pm", "rn", "als", "aln", "chop", "substring", "length", "char", "fchar", "schar",
      "rchar", "fspecial", "special", "ftr", "cp", "do", "warn", "pso", "mso", "sy", "open",
      "opena", "close", "write", "writem", "nroff", "troff", "shc", "sizes", "vpt", "fp", "fzoom",
      "pev", "pnr", "ptr", "pvs", "rj", "sv", "os", "di", "da", "box", "boxa", "lc", "fc", "em",
      "blm", "lsm", "nx", "rd", "return", "shift", "while", "break", "continue", "linetabs",
      "cflags", "hcode", "hpf", "hpfa", "hpfcode", "brp", "spreadwarn", "defcolor", "gcolor",
      "fcolor", "kern", "bd", "uf", "Dt-",
    }

    # The lines of a page or of a file read with `.so`, with the index of
    # the next one.
    private class Source
      getter pos = 0

      def initialize(@lines : Array(String))
      end

      # Returns the next line, joined with the lines an escaped line break
      # continues it with.
      def next : String?
        return nil unless line = @lines[@pos]?
        @pos += 1
        while continued?(line)
          line = line[0...-1]
          break unless n = @lines[@pos]?
          line += n
          @pos += 1
        end
        line
      end

      private def continued?(line : String) : Bool
        n = 0
        i = line.bytesize - 1
        while i >= 0 && line.byte_at(i) == '\\'.ord
          n += 1
          i -= 1
        end
        n.odd?
      end
    end

    getter state : RoffState
    @tokens = [] of Token

    def initialize(@state : RoffState, @read : String -> Array(String)?)
    end

    # Returns the tokens of *lines*.
    def run(lines : Array(String)) : Array(Token)
      source(Source.new(lines), 0, nil)
      @tokens
    end

    # Splits *args* into words: by spaces and tabs, but not inside quotes
    # (where `""` is a quote) or after a backslash.
    def self.words(args : String) : Array(Word)
      words = [] of Word
      r = Char::Reader.new(args)
      while r.has_next?
        c = r.current_char
        if c == ' ' || c == '\t'
          r.next_char
          next
        end
        quoted = c == '"'
        r.next_char if quoted
        text = String.build do |io|
          while r.has_next?
            c = r.current_char
            if quoted && c == '"'
              r.next_char
              break unless r.has_next? && r.current_char == '"'
              io << '"'
            elsif !quoted && (c == ' ' || c == '\t')
              break
            elsif c == '\\'
              io << c
              r.next_char
              io << r.current_char if r.has_next?
            else
              io << c
            end
            r.next_char if r.has_next?
          end
        end
        words << Word.new(text, quoted)
      end
      words
    end

    private def source(src : Source, depth : Int32, at : Int32?) : Nil
      while line = src.next
        handle(line, src, depth, at)
      end
    end

    # Reads *line*, read from *src*; *at* is the line after the `.so`
    # request reading *src*, if one did.
    private def handle(line : String, src : Source, depth : Int32, at : Int32?) : Nil
      blank = line.blank?
      line = interpolate(uncomment(line))
      if line.starts_with?('.') || line.starts_with?('\'')
        request(line, src, depth, at)
      else
        text = unbrace(line)
        emit(nil, [] of Word, text.rstrip, src, at) unless text.blank? && !blank
      end
    end

    private def request(line : String, src : Source, depth : Int32, at : Int32?) : Nil
      rest = line[1..].lstrip(" \t")
      n = 0
      while n < rest.size && !rest[n].whitespace? && rest[n] != '\\'
        n += 1
      end
      name = rest[0, n]
      args = rest[n..].lstrip(" \t")
      return if name.empty?
      case name
      when "if" then condition(args, src, depth, at, false)
      when "ie" then condition(args, src, depth, at, true)
      when "el"
        ok = false
        change { |s| ok = s.el.pop? || false }
        branch(args, ok, src, depth, at)
      when "ds", "ds1", "as", "as1" then define(args, name.starts_with?('a'))
      when "nr"                     then register(args)
      when "rr"                     then (w = first(args)) && change(&.registers.delete(w))
      when "rm"
        if w = first(args)
          change do |s|
            s.strings.delete(w)
            s.macros.delete(w)
          end
        end
      when "de", "de1", "dei", "dei1", "am", "am1", "ami", "ami1"
        ws = Roff.words(args)
        if w = ws.first?
          change(&.macros.add(w.text))
        end
        skip(src, ws[1]?.try(&.text) || ".")
      when "ig"  then skip(src, first(args) || ".")
      when "so"  then read_file(first(args), depth, at || src.pos)
      when "nop" then emit(nil, [] of Word, unbrace(args), src, at)
      else
        return if IGNORED.includes?(name)
        args = unbrace(args)
        emit(name, Roff.words(args), args, src, at)
      end
    end

    private def emit(name : String?, words : Array(Word), text : String, src : Source, at : Int32?) : Nil
      @tokens << Token.new(name, words, text, at || src.pos, at.nil?, @state)
    end

    # Changes a copy of the state, so that tokens keep the state they saw.
    private def change(& : RoffState ->) : Nil
      @state = @state.copy
      yield @state
    end

    private def first(args : String) : String?
      Roff.words(args).first?.try(&.text)
    end

    private def condition(args : String, src : Source, depth : Int32, at : Int32?, ie : Bool) : Nil
      ok, k = test(args)
      change(&.el.push(!ok)) if ie
      branch(args[k..].lstrip(" \t"), ok, src, depth, at)
    end

    # Reads *body* when *ok*; otherwise skips it, with the lines up to the
    # `\}` closing the `\{` it opens.
    private def branch(body : String, ok : Bool, src : Source, depth : Int32, at : Int32?) : Nil
      if ok
        while body.starts_with?("\\{")
          body = body[2..].lstrip(" \t")
        end
        handle(body, src, depth, at) unless body.empty?
      else
        open = braces(body)
        while open > 0 && (l = src.next)
          open += braces(l)
        end
      end
    end

    # Returns the result of the condition at the start of *s* and the
    # index after it.
    private def test(s : String) : {Bool, Int32}
      i = 0
      while s[i]?.try(&.whitespace?)
        i += 1
      end
      negate = false
      while s[i]? == '!'
        negate = !negate
        i += 1
      end
      c = s[i]?
      ok = false
      case c
      when nil
      when 'n', 'o', 'h'
        ok = true
        i += 1
      when 't', 'e', 'v'
        i += 1
      when 'd', 'r', 'm', 'c', 'F', 'S'
        if (n = s[i + 1]?) && n.whitespace?
          j = i + 1
          while s[j]?.try(&.whitespace?)
            j += 1
          end
          k = j
          while (ch = s[k]?) && !ch.whitespace?
            k += 1
          end
          w = s[j...k]
          ok = case c
               when 'd' then @state.strings.has_key?(w) || @state.macros.includes?(w)
               when 'r' then @state.registers.has_key?(w)
               else          false
               end
          i = k
        else
          v, i = expr(s, i)
          ok = v > 0
        end
      else
        if c.ascii_number? || c.in?('(', '+', '-', '.', '|')
          v, i = expr(s, i)
          ok = v > 0
        elsif !c.alphanumeric?
          a_end = s.index(c, i + 1) || s.size
          b_end = s.index(c, a_end + 1) || s.size
          ok = s[i + 1...a_end] == s[a_end + 1...b_end]?
          i = Math.min(b_end + 1, s.size)
        else
          i += 1
        end
      end
      {ok != negate, i}
    end

    # Evaluates the numeric expression at *i* of *s*, left to right as
    # roff does; returns its value and the index after it.
    private def expr(s : String, i : Int32) : {Int32, Int32}
      v, i = term(s, i)
      loop do
        op = {"<=", ">=", "==", "!=", "<>", "<?", ">?"}.find { |o| s[i, 2]? == o }
        op ||= (c = s[i]?) && c.in?('+', '-', '*', '/', '%', '<', '>', '=', '&', ':') ? c.to_s : nil
        break unless op
        w, i = term(s, i + op.size)
        v = case op
            when "+"        then v &+ w
            when "-"        then v &- w
            when "*"        then v &* w
            when "/"        then w == 0 ? 0 : v // w
            when "%"        then w == 0 ? 0 : v % w
            when "<"        then v < w ? 1 : 0
            when ">"        then v > w ? 1 : 0
            when "<="       then v <= w ? 1 : 0
            when ">="       then v >= w ? 1 : 0
            when "=", "=="  then v == w ? 1 : 0
            when "!=", "<>" then v != w ? 1 : 0
            when "&"        then v > 0 && w > 0 ? 1 : 0
            when ":"        then v > 0 || w > 0 ? 1 : 0
            when "<?"       then Math.min(v, w)
            else                 Math.max(v, w)
            end
      end
      {v, i}
    end

    private def term(s : String, i : Int32) : {Int32, Int32}
      sign = 1
      while (c = s[i]?) && c.in?('+', '-')
        sign = -sign if c == '-'
        i += 1
      end
      if s[i]? == '('
        v, i = expr(s, i + 1)
        i += 1 if s[i]? == ')'
        return {sign * v, i}
      end
      j = i
      while s[j]?.try(&.ascii_number?)
        j += 1
      end
      v = s[i...j].to_i? || 0
      if s[j]? == '.'
        j += 1
        while s[j]?.try(&.ascii_number?)
          j += 1
        end
      end
      j += 1 if (u = s[j]?) && u.in?('i', 'c', 'P', 'p', 'm', 'n', 'v', 'M', 'u', 's', 'z', 'f')
      {sign * v, j}
    end

    # Returns the number of `\{` in *line* less the number of `\}`.
    private def braces(line : String) : Int32
      n = 0
      escapes(line) do |c|
        n += 1 if c == '{'
        n -= 1 if c == '}'
      end
      n
    end

    # Yields the character after each backslash of *line*, skipping
    # escaped backslashes.
    private def escapes(line : String, & : Char ->) : Nil
      r = Char::Reader.new(line)
      while r.has_next?
        if r.current_char == '\\'
          r.next_char
          yield r.current_char if r.has_next?
        end
        r.next_char if r.has_next?
      end
    end

    private def define(args : String, append : Bool) : Nil
      n = 0
      while n < args.size && !args[n].whitespace?
        n += 1
      end
      return if n == 0
      name = args[0, n]
      value = args[n..].lstrip(" \t")
      value = value[1..] if value.starts_with?('"')
      change do |s|
        s.strings[name] = append ? (s.strings[name]? || "") + value : value
      end
    end

    private def register(args : String) : Nil
      ws = Roff.words(args)
      return unless (name = ws[0]?.try(&.text)) && (e = ws[1]?.try(&.text))
      v, _ = expr(e, 0)
      change do |s|
        s.registers[name] = e[0]?.in?('+', '-') ? (s.registers[name]? || 0) &+ v : v
      end
    end

    # Skips lines up to the request named *end*, `..` by default.
    private def skip(src : Source, end name : String) : Nil
      while l = src.next
        next unless l.starts_with?('.') || l.starts_with?('\'')
        rest = l[1..].lstrip(" \t")
        if name == "."
          return if rest.starts_with?('.')
        elsif rest.starts_with?(name) && (rest.size == name.size || rest[name.size].whitespace?)
          return
        end
      end
    end

    private def read_file(name : String?, depth : Int32, at : Int32) : Nil
      return unless name && depth < 8
      return unless lines = @read.call(name)
      source(Source.new(lines), depth + 1, at)
    end

    # Returns *line* without its comment, `\"` or `\#` to the end.
    private def uncomment(line : String) : String
      return line unless line.includes?('\\')
      r = Char::Reader.new(line)
      while r.has_next?
        if r.current_char == '\\'
          start = r.pos
          r.next_char
          return line.byte_slice(0, start).rstrip if r.has_next? && r.current_char.in?('"', '#')
        end
        r.next_char if r.has_next?
      end
      line
    end

    # Returns *line* with its strings and number registers interpolated;
    # a string not defined is left for `Inline` to show.
    private def interpolate(line : String) : String
      return line unless line.includes?("\\*") || line.includes?("\\n")
      r = Char::Reader.new(line)
      String.build do |io|
        while r.has_next?
          c = r.current_char
          r.next_char
          unless c == '\\' && r.has_next?
            io << c
            next
          end
          start = r.pos - 1
          e = r.current_char
          r.next_char
          case e
          when '*'
            name, r.pos = escape_name(line, r.pos)
            if value = @state.strings[name.split(' ', 2).first]?
              io << value
            else
              io << line.byte_slice(start, r.pos - start)
            end
          when 'n'
            r.next_char if r.has_next? && r.current_char.in?('+', '-')
            name, r.pos = escape_name(line, r.pos)
            io << (@state.registers[name]? || 0)
          else
            io << '\\' << e
          end
        end
      end
    end

    # Returns the name of an escape in *line* at byte *pos*: one
    # character, `(xx` or `[name]`, and the byte after it.
    private def escape_name(line : String, pos : Int32) : {String, Int32}
      r = Char::Reader.new(line, pos)
      return {"", pos} unless r.has_next?
      c = r.current_char
      r.next_char
      name = case c
             when '('
               String.build do |io|
                 2.times do
                   next unless r.has_next?
                   io << r.current_char
                   r.next_char
                 end
               end
             when '['
               String.build do |io|
                 while r.has_next? && (ch = r.current_char) != ']'
                   io << ch
                   r.next_char
                 end
                 r.next_char if r.has_next?
               end
             else
               c.to_s
             end
      {name, r.pos}
    end

    private def unbrace(line : String) : String
      return line unless line.includes?("\\{") || line.includes?("\\}")
      String.build do |io|
        r = Char::Reader.new(line)
        while r.has_next?
          c = r.current_char
          r.next_char
          if c == '\\' && r.has_next?
            e = r.current_char
            r.next_char
            io << '\\' << e unless e.in?('{', '}')
          else
            io << c
          end
        end
      end
    end
  end
end
