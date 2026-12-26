- `for x in c` over a container calls the container's own `iter` (Control Flow §6): a `Vec` of `u8`, `u16`,
  `u32` or `bool` gives its elements, and a `Vec` parameter, field or `match` binding is iterated as a local
  is. The loop stepped a word per element, and crashed on a parameter or a binding (#1925, #1347). A loop
  whose container is a generic function's type argument is refused where it was a crash.
