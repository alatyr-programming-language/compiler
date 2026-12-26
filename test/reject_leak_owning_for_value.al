## #2551 — a handle nothing uses is a leak in a function with a `for x in <value>` too (Memory §5.9).
Owned := @owning struct { v : u64 }
mk := fn() -> Owned { Owned(v = 5) }
main := fn() -> u64 {
  h := mk()
  a : [u64; 2] = [1, 2]
  mut t : u64 = 0
  for x in a { t = t * 10 + x }
  t
}
## expect: reject
