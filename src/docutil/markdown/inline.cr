module DocUtil::Markdown
  # Turns the inline Markdown of a paragraph, heading or table cell into
  # marked spans: emphasis, strong emphasis, strikethrough, code spans,
  # links, images, autolinks, escapes, entities and line breaks. Links and
  # images keep their destinations as span targets.
  module Inline
    private BOLD   = Mark::Bold.value.to_i
    private ITALIC = Mark::Italic.value.to_i
    private STRUCK = Mark::Struck.value.to_i
    private CODE   = Mark::Code.value.to_i
    private LINK   = Mark::Link.value.to_i
    private IMAGE  = Mark::Image.value.to_i

    private ENTITIES = {
      "amp" => "&", "lt" => "<", "gt" => ">", "quot" => "\"", "apos" => "'",
      "nbsp" => " ", "copy" => "©", "reg" => "®", "trade" => "™",
      "hellip" => "…", "mdash" => "—", "ndash" => "–",
    }

    # A piece of the output in one set of marks.
    private class Piece
      property text : String
      property flags : Int32
      getter target : String?

      def initialize(@text : String, @flags : Int32, @target : String? = nil)
      end
    end

    # A run of `*`, `_` or `~` that may open or close emphasis.
    private class Delim
      getter piece : Int32
      getter char : Char
      property count : Int32
      getter? open : Bool
      getter? close : Bool

      def initialize(@piece : Int32, @char : Char, @count : Int32, @open : Bool, @close : Bool)
      end
    end

    # Returns the spans of *raw*.
    def self.spans(raw : String) : Array(Span)
      pieces = [] of Piece
      scan(raw.rstrip, 0, pieces, nil)
      spans = [] of Span
      io = String::Builder.new
      flags = 0
      target = nil
      pieces.each do |p|
        next if p.text.empty?
        if p.flags != flags || p.target != target
          spans << Span.new(io.to_s, Mark.new(flags.to_u16), target) if io.bytesize > 0
          io = String::Builder.new
          flags = p.flags
          target = p.target
        end
        io << p.text
      end
      spans << Span.new(io.to_s, Mark.new(flags.to_u16), target) if io.bytesize > 0
      spans
    end

    # Splits *s* into *pieces*, each with *flags* and those of the spans
    # around it, and *target*, the destination of the link around it.
    private def self.scan(s : String, flags : Int32, pieces : Array(Piece), target : String?) : Nil
      delims = [] of Delim
      io = String::Builder.new
      n = s.bytesize
      i = 0
      while i < n
        c = s.byte_at(i).unsafe_chr
        case c
        when '\\'
          d = at(s, i + 1)
          if d == '\n'
            io << '\n'
            i = skip(s, i + 2)
          elsif d.ascii? && punct?(d)
            io << d
            i += 2
          else
            io << '\\'
            i += 1
          end
        when '`'
          run = run(s, i, '`')
          if stop = code_end(s, i + run, run)
            io = flush(io, flags, pieces, target)
            code = s.byte_slice(i + run, stop - i - run).tr("\n", " ")
            code = code[1...-1] if code.size > 1 && code.starts_with?(' ') && code.ends_with?(' ') && !code.blank?
            pieces << Piece.new(code, flags | CODE, target)
            i = stop + run
          else
            io << s.byte_slice(i, run)
            i += run
          end
        when '*', '_', '~'
          run = run(s, i, c)
          before = i > 0 ? Char::Reader.new(at_end: s.byte_slice(0, i)).current_char : ' '
          after = i + run < n ? Char::Reader.new(s, i + run).current_char : ' '
          left = !after.whitespace? && (!punct?(after) || before.whitespace? || punct?(before))
          right = !before.whitespace? && (!punct?(before) || after.whitespace? || punct?(after))
          open, close = left, right
          if c == '_'
            open = left && (!right || punct?(before))
            close = right && (!left || punct?(after))
          end
          io = flush(io, flags, pieces, target)
          delims << Delim.new(pieces.size, c, run, open, close) if (open || close) && (c != '~' || run <= 2)
          pieces << Piece.new(s.byte_slice(i, run), flags, target)
          i += run
        when '!', '['
          o = c == '!' ? i + 1 : i
          if at(s, o) == '[' && (link = link(s, o))
            io = flush(io, flags, pieces, target)
            mark = c == '!' ? LINK | IMAGE : LINK
            scan(s.byte_slice(o + 1, link[0] - o - 1), flags | mark, pieces, destination(s.byte_slice(link[0] + 2, link[1] - link[0] - 3)))
            i = link[1]
          else
            io << c
            i += 1
          end
        when '<'
          if stop = autolink(s, i)
            io = flush(io, flags, pieces, target)
            body = s.byte_slice(i + 1, stop - i - 1)
            pieces << Piece.new(body, flags | LINK, body.includes?(':') ? body : "mailto:#{body}")
            i = stop + 1
          else
            io << c
            i += 1
          end
        when '&'
          if e = entity(s, i)
            io << e[0]
            i = e[1]
          else
            io << c
            i += 1
          end
        when '\n'
          sp = 0
          while sp < i && s.byte_at(i - 1 - sp) == 0x20_u8
            sp += 1
          end
          io.back(Math.min(sp, io.bytesize))
          io << (sp >= 2 ? '\n' : ' ')
          i = skip(s, i + 1)
        else
          j = i + 1
          while j < n && !special?(s.byte_at(j))
            j += 1
          end
          io.write(s.to_slice[i, j - i])
          i = j
        end
      end
      flush(io, flags, pieces, target)
      emphasis(delims, pieces)
    end

    # Pairs the delimiter runs that close with the nearest that open, and
    # marks the pieces between; runs left over stay text.
    private def self.emphasis(delims : Array(Delim), pieces : Array(Piece)) : Nil
      c = 0
      while c < delims.size
        d = delims[c]
        unless d.close? && d.count > 0
          c += 1
          next
        end
        o = c - 1
        while o >= 0 && !pairs?(delims[o], d)
          o -= 1
        end
        if o < 0
          c += 1
          next
        end
        e = delims[o]
        use, flag = if d.char == '~'
                      {d.count, STRUCK}
                    elsif e.count >= 2 && d.count >= 2
                      {2, BOLD}
                    else
                      {1, ITALIC}
                    end
        (e.piece + 1...d.piece).each { |k| pieces[k].flags |= flag }
        e.count -= use
        d.count -= use
        pieces[e.piece].text = pieces[e.piece].text.byte_slice(0, e.count)
        pieces[d.piece].text = pieces[d.piece].text.byte_slice(0, d.count)
        delims.delete_at(o + 1, c - o - 1)
        c = o + 1
        if e.count == 0
          delims.delete_at(o)
          c = o
        end
        c += 1 if d.count == 0
      end
    end

    # Returns true when *opener* can be closed by *closer*.
    private def self.pairs?(opener : Delim, closer : Delim) : Bool
      return false unless opener.open? && opener.count > 0 && opener.char == closer.char
      return opener.count == closer.count if closer.char == '~'
      sum = opener.count + closer.count
      !((opener.close? || closer.open?) && sum % 3 == 0 && !(opener.count % 3 == 0 && closer.count % 3 == 0))
    end

    # Ends the text in *io* as a piece; returns a new builder.
    private def self.flush(io : String::Builder, flags : Int32, pieces : Array(Piece), target : String?) : String::Builder
      return io if io.bytesize == 0
      pieces << Piece.new(io.to_s, flags, target)
      String::Builder.new
    end

    # Returns the byte after *i* and the spaces from it.
    private def self.skip(s : String, i : Int32) : Int32
      while i < s.bytesize && s.byte_at(i) == 0x20_u8
        i += 1
      end
      i
    end

    # Returns the ASCII character at byte *i*, or `'\0'`.
    private def self.at(s : String, i : Int32) : Char
      (b = s.byte_at?(i)) ? b.unsafe_chr : '\0'
    end

    # Returns how many *c* follow from byte *i*.
    private def self.run(s : String, i : Int32, c : Char) : Int32
      j = i
      while at(s, j) == c
        j += 1
      end
      j - i
    end

    private def self.punct?(c : Char) : Bool
      !c.alphanumeric? && !c.whitespace? && !c.control?
    end

    private def self.special?(b : UInt8) : Bool
      case b
      when '\\'.ord, '`'.ord, '*'.ord, '_'.ord, '~'.ord, '!'.ord, '['.ord, '<'.ord, '&'.ord, '\n'.ord
        true
      else
        false
      end
    end

    # Returns where a run of exactly *size* backticks starts from byte *i*,
    # or nil.
    private def self.code_end(s : String, i : Int32, size : Int32) : Int32?
      while k = s.byte_index('`'.ord.to_u8, i)
        r = run(s, k, '`')
        return k if r == size
        i = k + r
      end
    end

    # Returns the `]` that ends the link text opened at byte *i* and the
    # byte after its `(destination)`, or nil.
    private def self.link(s : String, i : Int32) : {Int32, Int32}?
      depth = 0
      j = i
      while j < s.bytesize
        case at(s, j)
        when '\\' then j += 1
        when '['  then depth += 1
        when ']'
          depth -= 1
          break if depth == 0
        end
        j += 1
      end
      return nil unless depth == 0 && at(s, j + 1) == '('
      close = j
      depth = 0
      j += 2
      while j < s.bytesize
        case at(s, j)
        when '\\' then j += 1
        when '('  then depth += 1
        when ')'
          return {close, j + 1} if depth == 0
          depth -= 1
        end
        j += 1
      end
    end

    # Returns the destination of a link from *inner*, the text between its
    # parentheses: `<...>` or the text up to a space, without its title,
    # backslash escapes and entities.
    private def self.destination(inner : String) : String
      inner = inner.strip
      raw = if inner.starts_with?('<') && (close = inner.index('>'))
              inner[1...close]
            else
              inner.split(/\s/, 2).first? || ""
            end
      String.build do |io|
        i = 0
        while i < raw.bytesize
          c = at(raw, i)
          if c == '\\' && (d = at(raw, i + 1)).ascii? && punct?(d) && d != '\0'
            io << d
            i += 2
          elsif c == '&' && (e = entity(raw, i))
            io << e[0]
            i = e[1]
          else
            io.write_byte(raw.byte_at(i))
            i += 1
          end
        end
      end
    end

    # Returns the `>` that ends the autolink at byte *i*, or nil.
    private def self.autolink(s : String, i : Int32) : Int32?
      j = i + 1
      while j < s.bytesize
        case at(s, j)
        when '>'
          body = s.byte_slice(i + 1, j - i - 1)
          return j if body.matches?(/\A[A-Za-z][A-Za-z0-9+.\-]{1,31}:/) || body.matches?(/\A[^@\s]+@[^@\s]+\.[^@\s]+\z/)
          return nil
        when ' ', '<', '\n' then return nil
        end
        j += 1
      end
    end

    # Returns the text of the entity at byte *i* and the byte after it, or
    # nil.
    private def self.entity(s : String, i : Int32) : {String, Int32}?
      return nil unless stop = s.byte_index(';'.ord.to_u8, i)
      return nil if stop - i > 33
      name = s.byte_slice(i + 1, stop - i - 1)
      text = if name.starts_with?("#x") || name.starts_with?("#X")
               name[2..].to_i?(16).try { |v| v.chr if v.positive? && v < 0x110000 }.try(&.to_s)
             elsif name.starts_with?('#')
               name[1..].to_i?.try { |v| v.chr if v.positive? && v < 0x110000 }.try(&.to_s)
             else
               ENTITIES[name]?
             end
      text.try { |t| {t, stop + 1} }
    end
  end
end
