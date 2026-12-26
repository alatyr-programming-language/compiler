## Compiled alone (the corpus walk), this file names a module it does not have.
## expect: reject
f := m::f
main := fn() -> u64 {
  x : u64 = 6
  if f(6) != 9 { return 1 }
  if x.f() != 9 { return 2 }
  if f(6, 1) != 7 { return 3 }
  if f(x + 1) != 10 { return 4 }
  if m::f(6) != 9 { return 5 }
  42
}
