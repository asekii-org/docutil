module DocUtil::Man
  class Parser(N) < BlockStream(N)
    # tbl(7) tables, `.TS` to `.TE`. The header is the first row when a
    # rule line follows it or when its format makes every column bold.

    # The format of a column: its key letter and whether it is bold.
    private record Format, key : Char, bold : Bool

    # A cell while the table is read.
    private class TblCell
      property text : String
      property colspan = 1
      property rowspan = 1
      property align : Align
      property bold : Bool
      getter column : Int32

      def initialize(@text : String, @align : Align, @bold : Bool, @column : Int32)
      end
    end

    # The keys of the format letters; `s` spans the column before, `^`
    # the row above.
    private FORMAT_KEYS = {
      'l' => 'l', 'L' => 'l', 'c' => 'c', 'C' => 'c', 'r' => 'r', 'R' => 'r',
      'n' => 'n', 'N' => 'n', 'a' => 'l', 'A' => 'l', 's' => 's', 'S' => 's',
      '^' => '^', '_' => '_', '-' => '_', '=' => '_',
    }

    private TBL_ALIGN = {'c' => Align::Center, 'r' => Align::End, 'n' => Align::End}

    # Returns the table of a `.TS`, taken, up to `.TE`.
    private def tbl : N?
      tab = '\t'
      if (n = peek) && n.name.nil? && n.text.rstrip.ends_with?(';')
        take
        if m = n.text.match(/tab\s*\((.)\)/i)
          tab = m[1][0]
        end
      end
      formats = formats()
      rows = [] of Array(TblCell)
      row_formats = [] of Array(Format)
      header = false
      while n = peek
        break if n.name == "TE"
        take
        if n.name == "T&"
          formats = formats()
          next
        end
        next if n.name
        line = n.text
        if line.strip.in?("_", "=", "-")
          header = true if rows.size == 1
          next
        end
        next if line.blank?
        format = formats[{rows.size, formats.size - 1}.min]? || [] of Format
        row_formats << format
        rows << tbl_row(cells(line, tab), format, rows)
      end
      take if peek
      rows.reject!(&.empty?)
      return nil if rows.empty?
      header ||= rows.size > 1 && (f = row_formats.first?) && !f.empty? && f.all? { |c| c.bold || c.key.in?('s', '^') } || false
      width = Math.max(formats.max_of?(&.size) || 0, rows.max_of { |r| r.sum(&.colspan) })
      @builder.table(width, header, rows.map { |r| r.map { |c| tbl_cell(c) } })
    end

    # Returns the format lines from the token after `.TS` options or
    # `.T&`, taken: up to the one ending in a period.
    private def formats : Array(Array(Format))
      formats = [] of Array(Format)
      while (n = peek) && n.name.nil?
        take
        text = n.text.strip
        last = text.ends_with?('.')
        text.rchop('.').split(',').each do |part|
          row = format_row(part)
          formats << row unless row.empty?
        end
        break if last
      end
      formats
    end

    # Returns the column formats of a format line *line*.
    private def format_row(line : String) : Array(Format)
      row = [] of Format
      r = Char::Reader.new(line)
      while r.has_next?
        c = r.current_char
        if key = FORMAT_KEYS[c]?
          row << Format.new(key, false)
        elsif c.in?('b', 'B') && (last = row.last?)
          row[-1] = Format.new(last.key, true)
        elsif c.in?('f', 'F') && (last = row.last?)
          r.next_char
          r.next_char if r.has_next? && r.current_char == ' '
          row[-1] = Format.new(last.key, true) if r.has_next? && r.current_char.in?('B', '3')
        elsif c == '(' || c == '['
          close = c == '(' ? ')' : ']'
          while r.has_next? && r.current_char != close
            r.next_char
          end
        end
        r.next_char if r.has_next?
      end
      row
    end

    # Returns the cells of the data line *line*, apart by *tab*, reading
    # `T{` … `T}` text blocks.
    private def cells(line : String, tab : Char) : Array(String)
      cells = [] of String
      parts = line.split(tab)
      while part = parts.shift?
        if part.rstrip == "T{"
          text = [] of String
          while n = peek
            break if n.name == "TE"
            take
            next if n.name
            if n.text.starts_with?("T}")
              rest = n.text[2..]
              parts = rest.split(tab)[1..] + parts if rest.includes?(tab)
              break
            end
            text << n.text
          end
          cells << text.join(' ')
        else
          cells << part
        end
      end
      cells
    end

    # Returns the cells of a data row of *texts* in *format*, spanning
    # into the cells of the *rows* above.
    private def tbl_row(texts : Array(String), format : Array(Format), rows : Array(Array(TblCell))) : Array(TblCell)
      row = [] of TblCell
      t = 0
      column = 0
      while column < format.size || t < texts.size
        f = format[column]? || Format.new('l', false)
        column += 1
        # Spanned columns take no data.
        if f.key == 's' && (last = row.last?)
          last.colspan += 1
          next
        end
        text = texts[t]? || ""
        t += 1
        if (f.key == '^' || text.strip == "\\^") && (above = cell_at(rows, column - 1))
          above.rowspan += 1
        else
          text = "" if text.strip.in?("_", "=", "\\_")
          row << TblCell.new(text.strip, TBL_ALIGN[f.key]? || Align::Start, f.bold, column - 1)
        end
      end
      row
    end

    # Returns the cell covering *column* in the last of *rows*, or the
    # cell spanning down into it.
    private def cell_at(rows : Array(Array(TblCell)), column : Int32) : TblCell?
      (rows.size - 1).downto(0) do |k|
        rows[k].each do |c|
          next unless c.column <= column < c.column + c.colspan
          return k + c.rowspan == rows.size ? c : nil
        end
      end
      nil
    end

    private def tbl_cell(c : TblCell) : Cell(N)
      spans = Inline.spans(c.text)
      spans = spans.map { |s| Span.new(s.text, s.marks | Mark::Bold, s.target) } if c.bold
      Cell(N).new(@builder.text(tidy(spans)), c.colspan, c.rowspan, c.align)
    end
  end
end
