module DocUtil::Man
  # Returns a macro or request the parser does not know, as
  # `Builder#macro` sees it: its *name* without the leading dot and its
  # *arguments*, unquoted and with their escapes as written.
  record Macro, name : String, arguments : Array(String)

  # Makes the nodes of man(7) and mdoc(7) pages for a `Parser`: the blocks
  # of `DocUtil::BlockBuilder`. Code blocks have the language `""`.
  # `#meta` gets the page header, `.TH` or `.Dd`/`.Dt`/`.Os`.
  abstract class Builder(N) < DocUtil::BlockBuilder(N)
    # Returns the node showing *m*, a macro or request the parser does not
    # know, or nil to show nothing. Shows nothing by default.
    def macro(m : Macro) : N?
    end
  end
end
