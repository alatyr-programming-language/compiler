- **Codegen: a whole fixed array read through a pointer keeps every element** (#1819, #1855, #1856, #1835,
  #1665). `s.a = deref(p)`, `S(a = deref(p))`, an array argument `deref(p)`, an `if` or `match` arm and
  `unchecked deref(p)` moved one word or crashed on x86_64; `p[lo..hi]` through a pointer to an array read
  the wrong elements; `ys := xs` of an array parameter was refused. All are built by the shared IR. On
  aarch64 and riscv64 an arm that is `deref(p)` of an array answered a wrong value; it is refused, located (#1811).
- **Codegen: x86_64 refuses, located, an `if` or `match` arm that names a fixed array where it cannot copy it**
  (#1992). In a function the legacy emitter builds, such as one with a float local, `v = if c { a } else { … }`
  moved one word of `a` (40 for 42); a function the shared IR builds copies the whole array.
