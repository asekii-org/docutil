module DocUtil
  # The inline markup on a piece of text.
  @[Flags]
  enum Mark : UInt8
    Bold
    Italic
    Struck
    # Inline code or a literal.
    Code
    # A link, reference or role that points somewhere.
    Link
    # A footnote or citation reference.
    Note
  end

  # A piece of text in one set of marks.
  record Span, text : String, marks : Mark = Mark::None
end
