## #2156 / Declarations §6.1, Modules §4.1 — a local of an alias's name hides the alias until its block ends;
## after the block the name is the alias again, which is erased: `z(4)` is `loc(4)`. The call read 0 for 5.
## expect: run 42
S := struct { a : u64, b : u64 }
loc := fn(n : u64) -> S { return S(a = n, b = n + 1) }
z := loc
add := fn(n : u64) -> u64 { return n + 1 }
p := add
after_if := fn() -> u64 {
  mut r : u64 = 0
  if r == 0 {
    z : u64 = 0
    r = z
  }
  z(4).b
}
after_else := fn(c : bool) -> u64 {
  mut r : u64 = 0
  if c { r = 1 } else {
    z : u64 = 0
    r = z
  }
  v := z(4)
  v.b + r
}
after_loop := fn() -> u64 {
  mut r : u64 = 0
  while r < 2 {
    z : u64 = 1
    r += z
  }
  z(2).a + z(2).b
}
inside := fn() -> u64 {
  mut r : u64 = 0
  if r == 0 {
    w : u64 = z(4).b
    z : u64 = 2
    r = w + z
  }
  r + z(4).b
}
dotted := fn() -> u64 {
  x : u64 = 4
  x.z().b
}
scalar := fn() -> u64 {
  mut r : u64 = 0
  if r == 0 {
    p : u64 = 1
    r = p
  }
  p(4) + r
}
bad := fn(got : u64, want : u64) -> u64 { if got == want { 0 } else { 1 } }
main := fn() -> u64 {
  42 + bad(after_if(), 5) + bad(after_else(false), 5) + bad(after_else(true), 6) + bad(after_loop(), 5) + bad(inside(), 12) + bad(dotted(), 5) + bad(scalar(), 6)
}
