- **A store to the `len` or `ptr` of an `in out` view reaches the caller's place (#1992).** `s.len = 1` on an `in
  out s : str` or `Slice(T)` was lost, or wrote the word beside the pair, on x86_64; so was the store of a callee
  called by name with `deref(p)`, `t[i]`, `t[i].key` or a `str` global, and `G.len = 1` on a `str` global itself.
  The same holds when the parameter's type is an alias of `Slice(T)` or a type parameter given one (`in out s : U`,
  `U = Slice(u64)` or an alias of it). Written `[u64]`, such a type argument passes the address of the elements: a
  store to `s.len` or `s.ptr` there wrote over the caller's data and is now refused with its source line (#2519). A
  parameter typed by an alias of `str` is refused, and so is an element of a `[str; N]` given to a type parameter.
  An annotated copy `z : Slice(T) = s` of such a parameter is the caller's pair, as `z := s` is. A field store the
  emitter cannot place is now refused with its source line, and so is an element of a module-global `[str; N]` given
  to an `in out` parameter. A call through a function value (`f := cut; f(t[1])`) still loses the store (#2519).
- **An element of a view of structs or enums is stored in the caller's array (#1992).** `z : Slice(P) = s; z[1]
  = v` and `s[1] = v` for a view parameter `s` were refused or lost on x86_64. So is a `str` literal, a slice of
  a `str`, a view local or the `str` a named call or a field of a local or a parameter gives, stored into an
  element of a `Slice(str)`: it wrote the pointer and kept the old length; any other `str` value still does
  through a parameter (#2519), and is refused through a local declared `z : Slice(str)`. Through an
  `in out` parameter whose view is named by an alias (`V := Slice(P)`), or a parameter given one as a type argument
  (`f(Slice(P), t)`), the pair itself is the caller's. An element of exactly one word is read,
  copied, stored, passed (`h(s[1])`) and returned there, and the fields of a copy (`x := s[1]; x.v`) are read. A
  wider element is right when it is bound to a local or given to an `in out` parameter, and refused with its line
  when it is stored, returned or passed by value as it stands. Refused with their line are also a local bound to a
  struct of less than a word, to an `Option(u64)` or to an instance of a generic struct with two fields, a stored
  literal and `for`, a store and `for` over `str` elements, a range of anything wider than a byte, an `in out` view
  of floats or of scalars narrower than a word, `ptr(mut s[1])` of a wider element, and a field read off a local
  whose one-word element an `if` or a `match` chose or that is a pointer the emitter knows no type for (`x := if c {
  s[1] } else { s[0] }; x.v`, `for p in ps { p.v }`), also where the read is never reached. Most answered wrong or
  crashed; some of them answered right. A plain `in` parameter named by an alias (`s : V`) still answers wrong for
  its elements (#2519), unless they are pointers.
- **A view of pointers named by an alias or a type argument is the caller's pair (#1992).** With `V :=
  Slice(ptr(P))`, the elements and `len` of `s : V`, of `in out s : V` and of a copy of either are right, and so are
  `for`, a store to an element and passing the view on; most crashed or gave a wrong `len`. A whole array given to
  an `in out` view parameter, or to a plain one of this kind, is refused with its line: bind `t := a[0..n]` and pass
  `t`. It crashed or answered wrong, except for elements that were only read.
- **An element of a generic struct, and a struct named `Slice` (#1992).** An element of a view
  written `Slice(Bx(T))`, an instance of a generic struct, still is not stored right (#2519). A struct of the
  program's own named `Slice` is a view only with exactly two fields, `ptr` first and `len`
  second. A literal of a
  generic struct or enum stored through a pointer (`deref(p) = Bx(T)(k = 1, v = v)`) moves the whole of a `T` of
  two words or more; it moved one word. A
  variant that holds such a value beside another payload value (`E(T).A(1, v)`) is refused with its source line.
  That includes programs that never read the wide value and answered right before (`E.Bad(42, "message")` read
  by `Bad(n, _)`). A field of that wide value read in a `match` arm (`A(n, y) => { y.a }`) is refused too, also
  where the arm is never taken.
