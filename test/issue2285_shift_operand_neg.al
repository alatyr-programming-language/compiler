## Issue #2285 / Type System §3.2 (OP-6) — the prelude's shifts and rotations take a `bitsN` or an integer. A
## struct is not one: the lowering shifted its first word, and `v.shl(1)` answered 84.
P := struct { a : u64, b : u64 }
main := fn() -> u64 {
  v := P(a = 42, b = 1)
  v.shl(1)
}
## expect: reject "type mismatch" "at line 6"
