## Types §8 — the tag type "MUST represent every discriminant value". Two variants fit an i64, but the
## pin 2^63 is one past its maximum.

Bad := @repr(i64) enum { A = 1, B = 9223372036854775808 }

main := fn() -> u64 {
  x : Bad = Bad.B
  match x { Bad.A => { return 1 } Bad.B => { return 2 } }
}
## expect: reject "at line 4"
