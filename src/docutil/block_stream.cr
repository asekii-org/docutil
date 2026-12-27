module DocUtil
  # Parses markup fed in chunks into the blocks of a `BlockBuilder`: the
  # base of `RestructuredText::Parser`, `Man::Parser` and `AsciiDoc::Parser`.
  abstract class BlockStream(N) < Stream(N)
    # A subclass parses `@lines`, the lines since the last committed block,
    # anew at each `#sync` and hands the top-level blocks to `#commit`.

    macro inherited
      # Parses into *root*, a node of *builder*; relative paths in the text
      # start from the directory *dir* returns when one is read (nil: the
      # current directory).
      def initialize(@builder : Builder(N), root : N, &dir : -> String?)
        super(@builder, root, dir)
      end

      # Parses into *root*, a node of *builder*; relative paths in the text
      # start from *dir* (nil: the current directory).
      def initialize(builder : Builder(N), root : N, dir : String? = nil)
        initialize(builder, root) { dir }
      end

      # Returns the builder making the nodes.
      def builder : Builder(N)
        @builder
      end
    end

    @lines = [] of String
    @rows = [] of Int32 # source line of each of `@lines`
    @shown = [] of N
    @regions = [] of Region
    @tail = [] of Region # regions of the blocks that can still change

    protected def initialize(nodes : Builder(N), @root : N, @dir : -> String?)
      super(nodes)
    end

    # Returns the builder making the nodes.
    abstract def builder : BlockBuilder(N)

    # Returns the directory relative paths start from; nil: the current
    # directory.
    def dir : String?
      @dir.call
    end

    # Returns the source lines of the top-level blocks read so far, in order.
    # Blocks at the end can still change with the next `#feed`. Text read
    # from an included file belongs to the line that includes it, so blocks
    # can share a line there.
    def regions : Array(Region)
      @regions + @tail
    end

    # Returns the only node of *nodes*, else a column of them, *gap* blank
    # rows apart.
    protected def group(nodes : Array(N), gap : Int32 = 1) : N
      nodes.size == 1 ? nodes.first : builder.column(nodes, gap)
    end

    # Returns the file *uri* names, relative to `#dir`.
    protected def path(uri : String) : String
      File.expand_path(uri, dir || Dir.current)
    end

    protected def line(text : String) : Nil
      push(text)
    end

    protected def save : Nil
    end

    protected def restore : Nil
    end

    # Adds *text* to the lines to parse.
    private def push(text : String) : Nil
      @lines << text
      @rows << @row
      log do
        @lines.pop
        @rows.pop
        nil
      end
    end

    # Shows the nodes of *elements*, the top-level blocks of `@lines`, in
    # place of those shown before. The first *keep* are final: drops their
    # lines and returns the last of them, or nil when there is none.
    private def commit(elements, keep : Int32)
      # Not `#add`: it logs an undo, and the next sync replaces these nodes.
      @shown.each do |node|
        @nodes.remove(@root, node)
        @nodes.destroy(node)
      end
      @shown.clear
      @tail.clear
      elements.each_with_index do |e, n|
        if region = region(e.kind, e.first, e.last)
          (n < keep ? @regions : @tail) << region
        end
        e.nodes.each do |node|
          @nodes.locate(node, region.first) if region
          @nodes.add(@root, node)
          @shown << node if n >= keep
        end
      end
      return if keep == 0
      done = elements[keep - 1]
      @lines = @lines[done.last..]
      @rows = @rows[done.last..]
      done
    end

    # Returns the region of the lines *first* to before *last* of `@lines`
    # without the blank lines around them, or nil when all are blank.
    private def region(kind : RegionKind, first : Int32, last : Int32) : Region?
      while last > first && @lines[last - 1].blank?
        last -= 1
      end
      while first < last && @lines[first].blank?
        first += 1
      end
      Region.new(kind, @rows[first], @rows[last - 1]) if first < last
    end
  end
end
