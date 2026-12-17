- A scanned source file or directory whose stem is a contextual keyword — `out`, `scoped` or `is` —
  is now refused by rule (Modules §1, MOD-18), with the same located diagnostic as a keyword stem,
  rather than as an undecided question (spec#199); `is.al`, which passed before, is refused too.
  `in` was already refused as a keyword proper (MOD-17). PATCH.
