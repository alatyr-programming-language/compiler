- On x86_64 the shared IR builds functions of type `Never`, the calls of them and a program's own `_start`
  (#1992, Control Flow §3, Stdlib §4.2). A branch that ends in `exit(…)` may stand beside one that gives a
  struct, a `str` or an array; such an `if` was refused for a local.
- On x86_64 a program's own `_start` calls functions with the stack aligned to 16 bytes, as ABI §3.2 asks. It was
  misaligned by 8. This holds for a `_start` the shared IR builds; one it cannot build yet is as it was.
