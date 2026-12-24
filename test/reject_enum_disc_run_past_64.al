## Types §6.2 — an unpinned variant continues from the pin before it, so `B` is 2^64, which no tag
## type represents.

Bad := enum { A = 18446744073709551615, B }

main := fn() -> u64 {
  x : Bad = Bad.B
  match x { Bad.A => { return 1 } Bad.B => { return 2 } }
}
## expect: reject "at line 4"
