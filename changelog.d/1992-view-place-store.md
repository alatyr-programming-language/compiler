- **A store to the `len` or `ptr` of an `in out` view reaches the caller's place (#1992).** `s.len = 1` on an
  `in out s : str` or `Slice(T)` was lost, or wrote the word beside the pair, on x86_64; so was every store by a callee
  given `deref(p)`, `t[i]`, `t[i].key` or a `str` global. A field store the emitter cannot place is now refused with its
  source line, and so is an element of a module-global `[str; N]` given to an `in out` parameter.
