- **The shared IR builds a method call on a value whose method takes a pointer (#2274).** `h.get()` for
  `get(h : ptr(H))` passes the address of `h` (Types §4.5), as the legacy x86_64 emitter does; `aarch64-ir`
  refused such a program.
