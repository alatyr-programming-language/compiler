- The shared IR now passes a scalar place to an `out` / `in out` parameter by its address, the caller
  half of #1962 (#1996; Functions §2.1, §2.3, §4.1): a scalar local (kept in a one-word frame object, its
  word canonical at any width), a scalar `out` / `in out` parameter passed on, a mutable module scalar's
  cell, a one-word field of a WORD-tier struct place and a one-word element of a word array. A narrow
  field or element, which a callee's whole-word store would overrun, stays refused. On x86_64 this
  fixes #1696's struct-field shapes, which the legacy caller passed by value and crashed (139); wasm
  keeps every such caller on its legacy path, which passes the value (#1692).
