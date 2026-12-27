- `for x in c` over a container calls the container's own `iter` (Control Flow §6): a `Vec` of `u8`, `u16`,
  `u32` or `bool`, or of an alias of one, gives its elements, and a `Vec` parameter, field, result, `match`
  binding or `deref(p)` is iterated as a local is. The loop stepped a word per element, and crashed on a
  parameter or a binding (#1925, #1347). The `iter` called is the one that takes the container, whatever other
  `iter` the program, a sibling module or an import declares. A `for` over a struct that provides neither
  `iter` nor `next` is refused.
  An array literal of struct or enum variables (`[v, w]`) keeps each of them whole on x86_64; its elements
  read 0 or one word of the value.
  A container held in an array, in a view of an array or in the payload of an array's enum element is walked
  the same way, with or without an annotation on the array, and `v := vs[1]` keeps its type. Structs of
  narrow fields are read at the width a `Vec` stores them. An array that takes the name of a struct or enum
  local of the same function is refused: the back end keeps one slot for a name.
- `f(..).b`, a narrow field of what a generic function returns, reads its own bytes; it read the whole word.
