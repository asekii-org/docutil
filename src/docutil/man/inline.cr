module DocUtil::Man
  # Turns roff text, a line of a man(7) or mdoc(7) page, into marked spans:
  # font escapes, special characters, strings, spacing escapes and the
  # other escapes of roff.
  module Inline
    # Fonts and the marks their text gets; other fonts show plain.
    private FONTS = {
      "R" => Mark::None, "1" => Mark::None, "TR" => Mark::None, "HR" => Mark::None, "CR" => Mark::Code,
      "I" => Mark::Italic, "2" => Mark::Italic, "TI" => Mark::Italic, "HI" => Mark::Italic,
      "B" => Mark::Bold, "3" => Mark::Bold, "TB" => Mark::Bold, "HB" => Mark::Bold,
      "BI" => Mark::Bold | Mark::Italic, "4" => Mark::Bold | Mark::Italic, "TBI" => Mark::Bold | Mark::Italic,
      "HBI" => Mark::Bold | Mark::Italic, "IB" => Mark::Bold | Mark::Italic,
      "C" => Mark::Code, "CW" => Mark::Code, "CO" => Mark::Code, "TT" => Mark::Code, "V" => Mark::Code,
      "CB" => Mark::Code | Mark::Bold, "CI" => Mark::Code | Mark::Italic,
      "CBI" => Mark::Code | Mark::Bold | Mark::Italic,
    }

    # Special characters, `\(xx` and `\[name]`.
    private GLYPHS = {
      "em" => "—", "en" => "–", "hy" => "-", "bu" => "•", "aq" => "'", "dq" => "\"",
      "lq" => "“", "rq" => "”", "oq" => "‘", "cq" => "’", "Bq" => "„", "bq" => "‚",
      "Fo" => "«", "Fc" => "»", "fo" => "‹", "fc" => "›", "co" => "©", "rg" => "®",
      "tm" => "™", "mu" => "×", "di" => "÷", "+-" => "±", "de" => "°", "->" => "→",
      "<-" => "←", "<>" => "↔", "ua" => "↑", "da" => "↓", "rA" => "⇒", "lA" => "⇐",
      "hA" => "⇔", "uA" => "⇑", "dA" => "⇓", "<=" => "≤", ">=" => "≥", "!=" => "≠",
      "==" => "≡", "~=" => "≅", "~~" => "≈", "ap" => "∼", "pl" => "+", "mi" => "−",
      "eq" => "=", "**" => "∗", "sl" => "/", "rs" => "\\", "ti" => "~", "ha" => "^",
      "ga" => "`", "aa" => "´", "ul" => "_", "rn" => "‾", "ba" => "|", "bv" => "|",
      "or" => "|", "br" => "│", "lB" => "[", "rB" => "]", "lC" => "{", "rC" => "}",
      "la" => "⟨", "ra" => "⟩", "at" => "@", "sh" => "#", "Do" => "$", "Eu" => "€",
      "eu" => "€", "Po" => "£", "Ye" => "¥", "ct" => "¢", "sc" => "§", "ps" => "¶",
      "dg" => "†", "dd" => "‡", "fm" => "′", "sd" => "″", "if" => "∞", "sr" => "√",
      "pd" => "∂", "gr" => "∇", "is" => "∫", "pt" => "∝", "es" => "∅", "mo" => "∈",
      "nm" => "∉", "sb" => "⊂", "sp" => "⊃", "ca" => "∩", "cu" => "∪", "no" => "¬",
      "AN" => "∧", "OR" => "∨", "fa" => "∀", "te" => "∃", "tf" => "∴", "12" => "½",
      "14" => "¼", "34" => "¾", "S1" => "¹", "S2" => "²", "S3" => "³", "r!" => "¡",
      "r?" => "¿", "ss" => "ß", "ae" => "æ", "AE" => "Æ", "oe" => "œ", "OE" => "Œ",
      "o/" => "ø", "O/" => "Ø", ":a" => "ä", ":o" => "ö", ":u" => "ü", ":A" => "Ä",
      ":O" => "Ö", ":U" => "Ü", "'e" => "é", "`e" => "è", "'a" => "á", "`a" => "à",
      "^e" => "ê", "~n" => "ñ", ",c" => "ç", "oa" => "å", "oA" => "Å", "*a" => "α",
      "*b" => "β", "*g" => "γ", "*d" => "δ", "*e" => "ε", "*l" => "λ", "*m" => "μ",
      "*p" => "π", "*s" => "σ", "*t" => "τ", "*D" => "Δ", "*S" => "Σ", "*W" => "Ω",
      "OK" => "✓", "sq" => "□", "ci" => "○", "lz" => "◊", "fi" => "fi", "fl" => "fl",
      "ff" => "ff", "Fi" => "ffi", "Fl" => "ffl",
    }

    # The strings every page has, `\*(xx`.
    private STRINGS = {"R" => "®", "Tm" => "™", "lq" => "“", "rq" => "”"}

    # Escapes taking a delimited argument (`\h'1n'`) that show nothing.
    private DROPPED = {'h', 'v', 'w', 'D', 'l', 'L', 'b', 'x', 'X', 'S', 'H', 'R', 'B', 'A'}

    # Escapes that show nothing, without an argument.
    private SILENT = {'&', 'c', '|', '^', '%', ':', '/', ',', ')', '{', '}', 'a', 'd', 'u', 'p', 'r', 'j', '!', '?'}

    # Returns the spans of *raw*, a line of roff text; *strings* gives the
    # values of the strings it interpolates, besides `R`, `Tm`, `lq` and
    # `rq`.
    def self.spans(raw : String, strings : Hash(String, String)? = nil) : Array(Span)
      Scanner.new(strings).run(raw)
    end

    private class Scanner
      @spans = [] of Span
      @io = String::Builder.new
      @font = Mark::None
      @prev = Mark::None
      @depth = 0
      @done = false
      @r = Char::Reader.new("")

      def initialize(@strings : Hash(String, String)?)
      end

      def run(raw : String) : Array(Span)
        scan(raw)
        flush
        @spans
      end

      private def scan(raw : String) : Nil
        saved = @r
        @r = Char::Reader.new(raw)
        while @r.has_next? && !@done
          c = @r.current_char
          @r.next_char
          if c == '\\'
            escape
          else
            @io << c
          end
        end
        @r = saved
      end

      # Reads the escape after a backslash.
      private def escape : Nil
        return @io << '\\' unless @r.has_next?
        c = @r.current_char
        @r.next_char
        case c
        when 'f'                then font(name)
        when '(', '['           then glyph(name(c))
        when 'C'                then glyph(delimited)
        when 'N'                then (n = delimited.to_i?) && n.in?(1..0x10FFFF) ? @io << n.chr : nil
        when '*'                then string(name)
        when '-'                then @io << '-'
        when 'e', 'E', '\\'     then @io << '\\'
        when ' ', '~', '0', '_' then @io << (c == '_' ? '_' : ' ')
        when 't'                then @io << '\t'
        when '\''               then @io << '´'
        when '`'                then @io << '`'
        when '"', '#'           then @done = true
        when 's'                then size
        when 'm', 'M', 'n', 'g', 'V', 'Y', 'F', '$', 'k'
          @r.next_char if c == 'n' && @r.has_next? && @r.current_char.in?('+', '-')
          name
        when 'o'           then @io << (delimited[0]? || "")
        when 'z'           then nil
        when 'Z'           then scan(delimited)
        when .in?(DROPPED) then delimited
        when .in?(SILENT)  then nil
        else                    @io << c
        end
      end

      # Reads an escape's name: one character, `(xx` or `[name]`. *open*
      # is the `(` or `[` already read, if any.
      private def name(open : Char? = nil) : String
        unless open
          return "" unless @r.has_next?
          open = @r.current_char
          @r.next_char
          return open.to_s unless open.in?('(', '[')
        end
        if open == '('
          String.build do |io|
            2.times do
              next unless @r.has_next?
              io << @r.current_char
              @r.next_char
            end
          end
        else
          String.build do |io|
            while @r.has_next? && (c = @r.current_char) != ']'
              io << c
              @r.next_char
            end
            @r.next_char if @r.has_next?
          end
        end
      end

      # Reads an argument between two of the same character, as `'1n'`.
      private def delimited : String
        return "" unless @r.has_next?
        d = @r.current_char
        @r.next_char
        String.build do |io|
          while @r.has_next? && (c = @r.current_char) != d
            io << c
            @r.next_char
          end
          @r.next_char if @r.has_next?
        end
      end

      # Reads a size change, `\s+2`, `\s(12`, `\s[12]` or `\s'12'`.
      private def size : Nil
        return unless @r.has_next?
        @r.next_char if @r.current_char.in?('+', '-')
        return unless @r.has_next?
        case c = @r.current_char
        when '(', '['  then name
        when '\'', '"' then delimited
        when .ascii_number?
          @r.next_char
          @r.next_char if c.in?('1', '2', '3') && @r.has_next? && @r.current_char.ascii_number?
        end
      end

      private def font(name : String) : Nil
        mark = name.empty? || name == "P" ? @prev : FONTS[name]? || Mark::None
        return if mark == @font && name != "P"
        flush
        @prev = @font
        @font = mark
      end

      private def glyph(name : String) : Nil
        if g = GLYPHS[name]?
          @io << g
        elsif name.starts_with?('u') && name.size > 4
          name[1..].split('_').each do |hex|
            (n = hex.to_i?(16)) && n.in?(0..0x10FFFF) && !n.in?(0xD800..0xDFFF) ? @io << n.chr : nil
          end
        elsif name.starts_with?("char") && (n = name[4..].to_i?) && n.in?(0..255)
          @io << n.chr
        end
      end

      private def string(name : String) : Nil
        name = name.split(' ', 2).first
        value = @strings.try(&.[name]?) || STRINGS[name]?
        return unless value && @depth < 8
        @depth += 1
        scan(value)
        @depth -= 1
      end

      private def flush : Nil
        return if @io.bytesize == 0
        text = @io.to_s
        @io = String::Builder.new
        if (last = @spans.last?) && last.marks == @font
          @spans[-1] = Span.new(last.text + text, @font)
        else
          @spans << Span.new(text, @font)
        end
      end
    end
  end
end
