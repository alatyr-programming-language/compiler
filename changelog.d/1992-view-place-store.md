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
  An element read by index of a field, a pointee or a loop variable of such a type `V` steps as the written type does
  for integers and `bool`; it read the word beside. Floats and `str` still read wrong there (#2519).
- **A view held as one word is refused as an argument (#1992).** x86_64 keeps some views as the address of their
  elements, with no length: an element of an array or of a view of views, a component of a tuple, a loop variable
  over an array of views, and a local bound from one of those or from an `if`, `match`, `loop` or `unchecked`. Before,
  the callee of a view parameter read right elements and a wrong length, or crashed. An argument of a view parameter,
  of a named or generic function or of a function value (`f := g; f(t)`), now passes the pair when it is a whole view
  by name, a field, a payload, a call, a slice, `unchecked` of one of these, `deref(q)`, or an `if` or `match` whose
  every branch is one of these alone. Any other argument is refused with its source line: one of the views above, a
  `loop`, an `if` or `match` with one of them, a block of statements or a `return` as a branch, an arm of a `match`
  whose scrutinee is a call, an array element or a tuple component, and a field of a call's result as a branch. In
  `deref(q)`, `q` may be a pointer parameter, a pointer field, a payload of the argument's own `match`, a call, a local
  bound by `q := ptr(t)`, or a copy of such a local. A `q` bound in another way, such as from an array of pointers, a
  tuple, an `if` or a block, is refused. So is `q := ptr(t)` with a line break or a comment inside the parentheses, a
  space before them, a comment before `:=` or a tab after `unchecked`. A branch may be `unchecked` or an `if` or
  `match` of its own. A parameter `s : U` of an instance whose `U` is given as `[T]`, in brackets or by a name, is held
  as one word too: an `in out` one passed on to a parameter over `[T]` gives the address of the elements. To a view
  parameter it is refused when it is `in out`, when it is one branch of an `if` or `match`, and when it is read through
  a pointer that comes from a call, a field or a payload, in a function that takes `ptr(s)`. To a parameter over
  `[T]`, an `if` or `match` with a pair as its first branch and a slice as another is refused; it crashed when the
  slice was taken. An `if`, a `match` or `unchecked` of a call given to `in out s : T` is no place and is refused.
  A local copied from a view parameter and assigned again (`mut z := s; z = vs[0]`) is refused at the assignment when
  the new value is one of the views above: it got the new elements and kept the old length. A local that holds an
  `in out s : U` on one path and a by-value view on another is refused when it is passed to a parameter over `[T]`.
  The order in which the assignments of a local run is not looked at, so an assignment after the use, or the same one
  in both branches of an `if`, is refused too. A name with several bindings in one function is judged by all of them:
  a pointer assigned again, a function value or an argument whose name is declared in two blocks, and a copy of a
  parameter whose name is used again are refused where one binding is a view held as one word and another is not.
  An `in out s : U` over `[T]` is refused where it is stored in a field or payload of a view type.
  A call through a function value whose signature is known from its type, or from the declared result of the call
  that made it, is not affected when it passes no view.
- **A `match` on an `Option(ptr(T))` whose arms give a struct or a view takes the right arm (#1992).** Its one word was
  read as a tag, so `z := match o { Some(q) => { S(x = 0, y = deref(q)) }; ... }` gave zeros on x86_64. Under
  `x86-legacy` a `match` on an `Option` that a call returned still takes the `None` arm (#2519).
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
