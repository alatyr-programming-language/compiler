## #1992 (Functions §1.5): an immutable local bound to a lambda or to a function names that one function, so
## a call through it is a direct call in the shared IR, and a lifted lambda is built there too.
narrow := fn(n : u8) -> u8 { n + 1 }
## Called in a loop, with a narrow result and a struct one.
P := struct { x : u64, y : u64 }
pair := fn(a : u64) -> P { P(x = a, y = a + 1) }
loops := fn() -> u64 {
  h := narrow
  mk := pair
  mut t : u64 = 0
  for i in 0..3 {
    p := mk(i)
    t += u64(h(u8(i))) * 10 + p.y
  }
  t
}
## A lambda of the function's own.
lam := fn() -> u64 {
  k := fn(n : u64) -> u64 { return n + 5 }
  mut t : u64 = 0
  for i in 0..3 { t += k(i) }
  t * 10 + k(1)
}
main := fn() -> u64 {
  if loops() != 66 { return 2 }
  if lam() != 186 { return 3 }
  42
}
## expect: run 42
