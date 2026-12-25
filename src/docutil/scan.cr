module DocUtil
  # :nodoc:
  # Returns the index of the first item of *list*, from *i* on, that the
  # block rejects, or its size.
  def self.scan(list, i : Int32, &) : Int32
    while (item = list[i]?) && yield(item)
      i += 1
    end
    i
  end
end
