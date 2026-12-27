- `for x in c` over a container calls the container's own `iter` (Control Flow §6): a `Vec` of `u8`, `u16`,
  `u32` or `bool` gives its elements, and a `Vec` parameter, field or `match` binding is iterated as a local
  is. The loop stepped a word per element, and crashed on a parameter or a binding (#1925, #1347). The `iter`
  called is the one that takes the container, whatever other `iter` the program, a sibling module or an
  import declares. A loop whose container is a generic function's type argument is refused unless its `iter`
  gives the view the value begins with: it crashed or read other words.
