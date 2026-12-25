module DocUtil
  # Parses markup fed in chunks into the nodes of a `Builder`: the base of
  # `Markdown::Parser` and `BlockStream`.
  abstract class Stream(N)
    # A subclass implements `#line` and keeps its open blocks in
    # `#save`/`#restore`. Text after the last line break is parsed as if it
    # were a line, and taken back when more text arrives: node changes made
    # through `#add`, `#swap` and `#log` are undone then, and `#restore`
    # brings back the open blocks `#save` kept.

    @undo = [] of Proc(Nil)
    @partial = ""
    @live = false
    @row = 0 # source line being read

    protected def initialize(@nodes : Builder(N))
    end

    # Parses *chunk*, the text that follows what was fed so far. Text after
    # the last line break shows at once; the nodes made for it are taken
    # back (`Builder#remove`, `Builder#destroy`) when more text arrives.
    def feed(chunk : String) : Nil
      rollback
      text = @partial.empty? ? chunk : @partial + chunk
      from = 0
      while nl = text.byte_index(0x0A_u8, from)
        line(text.byte_slice(from, nl - from).rchop('\r'))
        @row += 1
        from = nl + 1
      end
      @partial = from == 0 ? text : text.byte_slice(from)
      sync
      return if @partial.empty?
      @live = true
      save
      line(@partial.rchop('\r'))
      sync
    end

    # Parses one line, without its line break.
    protected abstract def line(text : String) : Nil

    # Keeps the open blocks before the partial line.
    protected abstract def save : Nil

    # Brings back the open blocks `#save` kept.
    protected abstract def restore : Nil

    # Shows what the lines just parsed changed; runs after each `#feed`
    # and after the partial line.
    protected def sync : Nil
    end

    # Returns true while the partial line is parsed.
    protected def live? : Bool
      @live
    end

    # Logs *block* to undo a change made for the partial line.
    protected def log(&block : -> Nil) : Nil
      @undo << block if @live
    end

    # Adds *child*, a node made for it, at the end of *parent*.
    protected def add(parent : N, child : N) : Nil
      @nodes.add(parent, child)
      log { drop(parent, child) }
    end

    # Puts *new*, a node made for it, in place of *old*, the last child of
    # *parent*.
    protected def swap(parent : N, old : N, new : N) : Nil
      @nodes.remove(parent, old)
      @nodes.add(parent, new)
      log do
        drop(parent, new)
        @nodes.add(parent, old)
      end
    end

    private def drop(parent : N, child : N) : Nil
      @nodes.remove(parent, child)
      @nodes.destroy(child)
    end

    private def rollback : Nil
      return unless @live
      @undo.reverse_each &.call
      @undo.clear
      @live = false
      restore
    end
  end
end
