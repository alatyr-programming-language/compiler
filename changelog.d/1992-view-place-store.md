- **A store to the `len` or `ptr` of an `in out` view reaches the caller's place (#1992).** `s.len = 1` on an
  `in out s : str` or `Slice(T)` was lost, or wrote the word beside the pair, on x86_64; so was the store of a callee
  called by name with `deref(p)`, `t[i]`, `t[i].key` or a `str` global, and `G.len = 1` on a `str` global itself. The
  same holds when the parameter's type is an alias of a view or a type parameter given one (`in out s : U`,
  `U = Slice(u64)`). An annotated copy `z : Slice(T) = s` of such a parameter is the caller's pair, as `z := s` is. A
  field store the emitter cannot place is now refused with its source line, and so is an element of a module-global
  `[str; N]` given to an `in out` parameter. A call through a function value (`f := cut; f(t[1])`) still loses the
  store (#2519).
