- The shared IR now builds `ptr(xs)` of a whole fixed-array local whose element is 1 or 8 bytes wide:
  the address of the array's frame object, where element `i` sits at `i * stride` (#1995; Memory §4.3,
  Types §6.4), and a `deref(p)` read of an integer or `bool` narrower than a word. x86_64 now emits such
  a function from the IR. Its legacy emitter gave a local `[u8; N]`'s address one word below the bytes
  (#1812, 0 for 42). An array of 2- or 4-byte elements, an array parameter, a module global, and a
  field or element place are still refused at `expr AddrOf`.
