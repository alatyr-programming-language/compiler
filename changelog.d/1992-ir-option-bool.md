- **A struct field of type `Option(bool)` set by a call keeps its value on x86_64 (#1992).** `Hold(o = parse(1))` stored
  `None` whatever `parse` returned.
