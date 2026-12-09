module DocUtil::RestructuredText
  # Turns the inline reStructuredText of a paragraph, title or table cell
  # into marked spans: emphasis, strong emphasis, inline literals,
  # interpreted text and roles, hyperlink, footnote and citation
  # references, substitution references, inline targets, standalone links
  # and escapes.
  module Inline
    private BOLD   = Mark::Bold
    private ITALIC = Mark::Italic
    private CODE   = Mark::Code
    private LINK   = Mark::Link
    private NOTE   = Mark::Note

    # Roles shown as literals, as emphasis, as strong emphasis and as
    # links; other roles show their text plain.
    private CODE_ROLES   = %w(code literal kbd math samp file command program envvar option makevar regexp mailheader)
    private ITALIC_ROLES = %w(emphasis title t title-reference dfn)
    private BOLD_ROLES   = %w(strong)
    private LINK_ROLES   = %w(ref doc term numref any pep-reference rfc-reference pep rfc download keyword)

    # Characters that may come before an inline markup start-string, and
    # after an end-string.
    private OPENERS = "'\"([{<-/:‘“’«¡¿‐‑‒–— "
    private CLOSERS = "'\")]}>-/:.,;!?\\’”»‐‑‒–— "

    private SCHEMES = {"http://", "https://", "ftp://", "mailto:", "file://"}

    # Returns the spans of *text*; *subs* gives the text of substitution
    # references, and a reference with none shows as written.
    def self.spans(text : String, subs : Hash(String, String)? = nil) : Array(Span)
      Scanner.new(text, subs).run
    end

    # Returns the text shown for *content* of a reference written
    # `text <target>`: the text, or the target when there is none.
    protected def self.label(content : String) : String
      return content unless content.ends_with?('>') && (lt = content.rindex('<'))
      text = content[0, lt].strip
      text.empty? ? content[lt + 1...-1] : text
    end

    # Returns the text of *content* with its backslash escapes undone; an
    # escaped space disappears.
    protected def self.unescape(content : String) : String
      return content unless content.includes?('\\')
      String.build do |io|
        escaped = false
        content.each_char do |c|
          if escaped
            io << c unless c.whitespace?
            escaped = false
          elsif c == '\\'
            escaped = true
          else
            io << c
          end
        end
      end
    end

    private class Scanner
      @cs : Array(Char)
      @spans = [] of Span
      @io = String::Builder.new
      @i = 0

      def initialize(text : String, @subs : Hash(String, String)?)
        @cs = text.chars
      end

      def run : Array(Span)
        while @i < @cs.size
          c = @cs[@i]
          if c == '\\'
            nxt = @cs[@i + 1]?
            @io << nxt if nxt && !nxt.whitespace?
            @i += 2
          elsif start? && markup
          elsif c == '_' && reference
          elsif (c == 'h' || c == 'f' || c == 'm') && standalone
          else
            @io << c
            @i += 1
          end
        end
        flush
        @spans
      end

      # Scans the inline markup that starts here, if it ends; returns
      # false to read the character as text.
      private def markup : Bool
        if at?("``")
          inline("``", CODE, raw: true)
        elsif at?("**")
          inline("**", BOLD)
        elsif at?("*")
          inline("*", ITALIC)
        elsif at?("_`")
          (j = close("`", @i + 2)) ? enclosed(@i + 2, j, 1, Mark::None) : false
        elsif at?("`")
          interpreted(nil, @i + 1)
        elsif at?(":")
          role
        elsif at?("|")
          substitution
        elsif at?("[")
          note
        else
          false
        end
      end

      # Reads markup that starts and ends with *mark*.
      private def inline(mark : String, flags : Mark, raw = false) : Bool
        return false unless j = close(mark, @i + mark.size)
        enclosed(@i + mark.size, j, mark.size, flags, raw)
      end

      # Shows the characters from *from* to *to* with *flags* and moves
      # past the end-string of *size* characters after them.
      private def enclosed(from : Int32, to : Int32, size : Int32, flags : Mark, raw = false) : Bool
        content = @cs[from...to].join
        piece(raw ? content : Inline.unescape(content), flags)
        @i = to + size
        true
      end

      # Reads `` `text` ``, `` `text`_ ``, `` `text`__ `` and
      # `` `text`:role: `` from *from*, after the backquote.
      private def interpreted(role : String?, from : Int32) : Bool
        return false unless j = close("`", from)
        content = @cs[from...j].join
        k = j + 1
        if role.nil? && at?("__", k)
          k += 2
          return finish(k) && piece(Inline.unescape(Inline.label(content)), LINK)
        elsif role.nil? && at?("_", k)
          k += 1
          return finish(k) && piece(Inline.unescape(Inline.label(content)), LINK)
        elsif role.nil? && at?(":", k) && (m = role_name(k))
          role, k = m
        end
        return false unless finish(k)
        show(role || "title-reference", content)
      end

      # Reads `:role:`text``.
      private def role : Bool
        return false unless (m = role_name(@i)) && at?("`", m[1])
        interpreted(m[0], m[1] + 1)
      end

      # Returns the role name at *from*, written `:name:`, and the index
      # after it.
      private def role_name(from : Int32) : {String, Int32}?
        j = from + 1
        while (c = @cs[j]?) && (c.alphanumeric? || c.in?('-', '_', '.', '+'))
          j += 1
        end
        return nil unless j > from + 1 && @cs[j]? == ':'
        {@cs[from + 1...j].join.downcase, j + 1}
      end

      private def show(role : String, content : String) : Bool
        if CODE_ROLES.includes?(role)
          piece(content, CODE)
        elsif ITALIC_ROLES.includes?(role)
          piece(Inline.unescape(content), ITALIC)
        elsif BOLD_ROLES.includes?(role)
          piece(Inline.unescape(content), BOLD)
        elsif LINK_ROLES.includes?(role)
          piece(Inline.unescape(Inline.label(content)), LINK)
        elsif role == "abbr" && (p = content.index(" ("))
          piece(Inline.unescape(content[0, p]), Mark::None)
        else
          piece(Inline.unescape(content), Mark::None)
        end
      end

      # Reads `|name|`, `|name|_` and `|name|__`.
      private def substitution : Bool
        return false unless j = close("|", @i + 1)
        name = @cs[@i + 1...j].join
        k = j + 1
        flags = Mark::None
        if at?("__", k)
          k += 2
          flags = LINK
        elsif at?("_", k)
          k += 1
          flags = LINK
        end
        return false unless finish(k)
        text = @subs.try(&.[name.downcase.split.join(' ')]?)
        piece(text || "|#{name}|", flags)
      end

      # Reads a footnote or citation reference, `[label]_`.
      private def note : Bool
        j = @i + 1
        while (c = @cs[j]?) && c != ']' && !c.whitespace?
          j += 1
        end
        return false unless j > @i + 1 && @cs[j]? == ']' && at?("_", j + 1)
        label = @cs[@i + 1...j].join
        return false unless finish(j + 2)
        piece("[#{label}]", NOTE)
      end

      # Reads a reference name ending here in `_` or `__`, taking the
      # word before it from the text read.
      private def reference : Bool
        k = @i + (at?("__") ? 2 : 1)
        return false unless closer?(k)
        text = @io.to_s
        w = text.size
        while w > 0 && (c = text[w - 1]) && (c.alphanumeric? || (c.in?('-', '.', '+') && w > 1 && text[w - 2].alphanumeric?))
          w -= 1
        end
        return false if w == text.size || (w > 0 && !OPENERS.includes?(text[w - 1]))
        @io = String::Builder.new
        @io << text[0, w]
        piece(text[w..], LINK)
        @i = k
        true
      end

      # Reads a standalone link such as `https://example.org`.
      private def standalone : Bool
        return false unless @i == 0 || OPENERS.includes?(@cs[@i - 1])
        return false unless SCHEMES.any? { |s| at?(s) }
        j = @i
        while (c = @cs[j]?) && !c.whitespace? && c != '>'
          j += 1
        end
        while j > @i && ".,;:!?)'\"".includes?(@cs[j - 1])
          j -= 1
        end
        piece(@cs[@i...j].join, LINK)
        @i = j
        true
      end

      # Returns true when inline markup may start here: at the start or
      # after an opener, and before a character that is not a space.
      private def start? : Bool
        return false unless (n = @cs[@i + 1]?) && !n.whitespace?
        @i == 0 || OPENERS.includes?(@cs[@i - 1])
      end

      # Returns the index of the end-string *s* from *from*: after a
      # character that is not a space and before a closer or the end.
      private def close(s : String, from : Int32) : Int32?
        j = from + 1
        while j + s.size <= @cs.size
          if at?(s, j) && !@cs[j - 1].whitespace? && (s == "``" || @cs[j - 1] != '\\')
            k = j + s.size
            return j if s == "`" || s == "|" || closer?(k)
          end
          j += 1
        end
      end

      # Returns true when markup ending at *k* is followed by a closer or
      # the end, and moves past it.
      private def finish(k : Int32) : Bool
        return false unless closer?(k)
        @i = k
        true
      end

      private def closer?(k : Int32) : Bool
        k == @cs.size || CLOSERS.includes?(@cs[k])
      end

      private def at?(s : String, at : Int32 = @i) : Bool
        return false if at + s.size > @cs.size
        s.each_char_with_index { |c, n| return false unless @cs[at + n] == c }
        true
      end

      private def piece(text : String, flags : Mark) : Bool
        flush
        @spans << Span.new(text, flags) unless text.empty?
        true
      end

      private def flush : Nil
        return if @io.bytesize == 0
        @spans << Span.new(@io.to_s)
        @io = String::Builder.new
      end
    end
  end
end
