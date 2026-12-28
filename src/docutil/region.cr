module DocUtil
  # What a `Region` holds.
  enum RegionKind
    Paragraph
    Heading
    Rule
    Literal
    Quote
    List
    Definitions
    Fields
    Options
    Table
    LineBlock
    Doctest
    Directive
    Footnote
    Target
    Substitution
    Comment
    FrontMatter
    Other
  end

  # The source lines of one top-level block, counted from 0. *last* is the
  # last line of the block that is not blank.
  record Region, kind : RegionKind, first : Int32, last : Int32
end
