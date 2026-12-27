module DocUtil
  # The alignment of a table column.
  enum Align
    Start
    Center
    End
  end

  # Makes and changes the nodes a parser builds, of type *N*: widgets, a
  # tree, HTML. A language's builder adds the nodes of its blocks.
  abstract class Builder(N)
    # Adds *child*, a new node, at the end of *parent*.
    abstract def add(parent : N, child : N) : Nil

    # Takes *child* out of *parent*.
    abstract def remove(parent : N, child : N) : Nil

    # Drops *node*, taken out of its parent and used no more. Does nothing
    # by default.
    def destroy(node : N) : Nil
    end

    # Takes the source line, from 0, a block at the top level starts on.
    # Called with *node* before `#add`, and again when more lines turn out
    # to belong to it. Does nothing by default.
    def locate(node : N, line : Int32) : Nil
    end
  end
end
