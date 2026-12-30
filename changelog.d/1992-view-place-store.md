- **A store to the `len` or `ptr` of an `in out` view reaches the caller's place (#1992).** `s.len = 1` on an `in
  out s : str` or `Slice(T)` was lost, or wrote the word beside the pair, on x86_64; so was the store of a callee
  called by name with `deref(p)`, `t[i]`, `t[i].key` or a `str` global, and `G.len = 1` on a `str` global itself.
  An annotated copy `z : Slice(T) = s` of such a parameter is the caller's pair, as `z := s` is. Through a type
  argument written `[u64]`, which passes the address of the elements, a store to `s.len` or `s.ptr` wrote over the
  caller's data and is now refused with its source line. A field store the emitter cannot place is refused with its
  source line too, and so is an element of a module-global `[str; N]` given to an `in out` parameter. A call through
  a function value (`f := cut; f(t[1])`) still loses the store (#2519).
- **A parameter typed by an alias of a view is the view the alias names (#1992).** With `V := Slice(T)`, `s : V` read
  its elements through the address of the elements and its length through the address of the pair, so one of the two
  was wrong on x86_64. It is bound as the pair the alias names, for `in`, `in out` and a type argument, and for a view
  of pointers. A view of `u16`, `i16`, `bits16`, `u32`, `i32`, `bits32`, `char`, `f32` or `bool` is bound as
  `Slice(mut T)` is, which steps as a local array does. A structure, an enum, an `Option` or a `str` that is an element
  `s[i]` of such a view is passed by value from its own place, also when the alias names the element type
  (`El := str`, `V := Slice(El)`); before, only `s[0]` was right.
- **A view held as one word is refused as an argument (#1992).** x86_64 keeps some views as the address of their
  elements, with no length: an element of an array or of a view of views, a component of a tuple, a loop variable
  over an array of views, and a local bound from one of those or from an `if`, `match`, `loop` or `unchecked`. Given to
  a view parameter, also as a branch of an `if` or `match`, it is refused with its source line; before, the callee read
  right elements and a wrong length, or crashed. So is an arm of a `match` on a call, and `deref(q)` of a pointer
  the emitter cannot trace to a whole view: an element of an array of pointers, a component of a tuple, a pointer
  chosen by an `if`. An `if` or a `match` whose branches are whole views, a payload `v` in `Some(v) => { v }` among
  them, `unchecked v`, and `deref(q)` of `q := ptr(t)`, of a copy of `q`, of a pointer parameter, a pointer field and the
  result of a call pass the pair.
- **A view given as a type argument, and a view of pointers, are passed as the pair they are (#1992).** `f := fn(U :
  type, in out s : U)` called `f(Slice(P), t)` with a view local `t` crashed or lost the store on x86_64; its
  elements are now read, stored and addressed (`ptr(mut s[1])`) in the caller's array. A store into its `str`
  element is refused with its source line. A copy of a `Slice(ptr(P))`, a field read through an element of it
  (`s[1].a`, also of an array or a tuple of pointers), and an array element, a field or a place behind a pointer
  given to an `in out e : ptr(P)` parameter reach the pointer; they read or wrote the word beside it.
- **A view of pointers stored in a place typed by an alias is refused (#1992).** With `V := Slice(ptr(P))` on
  x86_64, a local view stored in a field or payload of type `V` is refused with its source line.
- **An element of a view of structs or enums is stored in the caller's array (#1992).** `z : Slice(P) = s; z[1]
  = v` and `s[1] = v` for a parameter written `s : Slice(P)` were refused or lost on x86_64. So is a `str` literal, a
  slice of a `str`, a view local or the `str` a named call or a field of a local or a parameter gives, stored into an
  element of a `Slice(str)`: it wrote the pointer and kept the old length; any other `str` value still does
  through a parameter (#2519), and is refused through a local declared `z : Slice(str)`.
- **A field read or stored off a local that is held as one plain word is refused with its source line (#1992).**
  `x := if c { s[1] } else { s[0] }; x.v`, and `for p in ps { p.v }` over pointers to structs, used the slot beside
  the local. It is refused also where it is never reached.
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
