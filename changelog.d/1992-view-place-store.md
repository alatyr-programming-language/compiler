- **A store to the `len` or `ptr` of an `in out` view reaches the caller's place (#1992).** `s.len = 1` on an
  `in out s : str` or `Slice(T)` was lost, or wrote the word beside the pair, on x86_64; so was the store of a callee
  called by name with `deref(p)`, `t[i]`, `t[i].key` or a `str` global, and `G.len = 1` on a `str` global itself. The
  same holds when the parameter's type is an alias of `Slice(T)` or a type parameter given a view (`in out s : U`,
  `U = Slice(u64)` or `[u64]`); a parameter typed by an alias of `str` is refused, and so is an element of a `[str; N]`
  given to a type parameter. An annotated copy `z : Slice(T) = s` of such a parameter is the caller's pair, as `z := s` is. A
  field store the emitter cannot place is now refused with its source line, and so is an element of a module-global
  `[str; N]` given to an `in out` parameter. A call through a function value (`f := cut; f(t[1])`) still loses the
  store (#2519).
- **An element of a view of structs or enums is stored in the caller's array (#1992).** `z : Slice(P) = s; z[1] = v`
  and `s[1] = v` for a view parameter `s` were refused or lost on x86_64. A literal of a generic struct or enum stored
  through a pointer (`deref(p) = Bx(T)(k = 1, v = v)`) moves the whole of a `T` of two words or more; it moved one word.
  A variant that holds such a value beside another payload value (`E(T).A(1, v)`) is refused with its source line.
